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
        VStack(spacing: 6) {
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
            HStack {
                Text(shown.elapsedText)
                    .foregroundStyle(Palette.ink)
                Spacer()
                Text(shown.remainingText ?? "")
                    .foregroundStyle(Palette.ink2)
            }
            .font(Typeface.mono(10, weight: .medium))
            .monospacedDigit()
            .accessibilityHidden(true)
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
        .tint(Palette.accent)
        .disabled(player.track == nil || player.duration == nil)
        .frame(height: height)
    }
}

/// The seekprint's bars (frame → Inspector Seekprint): 2 pt apart, about 4 pt wide, as many as
/// fit, centred on the row's middle with rounded ends; played ones in the accent, the rest light
/// grey (#D5D8DD).
private struct SeekprintBars: View {
    let levels: [Double]
    let fraction: Double
    let height: Double
    @Binding var dragged: Double?
    let seek: (Double) -> Void
    let step: (Int) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var isFocused: Bool

    static let gap = 2.0
    static let barWidth = 4.0
    static let unplayed = Color(red: 0xD5 / 255, green: 0xD8 / 255, blue: 0xDD / 255)

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let count = max(Int((width + Self.gap) / (Self.barWidth + Self.gap)), 1)
            let print = Seekprint(levels: levels, bars: count)
            let played = print.playedBars(atFraction: fraction)
            Canvas { context, size in
                let barWidth = (size.width - Self.gap * Double(print.count - 1)) / Double(print.count)
                for (index, share) in print.heights.enumerated() {
                    let barHeight = max(share * size.height, 2)
                    let rect = CGRect(
                        x: Double(index) * (barWidth + Self.gap), y: (size.height - barHeight) / 2,
                        width: barWidth, height: barHeight)
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: 1),
                        with: .color(index < played ? Palette.accent : Self.unplayed))
                }
            }
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isEnabled else { return }
                        isFocused = true
                        dragged = Seekprint.fraction(atX: value.location.x, width: width)
                    }
                    .onEnded { value in
                        guard isEnabled else { return }
                        seek(Seekprint.fraction(atX: value.location.x, width: width))
                        dragged = nil
                    })
        }
        .frame(height: height)
        .focusable(isEnabled)
        .focused($isFocused)
        .onKeyPress(.leftArrow) {
            step(-1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            step(1)
            return .handled
        }
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }
}
