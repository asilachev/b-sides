import Foundation

/// How far a load has got, for the loading screen.
public struct LibraryProgress: Hashable, Sendable {
    public enum Phase: Hashable, Sendable {
        case artists, albums
        /// Looking for what was removed or missed since the last load.
        case sweep
    }

    public var phase: Phase
    /// Items of this phase loaded so far.
    public var loaded: Int
    /// Items in this phase, as the server reports; `nil` until the first page arrives.
    public var total: Int?

    public init(phase: Phase, loaded: Int, total: Int?) {
        self.phase = phase
        self.loaded = loaded
        self.total = total
    }

    /// 0…1 within the phase, when the total is known.
    public var fraction: Double? {
        guard let total, total > 0 else { return nil }
        return min(1, Double(loaded) / Double(total))
    }
}

/// Fills a `LibraryStore` from one music section of a Plex server (#7).
///
/// - **The first load** pages through the artists, then the albums. It saves a checkpoint as it
///   goes, so a load that is interrupted (the app closed, the network lost) resumes from where it
///   stopped instead of starting over.
/// - **A refresh** asks only for what changed since the newest `updatedAt` in the cache, then
///   sweeps the server's rating keys: a filter on `updatedAt` can't report deletions, and a key
///   the cache doesn't have (missed while a resumed load's pages shifted) is fetched by key
///   (docs/research.md → Plex API).
/// - **Tracks** load per album when it's opened, and are cached until the album changes.
public struct LibrarySync: Sendable {
    public let library: any PlexLibrary
    public let section: String
    public let store: LibraryStore
    /// Items per request. Plex may send fewer; paging follows what it sends.
    public let pageSize: Int
    /// The first load saves its progress every this many pages, and whenever it stops.
    public let pagesPerSave: Int

    public init(
        library: any PlexLibrary, section: String, store: LibraryStore, pageSize: Int = 200,
        pagesPerSave: Int = 5
    ) {
        self.library = library
        self.section = section
        self.store = store
        self.pageSize = max(1, pageSize)
        self.pagesPerSave = max(1, pagesPerSave)
    }

    public typealias ProgressHandler = @Sendable (LibraryProgress) -> Void

    /// Loads the library if it never finished loading, and refreshes it otherwise.
    public func sync(progress: ProgressHandler? = nil) async throws {
        if await store.snapshot.isComplete {
            try await refresh(progress: progress)
        } else {
            try await load(progress: progress)
        }
    }

    /// The first load, or the rest of one that stopped: artists, then albums, page by page.
    public func load(progress: ProgressHandler? = nil) async throws {
        do {
            var checkpoint =
                await store.snapshot.checkpoint ?? LoadCheckpoint(phase: .artists, nextOffset: 0)
            await store.setCheckpoint(checkpoint)
            var pages = 0
            while true {
                try Task.checkCancellation()
                let (count, total, hasMore, next): (Int, Int, Bool, Int)
                switch checkpoint.phase {
                case .artists:
                    let page = try await library.artists(
                        section: section, start: checkpoint.nextOffset, size: pageSize)
                    await store.upsert(artists: page.items.map(Artist.init))
                    (count, total, hasMore, next) = (
                        page.items.count, page.totalSize, page.hasMore, page.offset + page.items.count
                    )
                case .albums:
                    let page = try await library.albums(
                        section: section, start: checkpoint.nextOffset, size: pageSize)
                    await store.upsert(albums: page.items.map(Album.init))
                    (count, total, hasMore, next) = (
                        page.items.count, page.totalSize, page.hasMore, page.offset + page.items.count
                    )
                }
                progress?(
                    LibraryProgress(
                        phase: checkpoint.phase == .artists ? .artists : .albums,
                        loaded: min(next, total), total: total))

                // An empty page with more promised would loop forever; treat it as the end.
                if hasMore, count > 0 {
                    checkpoint.nextOffset = next
                } else if checkpoint.phase == .artists {
                    checkpoint = LoadCheckpoint(phase: .albums, nextOffset: 0)
                } else {
                    break
                }
                await store.setCheckpoint(checkpoint)
                pages += 1
                if pages % pagesPerSave == 0 { try await store.save() }
            }
            await store.setCheckpoint(nil)
            await store.markSynced(at: Date())
            try await store.save()
        } catch {
            // Keep what arrived and where it stopped, so the next load resumes there.
            try? await store.save()
            throw error
        }
    }

    /// Fetches what changed since the last load, and removes what the server no longer has.
    public func refresh(progress: ProgressHandler? = nil) async throws {
        let snapshot = await store.snapshot
        guard snapshot.isComplete else { return try await load(progress: progress) }
        do {
            let changedArtists = try await allPages(phase: .artists, progress: progress) {
                try await library.artists(
                    section: section, updatedSince: snapshot.artistsUpdatedThrough ?? 0,
                    start: $0, size: $1)
            }
            await store.upsert(artists: changedArtists.map(Artist.init))
            let changedAlbums = try await allPages(phase: .albums, progress: progress) {
                try await library.albums(
                    section: section, updatedSince: snapshot.albumsUpdatedThrough ?? 0,
                    start: $0, size: $1)
            }
            await store.upsert(albums: changedAlbums.map(Album.init))
            try await sweep(progress: progress)
            await store.markSynced(at: Date())
            try await store.save()
        } catch {
            try? await store.save()
            throw error
        }
    }

    /// An album's tracks: from the cache while the album is unchanged, else from the server.
    /// When the server can't be reached, tracks cached before the album changed still play.
    public func tracks(album id: String) async throws -> [Track] {
        if let cached = await store.cachedTracks(album: id) { return cached }
        do {
            let tracks = try await library.tracks(album: id).map(Track.init)
            try await store.storeTracks(tracks, album: id)
            return tracks
        } catch {
            if let stale = await store.cachedTracks(album: id, allowStale: true) { return stale }
            throw error
        }
    }

    // MARK: Details (#126)

    /// An artist's or an album's details: from the cache while the item is unchanged, else from
    /// the server, cached for next time and for offline. When the server can't be reached,
    /// details cached before the item changed still show; `nil` when there are none at all.
    public func details(of id: String) async throws -> LibraryDetails? {
        let cached = await store.cachedDetails(id)
        if cached != nil, await store.hasCurrentDetails(id) { return cached }
        let snapshot = await store.snapshot
        let kind: LibraryDetails.Kind
        if snapshot.artists[id] != nil {
            kind = .artist
        } else if snapshot.albums[id] != nil {
            kind = .album
        } else {
            return cached
        }
        do {
            let fetched = try await fetchDetails([id], kind: kind, snapshot: snapshot)
            try await store.storeDetails(fetched)
            try await store.save()
            return fetched.first { $0.id == id } ?? cached
        } catch {
            if let cached { return cached }
            throw error
        }
    }

    /// Fetches the details of every artist and album that has none or stale ones, in batches of
    /// `batchSize` (one `/library/metadata/{key,key,…}` request each, as `PlexServerLibrary`
    /// batches them), saving after each batch so a fill that stops keeps what arrived. Meant to
    /// run behind the shelf after a load or refresh; it's cancellable between batches.
    ///
    /// - Returns: how many items it fetched details for, and how many of them changed tags.
    @discardableResult
    public func fillDetails(batchSize: Int = 100) async throws -> DetailsFill {
        let (artists, albums) = await store.itemsNeedingDetails()
        var fill = DetailsFill()
        for (kind, ids) in [(LibraryDetails.Kind.artist, artists), (.album, albums)] {
            for start in stride(from: 0, to: ids.count, by: max(1, batchSize)) {
                try Task.checkCancellation()
                let batch = Array(ids[start..<min(start + max(1, batchSize), ids.count)])
                let fetched = try await fetchDetails(batch, kind: kind, snapshot: await store.snapshot)
                fill.retagged += try await store.storeDetails(fetched)
                try await store.save()
                fill.fetched += fetched.count
            }
        }
        return fill
    }

    /// What `fillDetails` did.
    public struct DetailsFill: Hashable, Sendable {
        /// Items whose details were fetched.
        public var fetched = 0
        /// Items whose tags the details changed: grouping changes only when this isn't 0.
        public var retagged = 0
    }

    /// The details of `ids`, all of one kind. Plex skips a key it no longer knows; such an item
    /// gets empty details at its current `updatedAt`, so it isn't asked for again until it
    /// changes (or the sweep removes it).
    private func fetchDetails(
        _ ids: [String], kind: LibraryDetails.Kind, snapshot: LibrarySnapshot
    ) async throws -> [LibraryDetails] {
        var found: [LibraryDetails]
        switch kind {
        case .artist:
            found = try await library.artists(section: section, ratingKeys: ids).map(LibraryDetails.init)
        case .album:
            found = try await library.albums(section: section, ratingKeys: ids).map(LibraryDetails.init)
        }
        let returned = Set(found.map(\.id))
        for id in ids where !returned.contains(id) {
            let updatedAt = kind == .artist ? snapshot.artists[id]?.updatedAt : snapshot.albums[id]?.updatedAt
            found.append(LibraryDetails(id: id, kind: kind, updatedAt: updatedAt))
        }
        return found
    }

    // MARK: Helpers

    /// Compares the server's rating keys with the cache's: removes what's gone, fetches what's
    /// missing.
    private func sweep(progress: ProgressHandler?) async throws {
        progress?(LibraryProgress(phase: .sweep, loaded: 0, total: 2))
        let snapshot = await store.snapshot

        let artistKeys = Set(try await library.ratingKeys(section: section, kind: .artist))
        await store.removeArtists(snapshot.artists.keys.filter { !artistKeys.contains($0) })
        let missingArtists = artistKeys.filter { snapshot.artists[$0] == nil }
        if !missingArtists.isEmpty {
            let fetched = try await library.artists(section: section, ratingKeys: missingArtists.sorted())
            await store.upsert(artists: fetched.map(Artist.init))
        }
        progress?(LibraryProgress(phase: .sweep, loaded: 1, total: 2))

        let albumKeys = Set(try await library.ratingKeys(section: section, kind: .album))
        try await store.removeAlbums(snapshot.albums.keys.filter { !albumKeys.contains($0) })
        let missingAlbums = albumKeys.filter { snapshot.albums[$0] == nil }
        if !missingAlbums.isEmpty {
            let fetched = try await library.albums(section: section, ratingKeys: missingAlbums.sorted())
            await store.upsert(albums: fetched.map(Album.init))
        }
        progress?(LibraryProgress(phase: .sweep, loaded: 2, total: 2))
    }

    /// Every item of a paged list, reporting progress per page.
    private func allPages<Item>(
        phase: LibraryProgress.Phase, progress: ProgressHandler?,
        _ fetch: (_ start: Int, _ size: Int) async throws -> PlexPage<Item>
    ) async throws -> [Item] {
        var items: [Item] = []
        var start = 0
        while true {
            try Task.checkCancellation()
            let page = try await fetch(start, pageSize)
            items += page.items
            let next = page.offset + page.items.count
            progress?(LibraryProgress(phase: phase, loaded: min(next, page.totalSize), total: page.totalSize))
            guard page.hasMore, !page.items.isEmpty else { return items }
            start = next
        }
    }
}
