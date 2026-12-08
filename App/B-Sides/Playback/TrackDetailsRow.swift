import BSidesKit
import SwiftUI
import os

/// Beside Now Playing's cover, under the title and artist (frame `Mac · Shelf` → Inspector Title
/// Block, #78, #193): the format badge, "FLAC 16/44.1 · DIRECT", and the track's rating in five
/// stars, which a click sets. Sized to share the title's column, 200 pt beside the cover.
///
/// Grayscale like the rest of the interface (#102): the frame's green dot for direct play is a
/// grey one, filled for direct and hollow for transcoded.
struct TrackDetailsRow: View {
    let playback: AppPlayback
    /// The track's rating key.
    let item: String

    @State private var details: TrackDetails?

    var body: some View {
        // One row beside the cover, under the title (#193); a badge too long for it, such as a
        // transcoded one, puts the stars under it rather than truncate.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                badge
                Spacer(minLength: 8)
                stars
            }
            .frame(height: 16)
            VStack(alignment: .leading, spacing: 4) {
                badge
                stars
            }
        }
        .task(id: item) {
            details = nil
            details = await playback.details?.details(for: item)
            #if DEBUG
                // What the row shows, for checking a run without a screenshot; only an isolated
                // run, which never holds the owner's library, logs it (AGENTS.md → Running the app).
                guard StorageLocation.isIsolated else { return }
                Logger(subsystem: "com.silachev.bsides", category: "mac").notice(
                    "Track details: \(details?.format?.badge ?? "no format", privacy: .public), \(details?.stars.map { "\($0) stars" } ?? "not rated", privacy: .public)")
            #endif
        }
    }
}

extension TrackDetailsRow {
    @ViewBuilder
    fileprivate var badge: some View {
        if let format = details?.format {
            FormatBadge(format: format)
        }
    }

    fileprivate var stars: some View {
        StarRating(stars: details?.stars) { stars in
            details?.stars = stars
            Task { await playback.rate(item, stars: stars) }
        }
        .disabled(details == nil)
    }
}

/// "● FLAC 16/44.1 · DIRECT" in the mono face, grey.
struct FormatBadge: View {
    let format: TrackFormat

    var body: some View {
        HStack(spacing: 5) {
            Group {
                if format.delivery == .direct {
                    Circle().fill(Palette.ink2)
                } else {
                    Circle().strokeBorder(Palette.ink2, lineWidth: 1)
                }
            }
            .frame(width: 6, height: 6)
            Text(format.badge)
                .font(Typeface.mono(9, weight: .semibold))
                .tracking(0)
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            format.delivery == .direct
                ? "Format: \(format.badge), playing the file directly"
                : "Format: \(format.badge), transcoded by the server")
        .help(format.delivery == .direct ? "Plays the file as stored" : "The server converts it to AAC")
    }
}

/// Five stars: filled for the rating, half for a half star Plex may hold, hollow for the rest.
/// A click on a star sets that many; a click on the rating it has clears it (`TrackRating`).
struct StarRating: View {
    /// From 0 to 5 in halves; `nil` when unrated.
    let stars: Double?
    let rate: (Double?) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { star in
                Button {
                    rate(TrackRating.clicked(star, current: stars))
                } label: {
                    Image(systemName: symbol(for: star))
                        .font(.system(size: 10))
                        .foregroundStyle(Double(star) - 0.5 <= (stars ?? 0) ? Palette.ink : Palette.ink3)
                        .frame(width: 12, height: 16)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rating")
        .accessibilityValue(spoken)
        .accessibilityAdjustableAction { direction in
            let now = stars ?? 0
            switch direction {
            case .increment: rate(min(5, now.rounded(.down) + 1))
            case .decrement: rate(now <= 1 ? nil : now.rounded(.up) - 1)
            @unknown default: break
            }
        }
        .help("Rate this track")
    }

    private func symbol(for star: Int) -> String {
        let value = stars ?? 0
        if Double(star) <= value { return "star.fill" }
        if Double(star) - 0.5 <= value { return "star.leadinghalf.filled" }
        return "star"
    }

    private var spoken: String {
        guard let stars else { return "Not rated" }
        let number = stars == stars.rounded() ? String(Int(stars)) : String(stars)
        return stars == 1 ? "1 star" : "\(number) stars"
    }
}
