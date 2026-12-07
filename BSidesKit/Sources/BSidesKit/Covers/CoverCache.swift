import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

/// What `CoverCache` found for a cover.
public enum CoverLookup: Sendable {
    /// The cover, decoded at the size asked, and its dominant colour when it could be measured.
    case found(CGImage, dominant: CoverColour?)
    /// The album has no cover, or the server has nothing at its path (404): draw a
    /// `GeneratedCover` instead.
    case missing
    /// The cover couldn't be fetched or decoded this time (offline, a server error, a corrupt
    /// image). Not remembered: the next lookup tries again.
    case unavailable
}

/// Album covers from one Plex server: in memory, on disk, else through `PlexLibrary.cover` (#8).
///
/// - **Keys:** a cover's `thumb` path, which Plex changes when the art changes (it ends in the
///   art's timestamp), and a size bucket (`bucket(for:)`), so a cover is fetched at a handful of
///   sizes rather than one for every point size a view asks for.
/// - **Memory:** decoded images up to `memoryBudget` bytes, least recently used out first.
/// - **Disk:** the bytes as the server sent them, in `directory`, up to `diskBudget` bytes. Past
///   it, the least recently used files go until the folder is at three quarters of the budget.
///   The folder belongs in Caches: every file can be fetched again, so the system may purge it.
/// - **Colours:** each cover's dominant colour is measured once, when it's first decoded, and
///   kept in `colours.json` beside the covers, keyed by `thumb` (docs/design.md → The spine).
/// - Requests for the same cover at the same size while one is on its way share it, and decoding
///   runs off the actor and off the main actor.
///
/// Thumb paths are only unique on one server: give each server its own folder
/// (`defaultDirectory(server:)`).
public actor CoverCache {
    /// About 120 covers at 1024 px on the disk, as JPEG.
    public static let defaultDiskBudget = 200 * 1024 * 1024
    /// About 15 covers at the iPhone's portrait shelf size (810 px), decoded. The shelf keeps its
    /// own copies of the covers it shows; this holds the ones just rolled past.
    public static let defaultMemoryBudget = 40 * 1024 * 1024

    /// The folder the covers live in; `nil` keeps them only in memory.
    public nonisolated let directory: URL?
    public nonisolated let memoryBudget: Int
    public nonisolated let diskBudget: Int

    private let library: any PlexLibrary

    private struct Key: Hashable {
        let thumb: String
        let pixels: Int
    }

    private var memory: [Key: CGImage] = [:]
    private var recent: [Key] = []
    private var memoryBytes = 0
    private var inFlight: [Key: Task<CoverLookup, Never>] = [:]
    /// Paths the server answered 404 for, this session. A new cover gets a new path.
    private var missing: Set<String> = []

    private var colours: [String: CoverColour]?
    private var colourSave: Task<Void, Never>?

    private var disk: DiskIndex?

    public init(
        library: any PlexLibrary, directory: URL?, memoryBudget: Int = defaultMemoryBudget,
        diskBudget: Int = defaultDiskBudget
    ) {
        self.library = library
        self.directory = directory
        self.memoryBudget = memoryBudget
        self.diskBudget = diskBudget
    }

    /// `Caches/Covers/<server>`: one folder per server, since thumb paths are only unique on one.
    public static func defaultDirectory(server: String) throws -> URL {
        let safe = server.map { $0.isLetter || $0.isNumber || $0 == "-" ? String($0) : "_" }.joined()
        return try FileManager.default.url(
            for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appending(path: "Covers/\(safe.isEmpty ? "_" : safe)", directoryHint: .isDirectory)
    }

    /// The size fetched from the server for a view that needs `pixels`: the next of a few steps,
    /// so a rotation or a slightly different view reuses what's on the disk.
    public static func bucket(for pixels: Int) -> Int {
        let steps = [128, 256, 384, 512, 768, 1024, 1536, 2048]
        if let step = steps.first(where: { $0 >= pixels }) { return step }
        return (pixels + 511) / 512 * 512
    }

    // MARK: Lookups

    /// The cover at `thumb`, decoded to at most `pixels` on each side.
    public func cover(_ thumb: String?, pixels: Int) async -> CoverLookup {
        guard let thumb, !thumb.isEmpty else { return .missing }
        if missing.contains(thumb) { return .missing }
        let key = Key(thumb: thumb, pixels: max(pixels, 1))
        if let image = memory[key] {
            touch(key)
            return .found(image, dominant: colourTable()[thumb])
        }
        if let pending = inFlight[key] {
            return await pending.value
        }
        let task = Task { await self.load(key) }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        return result
    }

    /// The dominant colour measured for the cover at `thumb`, if it has been decoded before, in
    /// this launch or an earlier one.
    public func dominantColour(_ thumb: String) -> CoverColour? {
        colourTable()[thumb]
    }

    /// The bytes of the covers on the disk now.
    public func diskBytes() -> Int {
        diskIndex()?.total ?? 0
    }

    /// Writes the colours measured so far now, instead of a moment later.
    public func flush() {
        colourSave?.cancel()
        colourSave = nil
        guard let directory, let colours else { return }
        let file = ColourFile(colours: colours.mapValues(\.hex))
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appending(path: ColourFile.name), options: .atomic)
    }

    // MARK: Loading

    private func load(_ key: Key) async -> CoverLookup {
        let bucket = Self.bucket(for: key.pixels)
        let file = fileName(key.thumb, bucket: bucket)
        let measure = colourTable()[key.thumb] == nil

        if let file, let directory, diskIndex()?.entries[file] != nil {
            let url = directory.appending(path: file)
            if let data = await Self.read(url), let decoded = await Self.decode(data, pixels: key.pixels, measure: measure) {
                disk?.used(file)
                return remember(decoded, key: key)
            }
            // Gone or corrupt: fetch it again.
            await Self.remove(url)
            disk?.removed(file)
        }

        let data: Data
        do {
            data = try await library.cover(key.thumb, size: bucket)
        } catch PlexError.notFound {
            missing.insert(key.thumb)
            return .missing
        } catch {
            return .unavailable
        }
        guard let decoded = await Self.decode(data, pixels: key.pixels, measure: measure) else {
            return .unavailable
        }
        if let file, let directory, await Self.write(data, to: directory.appending(path: file)) {
            _ = diskIndex()
            disk?.added(file, bytes: data.count)
            evictDisk()
        }
        return remember(decoded, key: key)
    }

    private func remember(_ decoded: Decoded, key: Key) -> CoverLookup {
        memory[key] = decoded.image
        memoryBytes += decoded.image.bytesPerRow * decoded.image.height
        touch(key)
        evictMemory()
        if let colour = decoded.dominant, colourTable()[key.thumb] == nil {
            colours?[key.thumb] = colour
            scheduleColourSave()
        }
        return .found(decoded.image, dominant: colourTable()[key.thumb])
    }

    private func touch(_ key: Key) {
        if let index = recent.lastIndex(of: key) { recent.remove(at: index) }
        recent.append(key)
    }

    private func evictMemory() {
        while memoryBytes > memoryBudget, recent.count > 1 {
            let oldest = recent.removeFirst()
            if let image = memory.removeValue(forKey: oldest) {
                memoryBytes -= image.bytesPerRow * image.height
            }
        }
    }

    // MARK: Disk

    /// `<sha256 of thumb>-<bucket>.cover`: thumb paths have slashes and may be long.
    private func fileName(_ thumb: String, bucket: Int) -> String? {
        guard directory != nil else { return nil }
        let digest = SHA256.hash(data: Data(thumb.utf8)).map { String(format: "%02x", $0) }.joined()
        return "\(digest)-\(bucket).\(DiskIndex.fileExtension)"
    }

    /// What's on the disk, read from the folder the first time it's needed.
    private func diskIndex() -> DiskIndex? {
        guard let directory else { return nil }
        if disk == nil { disk = DiskIndex(directory: directory) }
        return disk
    }

    private func evictDisk() {
        guard var index = diskIndex(), index.total > diskBudget, let directory else { return }
        let goal = diskBudget / 4 * 3
        for name in index.leastRecentlyUsed() where index.total > goal {
            try? FileManager.default.removeItem(at: directory.appending(path: name))
            index.removed(name)
        }
        disk = index
    }

    // MARK: Colours

    private func colourTable() -> [String: CoverColour] {
        if let colours { return colours }
        var table: [String: CoverColour] = [:]
        // A cache, not the user's data: a file this version can't read is ignored and replaced,
        // since every colour can be measured again from its cover.
        if let directory,
            let data = try? Data(contentsOf: directory.appending(path: ColourFile.name)),
            let file = try? JSONDecoder().decode(ColourFile.self, from: data)
        {
            table = file.colours.compactMapValues(CoverColour.init(hex:))
        }
        colours = table
        return table
    }

    /// Saves the colours a second after the last new one, so rolling past a hundred covers
    /// writes the file once, not a hundred times.
    private func scheduleColourSave() {
        guard directory != nil else { return }
        colourSave?.cancel()
        colourSave = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self.flush()
        }
    }

    // MARK: Off the actor

    private struct Decoded: Sendable {
        let image: CGImage
        let dominant: CoverColour?
    }

    @concurrent
    private static func decode(_ data: Data, pixels: Int, measure: Bool) async -> Decoded? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(pixels, 1),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return Decoded(image: image, dominant: measure ? CoverColour.dominant(in: image) : nil)
    }

    @concurrent
    private static func read(_ url: URL) async -> Data? {
        try? Data(contentsOf: url)
    }

    @concurrent
    private static func write(_ data: Data, to url: URL) async -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    @concurrent
    private static func remove(_ url: URL) async {
        try? FileManager.default.removeItem(at: url)
    }
}

/// `colours.json`: `{"colours": {"<thumb>": "rrggbb", …}}`.
private struct ColourFile: Codable {
    static let name = "colours.json"
    var colours: [String: String]
}

/// The covers on the disk, their sizes and when each was last used. Read from the folder once;
/// a cover's use is written back as its file's modification date, so the order survives a
/// relaunch.
private struct DiskIndex {
    static let fileExtension = "cover"

    let directory: URL
    private(set) var entries: [String: (bytes: Int, used: Date)] = [:]
    private(set) var total = 0

    init(directory: URL) {
        self.directory = directory
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys))) ?? []
        for url in files where url.pathExtension == Self.fileExtension {
            let values = try? url.resourceValues(forKeys: keys)
            let bytes = values?.fileSize ?? 0
            entries[url.lastPathComponent] = (bytes, values?.contentModificationDate ?? .distantPast)
            total += bytes
        }
    }

    mutating func added(_ name: String, bytes: Int) {
        removed(name)
        entries[name] = (bytes, .now)
        total += bytes
    }

    mutating func removed(_ name: String) {
        if let old = entries.removeValue(forKey: name) { total -= old.bytes }
    }

    mutating func used(_ name: String) {
        guard let entry = entries[name] else { return }
        let now = Date.now
        entries[name] = (entry.bytes, now)
        try? FileManager.default.setAttributes(
            [.modificationDate: now], ofItemAtPath: directory.appending(path: name).path(percentEncoded: false))
    }

    /// Every file, least recently used first.
    func leastRecentlyUsed() -> [String] {
        entries.sorted { ($0.value.used, $0.key) < ($1.value.used, $1.key) }.map(\.key)
    }
}
