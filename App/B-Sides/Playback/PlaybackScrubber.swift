import BSidesKit
import SwiftUI
import os

/// The scrubber (frame `Mac · Shelf` → Inspector Scrubber, #70) as a seekprint (→ Inspector
/// Seekprint, #79): the track's loudness as a row of bars, the played part in the accent, with
/// elapsed on the left and what remains on the right. Without levels, such as a track the server
/// hasn't analysed, it's the plain slider.
///
/// A click seeks there; a drag shows where it will land and seeks when let go. ← and → move ten
/// seconds, and VoiceOver adjusts it the same way. `Seekprint` and `PlaybackTimes` in BSidesKit
/// do the sums.
struct PlaybackScrubber: View {
    let playback: AppPlayback
    /// The bars' height; the frame's is 30 pt.
    var height = 30.0
    /// The times either side of the bars on one line, as compact Now Playing has them (#193),
    /// rather than under them.
    var timesBeside = false

    /// The playing track's levels, once they arrive.
    @State private var levels: Levels?
    /// Where the scrubber is being dragged to, from 0 to 1, while it is.
    @State private var dragged: Double?

    private struct Levels: Equatable {
        var item: String
        var values: [Double]
    }

    private var player: Player { playback.player }

    var body: some View {
        let times = PlaybackTimes(elapsed: player.elapsed, duration: player.duration)
        let shown = dragged.map(times.scrubbed(to:)) ?? times
        let item = player.track?.item
        Group {
            if timesBeside {
                // One line, the times either side of the bars (#193).
                HStack(spacing: 8) {
                    elapsedText(shown)
                        .frame(minWidth: 30, alignment: .leading)
                    bar(times, shown, item: item)
                    remainingText(shown)
                        .frame(minWidth: 34, alignment: .trailing)
                }
            } else {
                VStack(spacing: 6) {
                    bar(times, shown, item: item)
                    HStack {
                        elapsedText(shown)
                        Spacer()
                        remainingText(shown)
                    }
                }
            }
        }
        .task(id: item) {
            guard let item, let source = playback.levels else { return }
            let values = await source.levels(for: item)
            guard !Task.isCancelled else { return }
            levels = values.map { Levels(item: item, values: $0) }
            #if DEBUG
                // Which scrubber shows, for checking a run without a screenshot; no titles.
                Logger(subsystem: "com.silachev.bsides", category: "mac").notice(
                    "Scrubber: \(values.map { "seekprint from \($0.count) levels" } ?? "plain slider, no levels", privacy: .public)")
            #endif
        }
    }

    @ViewBuilder
    private func bar(_ times: PlaybackTimes, _ shown: PlaybackTimes, item: String?) -> some View {
        if let levels, levels.item == item, !levels.values.isEmpty {
            SeekprintBars(
                levels: levels.values, fraction: dragged ?? times.fraction, height: height,
                dragged: $dragged, seek: { seek(toFraction: $0, times) },
                step: { step($0, times) }
            )
            .disabled(player.track == nil || player.duration == nil)
            .accessibilityValue(value(shown, times))
        } else {
            slider(times)
                .accessibilityValue(value(shown, times))
        }
    }

    private func elapsedText(_ shown: PlaybackTimes) -> some View {
        Text(shown.elapsedText)
            .foregroundStyle(Palette.ink)
            .modifier(TimeStyle())
    }

    private func remainingText(_ shown: PlaybackTimes) -> some View {
        Text(shown.remainingText ?? "")
            .foregroundStyle(Palette.ink2)
            .modifier(TimeStyle())
    }

    /// The times in the mono face; VoiceOver hears them in the scrubber's value instead.
    private struct TimeStyle: ViewModifier {
        func body(content: Content) -> some View {
            content
                .font(Typeface.mono(10, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .accessibilityHidden(true)
        }
    }

    private func value(_ shown: PlaybackTimes, _ times: PlaybackTimes) -> String {
        "\(shown.elapsedText) of \(PlaybackTimes.format(times.duration ?? 0))"
    }

    private func seek(toFraction fraction: Double, _ times: PlaybackTimes) {
        if let seconds = times.seconds(atFraction: fraction) { player.seek(to: seconds) }
    }

    private func step(_ steps: Int, _ times: PlaybackTimes) {
        if let seconds = times.seconds(steppedBy: steps) { player.seek(to: seconds) }
    }

    /// The plain slider, for a track without levels (#70).
    private func slider(_ times: PlaybackTimes) -> some View {
        Slider(
            value: Binding(
                get: { dragged ?? times.fraction },
                set: { value in
                    if dragged != nil {
                        dragged = value
                    } else {
                        seek(toFraction: value, times)
                    }
                }),
            in: 0...1
        ) {
            Text("Position")
        } onEditingChanged: { editing in
            if editing {
                dragged = times.fraction
            } else {
                if let dragged { seek(toFraction: dragged, times) }
                dragged = nil
            }
        }
        .labelsHidden()
        .controlSize(.small)
        .tint(Palette.played)
        .disabled(player.track == nil || player.duration == nil)
        .frame(height: height)
    }
}
