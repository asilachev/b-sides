#if os(macOS)
import BSidesKit
import SwiftUI
import os

/// How the Genres & more list groups the library (#126): genres with their styles, moods,
/// decades, labels or collections. Saved (`StorageLocation.defaults`), so an isolated run keeps
/// its own.
enum TagGrouping: String, CaseIterable, Identifiable {
    case genres, moods, decades, labels, collections

    static let defaultsKey = "BrowseGrouping"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .genres: "Genres & styles"
        case .moods: "Moods"
        case .decades: "Decades"
        case .labels: "Labels"
        case .collections: "Collections"
        }
    }

    /// The kinds of tag listed, each in its own section.
    var kinds: [LibraryTag.Kind] {
        switch self {
        case .genres: [.genre, .style]
        case .moods: [.mood]
        case .decades: [.decade]
        case .labels: [.label]
        case .collections: [.collection]
        }
    }

    static func sectionName(_ kind: LibraryTag.Kind) -> String {
        switch kind {
        case .genre: "Genres"
        case .style: "Styles"
        case .mood: "Moods"
        case .decade: "Decades"
        case .label: "Labels"
        case .collection: "Collections"
        }
    }

    /// What the list says when the library has none of a kind.
    static func emptyNote(_ kind: LibraryTag.Kind) -> String {
        switch kind {
        case .genre: "No genres in this library"
        case .style: "No styles in this library"
        case .mood: "No moods yet: they arrive with the albums' details"
        case .decade: "No years in this library"
        case .label: "No labels in this library"
        case .collection: "No collections on this server"
        }
    }
}

/// The head of an artist's page (#126; frame `08 Artist` on the iPhone): the photo, the name's
/// countries and genres, the biography and the similar artists in the library, above the shelf
/// of the artist's albums. Everything comes from the cached details, so it shows offline; the
/// server is asked only when they're missing or stale (`ConnectModel.details(for:)`).
struct ArtistHeader: View {
    let artist: LibraryArtist
    let model: ConnectModel
    let library: LoadedLibrary
    let browse: LibraryBrowse
    let covers: CoverStore
    /// Opens another artist of the library, from Similar.
    let choose: (LibraryArtist.ID) -> Void

    @State private var details: LibraryDetails?
    @State private var isExpanded = false

    private static let photoSize = 72.0

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            photo
            VStack(alignment: .leading, spacing: 6) {
                if !facts.isEmpty {
                    Text(facts)
                        .font(Typeface.mono(9.5, weight: .medium))
                        .tracking(0.8)
                        .foregroundStyle(Palette.ink3)
                        .lineLimit(1)
                }
                summary
                similar
            }
            .frame(maxWidth: 640, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.top, ShelfLayout.macHeaderTop)
        .textSelection(.enabled)
        .task(id: artist.id) {
            isExpanded = false
            guard let key = artist.ratingKey else {
                details = nil
                return
            }
            // The cache first, so it shows straight away and offline; then the server, if stale.
            details = await model.cachedDetails(for: key)
            details = await model.details(for: key) ?? details
            #if DEBUG
            Logger(subsystem: "com.silachev.bsides", category: "mac").notice(
                "Artist page: \(artist.id, privacy: .public), summary \(details?.summary != nil), \(details?.tags.count ?? 0) tags, similar \(similarInLibrary.count) in library of \(details?.similar.count ?? 0)")
            #endif
        }
    }

    // MARK: Parts

    /// The artist's photo in a circle; a drawn one while it loads or when Plex has none.
    private var photo: some View {
        let cached = artist.ratingKey.flatMap { library.artists[$0] }
        let subject = ShelfAlbum(
            Album(id: "artist:\(artist.id)", title: artist.name, artistName: artist.name, thumb: cached?.thumb))
        return InspectorCover(album: artist.isVarious ? nil : subject, covers: covers, size: Self.photoSize)
            .frame(width: Self.photoSize, height: Self.photoSize)
            .clipShape(.circle)
            .overlay { Circle().strokeBorder(.black.opacity(0.08), lineWidth: 1) }
    }

    /// "ICELAND · FOLK · CHAMBER FOLK · 4 ALBUMS"
    private var facts: String {
        let cached = artist.ratingKey.flatMap { library.artists[$0] }
        var parts = details?.countries ?? cached?.countries ?? []
        parts += Array((details?.genres ?? cached?.genres ?? []).prefix(2))
        parts += Array((details?.styles ?? cached?.styles ?? []).prefix(2))
        parts.append(MacBrowseView.count(artist.albumCount, "album"))
        return parts.map { $0.uppercased() }.joined(separator: " · ")
    }

    @ViewBuilder
    private var summary: some View {
        if artist.isVarious {
            Text("Compilations: albums by several artists.")
                .font(.system(size: 13))
                .foregroundStyle(Palette.ink2)
        } else if let text = details?.summary {
            VStack(alignment: .leading, spacing: 2) {
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(isExpanded ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
                if text.count > 220 {
                    Button(isExpanded ? "LESS" : "MORE") { isExpanded.toggle() }
                        .buttonStyle(.plain)
                        .font(Typeface.mono(9.5, weight: .medium))
                        .tracking(0.8)
                        .foregroundStyle(Palette.ink)
                }
            }
        }
    }

    /// The similar artists the library has, as chips that open them. Plex names others too,
    /// from its online agent; those can't be opened, so they're left out (docs/design.md).
    private var similarInLibrary: [LibraryArtist] {
        browse.similar(details?.similar ?? []).compactMap(\.artist).filter { $0.id != artist.id }
    }

    @ViewBuilder
    private var similar: some View {
        let artists = Array(similarInLibrary.prefix(6))
        if !artists.isEmpty {
            HStack(spacing: 6) {
                Text("SIMILAR")
                    .font(Typeface.mono(9.5, weight: .medium))
                    .tracking(0.8)
                    .foregroundStyle(Palette.ink3)
                ForEach(artists) { other in
                    Button {
                        choose(other.id)
                    } label: {
                        Text(other.name)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(.white, in: .capsule)
                            .overlay { Capsule().strokeBorder(.black.opacity(0.1), lineWidth: 1) }
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .help("Show \(other.name)")
                }
            }
            .padding(.top, 2)
        }
    }
}

/// An album's notes and tags in the inspector's Album pane (#126): its moods, styles and
/// collections, and the review Plex keeps, from the cached details, so they show offline too.
struct AlbumNotes: View {
    let model: ConnectModel
    let albumID: String

    @State private var details: LibraryDetails?
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let details, !details.tags.isEmpty {
                Text(details.tags.map { $0.uppercased() }.joined(separator: " · "))
                    .font(Typeface.mono(9.5, weight: .medium))
                    .tracking(0.8)
                    .foregroundStyle(Palette.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let text = details?.summary {
                Text(text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(isExpanded ? nil : 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if text.count > 200 {
                    Button(isExpanded ? "LESS" : "MORE") { isExpanded.toggle() }
                        .buttonStyle(.plain)
                        .font(Typeface.mono(9.5, weight: .medium))
                        .tracking(0.8)
                        .foregroundStyle(Palette.ink)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: albumID) {
            details = await model.cachedDetails(for: albumID)
            // Rolling past albums shouldn't ask the server for each one's details.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            details = await model.details(for: albumID) ?? details
            #if DEBUG
            Logger(subsystem: "com.silachev.bsides", category: "mac").notice(
                "Album notes: \(albumID, privacy: .public), summary \(details?.summary != nil), \(details?.tags.count ?? 0) tags")
            #endif
        }
    }
}
#endif
