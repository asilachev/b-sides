import Foundation
import Testing

@testable import BSidesKit

/// #127: local smart playlists, evaluated over the cached library. Made-up albums only.
@Suite("Smart playlists")
struct SmartPlaylistTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let day: TimeInterval = 86_400

    static let albums: [Album] = [
        Album(
            id: "1", title: "Paper Lanterns", artistName: "The Velvet Moths", year: 1994,
            label: "Small Hours", trackCount: 2, playCount: 12, lastPlayedAt: now - 3 * day, rating: 8,
            addedAt: now - 400 * day, genres: ["Indie"], styles: ["Dream pop"], moods: ["Wistful"]),
        Album(
            id: "2", title: "Copper Engines", artistName: "Cobalt Herons", year: 1999,
            label: "Lantern Records", trackCount: 2, playCount: 0, addedAt: now - 5 * day,
            genres: ["Electronic"], styles: ["Trip hop", "Downtempo"], moods: ["Brooding"]),
        Album(
            id: "3", title: "Élan Vital", artistName: "Mara Quill", year: 2011, label: "Small Hours",
            trackCount: 2, playCount: 3, lastPlayedAt: now - 90 * day, rating: 4,
            addedAt: now - 40 * day, genres: ["Jazz"], moods: ["Calm", "Warm"]),
        Album(id: "4", title: "Untitled", artistName: nil, playCount: 0),
    ]

    static let tracks: [String: [Track]] = [
        "1": [
            Track(id: "1a", albumID: "1", title: "Intro", trackNumber: 1, duration: 95, playCount: 12, rating: 10),
            Track(id: "1b", albumID: "1", title: "Undertow", trackNumber: 2, duration: 610, playCount: 4),
        ],
        "2": [
            Track(id: "2a", albumID: "2", title: "Overpass", trackNumber: 1, duration: 240),
            Track(id: "2b", albumID: "2", title: "Daybreak", trackNumber: 2, duration: 300, rating: 8),
        ],
    ]

    static func ids(
        _ rules: [SmartRule], match: SmartMatch = .all, sort: SmartSort = SmartSort(),
        tracks: [String: [Track]] = [:]
    ) -> [String] {
        let playlist = SmartPlaylist(name: "Test", match: match, rules: rules, sort: sort)
        let library = SmartLibrary(albums: albums, tracks: tracks)
        return SmartPlaylistEvaluator(playlist, now: now).evaluate(library).entries.map(\.album.id)
    }

    // MARK: Operators

    @Test("Text rules ignore case and accents: is, is not, contains, does not contain, begins with")
    func textOperators() {
        #expect(Self.ids([SmartRule(field: .artist, op: .is, text: "the velvet moths")]) == ["1"])
        #expect(Self.ids([SmartRule(field: .artist, op: .isNot, text: "The Velvet Moths")]) == ["2", "3", "4"])
        #expect(Self.ids([SmartRule(field: .album, op: .contains, text: "elan")]) == ["3"])
        #expect(Self.ids([SmartRule(field: .album, op: .doesNotContain, text: "lantern")]) == ["2", "3", "4"])
        #expect(Self.ids([SmartRule(field: .label, op: .beginsWith, text: "small")]) == ["3", "1"])
    }

    @Test("Tag rules match any of the album's genres, styles or moods")
    func tagOperators() {
        #expect(Self.ids([SmartRule(field: .genre, op: .is, text: "jazz")]) == ["3"])
        #expect(Self.ids([SmartRule(field: .style, op: .is, text: "Downtempo")]) == ["2"])
        #expect(Self.ids([SmartRule(field: .style, op: .isNot, text: "Downtempo")]) == ["3", "1", "4"])
        #expect(Self.ids([SmartRule(field: .mood, op: .contains, text: "wa")]) == ["3"])
        #expect(Self.ids([SmartRule(field: .mood, op: .doesNotContain, text: "o")]) == ["3", "1", "4"])
    }

    @Test("Number rules: is, is not, at least, at most, between; a missing year matches only is not")
    func numberOperators() {
        #expect(Self.ids([SmartRule(field: .year, op: .is, number: 1999)]) == ["2"])
        #expect(Self.ids([SmartRule(field: .year, op: .isNot, number: 1999)]) == ["3", "1", "4"])
        #expect(Self.ids([SmartRule(field: .year, op: .atLeast, number: 1999)]) == ["2", "3"])
        #expect(Self.ids([SmartRule(field: .year, op: .atMost, number: 1999)]) == ["2", "1"])
        #expect(Self.ids([SmartRule(field: .year, op: .between, number: 2000, upper: 1990)]) == ["2", "1"])
        #expect(Self.ids([SmartRule(field: .plays, op: .is, number: 0)]) == ["2", "4"])
    }

    @Test("Decade rules take the decade's first year")
    func decade() {
        #expect(Self.ids([SmartRule(field: .decade, op: .is, number: 1990)]) == ["2", "1"])
        #expect(Self.ids([SmartRule(field: .decade, op: .is, number: 1995)]) == ["2", "1"])
        #expect(Self.ids([SmartRule(field: .decade, op: .isNot, number: 1990)]) == ["3", "4"])
    }

    @Test("Date rules: in the last, not in the last, before, after; never played is not in the last")
    func dateOperators() {
        #expect(Self.ids([SmartRule(field: .added, op: .inTheLast, number: 2, period: .months)]) == ["2", "3"])
        #expect(Self.ids([SmartRule(field: .added, op: .notInTheLast, number: 1, period: .years)]) == ["1", "4"])
        #expect(Self.ids([SmartRule(field: .lastPlayed, op: .inTheLast, number: 1, period: .weeks)]) == ["1"])
        #expect(Self.ids([SmartRule(field: .lastPlayed, op: .notInTheLast, number: 1, period: .weeks)]) == ["2", "3", "4"])
        #expect(Self.ids([SmartRule(field: .added, op: .before, date: Self.now - 100 * Self.day)]) == ["1"])
        #expect(Self.ids([SmartRule(field: .added, op: .after, date: Self.now - 100 * Self.day)]) == ["2", "3"])
    }

    @Test("Ratings are stars out of five; unrated counts as none")
    func stars() {
        #expect(Self.ids([SmartRule(field: .rating, op: .atLeast, number: 4)]) == ["1"])
        #expect(Self.ids([SmartRule(field: .rating, op: .is, number: 2)]) == ["3"])
        #expect(Self.ids([SmartRule(field: .rating, op: .atMost, number: 2)]) == ["2", "3", "4"])
        #expect(Self.ids([SmartRule(field: .rating, op: .isNot, number: 0)]) == ["3", "1"])
    }

    @Test("Half stars stay half: 3½ stars is not at least 4")
    func halfStars() {
        let album = Album(id: "h", title: "Half", rating: 7)
        let library = SmartLibrary(albums: [album])
        func matches(_ rule: SmartRule) -> Bool {
            !SmartPlaylistEvaluator(SmartPlaylist(name: "S", rules: [rule])).evaluate(library).entries.isEmpty
        }
        #expect(!matches(SmartRule(field: .rating, op: .atLeast, number: 4)))
        #expect(matches(SmartRule(field: .rating, op: .atLeast, number: 3)))
        #expect(!matches(SmartRule(field: .rating, op: .is, number: 4)))
    }

    @Test("An empty value matches everything for contains and does not contain, tags as text")
    func emptyText() {
        for field in [SmartField.artist, .genre, .mood] {
            #expect(Self.ids([SmartRule(field: field, op: .contains, text: "")]) == ["2", "3", "1", "4"])
            #expect(Self.ids([SmartRule(field: field, op: .doesNotContain, text: "")]) == ["2", "3", "1", "4"])
        }
    }

    @Test("A huge or invalid number in a rule doesn't crash")
    func hugeNumbers() {
        for number in [1e20, -1e20, .infinity, .nan] {
            for field in SmartField.allCases {
                for op in field.operators {
                    _ = Self.ids([SmartRule(field: field, op: op, number: number, upper: number)])
                }
            }
        }
        #expect(SmartRule.whole(1e20) == 1_000_000)
        #expect(SmartRule.whole(.nan) == 0)
        #expect(SmartRule.whole(42.9) == 42)
    }

    @Test("Only tracks cached since their album last changed count for rules on tracks")
    func freshCachedTracksOnly() async throws {
        let folder = try Self.folder()
        let store = try LibraryStore(directory: folder)
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        await store.upsert(albums: [
            Album(id: "fresh", title: "Fresh", updatedAt: old), Album(id: "stale", title: "Stale", updatedAt: old),
        ])
        try await store.storeTracks([Track(id: "f1", albumID: "fresh", title: "One")], album: "fresh")
        try await store.storeTracks([Track(id: "s1", albumID: "stale", title: "One")], album: "stale")
        await store.upsert(albums: [Album(id: "stale", title: "Stale", updatedAt: old + 60)])
        try await store.save()

        let reopened = try LibraryStore(directory: folder)
        #expect(await reopened.allCachedTracks().keys.sorted() == ["fresh"])
    }

    // MARK: Track rules

    @Test("Track rules keep only the matching tracks of albums whose tracks are known")
    func trackRules() {
        let playlist = SmartPlaylist(
            name: "Long", rules: [SmartRule(field: .duration, op: .atLeast, number: 300)])
        let result = SmartPlaylistEvaluator(playlist, now: Self.now)
            .evaluate(SmartLibrary(albums: Self.albums, tracks: Self.tracks))
        let byAlbum = Dictionary(uniqueKeysWithValues: result.entries.map { ($0.album.id, $0.match) })
        #expect(byAlbum["1"] == .tracks([Self.tracks["1"]![1]]))
        #expect(byAlbum["2"] == .tracks([Self.tracks["2"]![1]]))
        // Albums 3 and 4 have no tracks in the cache: listing them will decide.
        #expect(byAlbum["3"] == .needsTracks && byAlbum["4"] == .needsTracks)
        #expect(result.pendingCount == 2)
    }

    @Test("Track rating and track plays look at each track")
    func trackRatingAndPlays() {
        let top = SmartPlaylist(name: "Top", rules: [
            SmartRule(field: .genre, op: .is, text: "Indie"),
            SmartRule(field: .trackRating, op: .atLeast, number: 5),
        ])
        let entries = SmartPlaylistEvaluator(top, now: Self.now)
            .evaluate(SmartLibrary(albums: Self.albums, tracks: Self.tracks)).entries
        #expect(entries.map(\.album.id) == ["1"])
        #expect(entries.first?.match == .tracks([Self.tracks["1"]![0]]))
        #expect(Self.ids([SmartRule(field: .trackPlays, op: .atLeast, number: 5)], tracks: Self.tracks) == ["3", "1", "4"])
    }

    // MARK: All and any

    @Test("All needs every rule; any needs one, and an album rule brings the whole album")
    func allAndAny() {
        let rules = [
            SmartRule(field: .label, op: .is, text: "Small Hours"),
            SmartRule(field: .year, op: .atLeast, number: 2000),
        ]
        #expect(Self.ids(rules, match: .all) == ["3"])
        #expect(Self.ids(rules, match: .any) == ["3", "1"])

        let mixed = [
            SmartRule(field: .genre, op: .is, text: "Jazz"),
            SmartRule(field: .trackRating, op: .atLeast, number: 4),
        ]
        let playlist = SmartPlaylist(name: "Any", match: .any, rules: mixed)
        let entries = SmartPlaylistEvaluator(playlist, now: Self.now)
            .evaluate(SmartLibrary(albums: Self.albums, tracks: Self.tracks)).entries
        let byAlbum = Dictionary(uniqueKeysWithValues: entries.map { ($0.album.id, $0.match) })
        #expect(byAlbum["3"] == .wholeAlbum)
        #expect(byAlbum["1"] == .tracks([Self.tracks["1"]![0]]))
        #expect(byAlbum["2"] == .tracks([Self.tracks["2"]![1]]))
        #expect(byAlbum["4"] == .needsTracks)
    }

    @Test("A playlist with no rules holds the whole library")
    func noRules() {
        #expect(Self.ids([]) == ["2", "3", "1", "4"])
    }

    // MARK: Order

    @Test("Each sort orders albums, missing values last, ties A–Z")
    func sorting() {
        #expect(Self.ids([], sort: SmartSort(key: .artist)) == ["2", "3", "1", "4"])
        #expect(Self.ids([], sort: SmartSort(key: .artist, descending: true)) == ["4", "1", "3", "2"])
        #expect(Self.ids([], sort: SmartSort(key: .album)) == ["2", "3", "1", "4"])
        #expect(Self.ids([], sort: SmartSort(key: .year)) == ["1", "2", "3", "4"])
        #expect(Self.ids([], sort: SmartSort(key: .added)) == ["2", "3", "1", "4"])
        #expect(Self.ids([], sort: SmartSort(key: .plays)) == ["1", "3", "2", "4"])
        #expect(Self.ids([], sort: SmartSort(key: .lastPlayed)) == ["1", "3", "2", "4"])
        #expect(Self.ids([], sort: SmartSort(key: .rating)) == ["1", "3", "2", "4"])
    }

    @Test("Random order is the same every time for one playlist, and differs between playlists")
    func randomIsStable() {
        let albums = (0..<40).map { Album(id: "r\($0)", title: "Invented \($0)") }
        let library = SmartLibrary(albums: albums)
        func order(_ number: Int) -> [String] {
            let id = UUID(uuidString: String(format: "6F1B3C2E-0000-4000-8000-%012d", number))!
            let playlist = SmartPlaylist(id: id, name: "Shuffled", sort: SmartSort(key: .random))
            return SmartPlaylistEvaluator(playlist).evaluate(library).entries.map(\.album.id)
        }
        let first = order(1)
        #expect(order(1) == first)
        #expect(Set(first) == Set(albums.map(\.id)))
        // Twenty playlists open on many different albums: a shuffle, not one order rotated.
        let openers = (1...20).map { order($0) }
        #expect(Set(openers).count == 20)
        #expect(Set(openers.map { $0[0] }).count >= 10)
        #expect(Set(openers.map { $0.firstIndex(of: "r0")! - $0.firstIndex(of: "r1")! }).count >= 10)
    }

    // MARK: Tracks and limits

    static let listed: [String: [Track]] = [
        "3": [
            Track(id: "3a", albumID: "3", title: "Halfway", duration: 500),
            Track(id: "3b", albumID: "3", title: "Lullaby", duration: 120),
        ],
        "4": [Track(id: "4a", albumID: "4", title: "Outro", duration: 60)],
    ]

    static func playlistTracks(
        _ playlist: SmartPlaylist, failing: Set<String> = [], listingAtMost: Int = 300, cap: Int = 2_000
    ) async -> SmartPlaylistTracks {
        let evaluator = SmartPlaylistEvaluator(playlist, now: now)
        let library = SmartLibrary(albums: albums, tracks: tracks)
        return await evaluator.tracks(
            of: evaluator.evaluate(library), known: library.tracks, cap: cap, listingAtMost: listingAtMost
        ) { album in
            if failing.contains(album.id) { throw PlexError.serverUnreachable }
            return listed[album.id] ?? []
        }
    }

    @Test("Playing lists the albums not known yet and applies the track rules to them")
    func listingDecides() async {
        let playlist = SmartPlaylist(
            name: "Long", rules: [SmartRule(field: .duration, op: .atLeast, number: 300)],
            sort: SmartSort(key: .year))
        let result = await Self.playlistTracks(playlist)
        #expect(result.tracks.map(\.id) == ["1b", "2b", "3a"])
        #expect(result.listed.keys.sorted() == ["3", "4"])
        #expect(result.unlistedAlbums == 0)
    }

    @Test("An album that can't be listed is left out and counted")
    func unlisted() async {
        let playlist = SmartPlaylist(name: "All", sort: SmartSort(key: .year))
        let result = await Self.playlistTracks(playlist, failing: ["3"])
        #expect(result.tracks.map(\.id) == ["1a", "1b", "2a", "2b", "4a"])
        #expect(result.unlistedAlbums == 1)
        let budget = await Self.playlistTracks(playlist, listingAtMost: 1)
        #expect(budget.tracks.map(\.id) == ["1a", "1b", "2a", "2b", "3a", "3b"])
        #expect(budget.unlistedAlbums == 1)
    }

    @Test("A track limit cuts mid-album; an album limit counts albums with tracks")
    func limits() async {
        var playlist = SmartPlaylist(name: "Some", sort: SmartSort(key: .year))
        playlist.limit = SmartLimit(count: 3, unit: .tracks)
        let byTracks = await Self.playlistTracks(playlist)
        #expect(byTracks.tracks.map(\.id) == ["1a", "1b", "2a"])

        playlist.limit = SmartLimit(count: 2, unit: .albums)
        let byAlbums = await Self.playlistTracks(playlist)
        #expect(byAlbums.albums.map(\.id) == ["1", "2"])
        #expect(byAlbums.tracks.count == 4)
        #expect(byAlbums.isLimited)
        // Albums past the limit aren't listed.
        #expect(byAlbums.listed.isEmpty)
    }

    @Test("Without a limit the cap stops a whole-library playlist")
    func cap() async {
        let result = await Self.playlistTracks(SmartPlaylist(name: "All"), cap: 3)
        #expect(result.tracks.count == 3)
        #expect(result.isLimited)
    }

    // MARK: Saving

    @Test("Playlists save and load as they were")
    func roundTrip() throws {
        let folder = try Self.folder()
        let store = SmartPlaylistStore(file: folder.appending(path: "smart-playlists.json"))
        #expect(try store.load().isEmpty)
        let playlists = SmartPlaylist.templates(now: Date(timeIntervalSince1970: 1_700_000_000))
        try store.save(playlists)
        #expect(try store.load() == playlists)
        let json = try String(contentsOf: store.file!, encoding: .utf8)
        #expect(json.contains(#""schemaVersion":1"#))
    }

    @Test("The playlists file is user data, so it isn't excluded from backups")
    func backedUp() throws {
        let file = try Self.folder().appending(path: "smart-playlists.json")
        try SmartPlaylistStore(file: file).save([SmartPlaylist(name: "Mine")])
        let values = try file.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup != true)
    }

    @Test("A playlist saved by an older build, missing later fields, still loads")
    func olderFileLoads() throws {
        let file = try Self.folder().appending(path: "smart-playlists.json")
        try Data(
            #"""
            {"schemaVersion":1,"playlists":[
              {"id":"6F1B3C2E-0000-4000-8000-000000000001","name":"Old",
               "rules":[{"field":"genre","text":"Jazz"},{"field":"brandNewField","text":"x"}]}
            ]}
            """#.utf8
        ).write(to: file)
        let loaded = try SmartPlaylistStore(file: file).load()
        #expect(loaded.count == 1)
        #expect(loaded[0].name == "Old" && loaded[0].match == .all && loaded[0].sort == SmartSort())
        // The rule from a newer build is left out; the genre rule takes its default operator.
        #expect(loaded[0].rules.map(\.field) == [.genre])
        #expect(loaded[0].rules[0].op == .is)
    }

    @Test("A playlist that can't be read leaves a copy of the file before the next save")
    func unreadableKept() throws {
        let folder = try Self.folder()
        let file = folder.appending(path: "smart-playlists.json")
        try Data(#"{"schemaVersion":1,"playlists":[{"name":"No id"},{"id":"6F1B3C2E-0000-4000-8000-000000000002","name":"Fine"}]}"#.utf8)
            .write(to: file)
        let loaded = try SmartPlaylistStore(file: file).load()
        #expect(loaded.map(\.name) == ["Fine"])
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "smart-playlists.partly-unreadable.json").path))
    }

    @Test("A file from a newer build is left alone")
    func newerFile() throws {
        let file = try Self.folder().appending(path: "smart-playlists.json")
        let newer = Data(#"{"schemaVersion":99,"playlists":[]}"#.utf8)
        try newer.write(to: file)
        #expect(throws: LibraryStoreError.newerSchema(found: 99, supported: 1)) {
            try SmartPlaylistStore(file: file).load()
        }
        #expect(try Data(contentsOf: file) == newer)
    }

    @Test("Templates are offered, and nothing is made until the user picks one")
    func templates() {
        let templates = SmartPlaylist.templates()
        #expect(templates.count >= 4)
        #expect(Set(templates.map(\.name)).count == templates.count)
        #expect(templates.contains { $0.hasTrackRules })
    }

    // MARK: Speed

    @Test("10,000 albums and 100,000 cached tracks evaluate quickly")
    func tenThousandAlbums() {
        let albums = (0..<10_000).map { index in
            Album(
                id: "al\(index)", title: "Invented Album \(index)",
                artistName: "Made-up Artist \(index % 1_500)", year: 1960 + index % 60,
                label: "Label \(index % 90)", trackCount: 10, playCount: index % 13,
                rating: Double(index % 11), addedAt: Date(timeIntervalSince1970: Double(1_600_000_000 + index * 3_600)),
                genres: ["Genre \(index % 40)"], styles: ["Style \(index % 300)"], moods: ["Mood \(index % 20)"])
        }
        let tracks = Dictionary(uniqueKeysWithValues: albums.map { album in
            (album.id, (0..<10).map { number in
                Track(
                    id: album.id + "-\(number)", albumID: album.id, title: "Song \(number)",
                    trackNumber: number + 1, duration: Double(120 + number * 40), playCount: number,
                    rating: number % 3 == 0 ? 8 : nil)
            })
        })
        let playlist = SmartPlaylist(
            name: "Busy", match: .all,
            rules: [
                SmartRule(field: .artist, op: .contains, text: "artist 1"),
                SmartRule(field: .genre, op: .isNot, text: "Genre 3"),
                SmartRule(field: .decade, op: .isNot, number: 1970),
                SmartRule(field: .added, op: .notInTheLast, number: 1, period: .years),
                SmartRule(field: .duration, op: .atLeast, number: 200),
            ],
            sort: SmartSort(key: .plays))
        let clock = ContinuousClock()
        var library: SmartLibrary?
        let indexing = clock.measure { library = SmartLibrary(albums: albums, tracks: tracks) }
        var result: SmartPlaylistResult?
        let evaluating = clock.measure { result = SmartPlaylistEvaluator(playlist).evaluate(library!) }
        #expect((result?.entries.count ?? 0) > 0)
        #expect(result?.pendingCount == 0)
        // The margins are for CI's shared runners and a debug build.
        #expect(indexing < .seconds(3), "indexing took \(indexing)")
        #expect(evaluating < .seconds(2), "evaluating took \(evaluating)")
        print("Smart playlist over 10,000 albums: index \(indexing), evaluate \(evaluating)")
    }

    // MARK: Helpers

    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "smart-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
