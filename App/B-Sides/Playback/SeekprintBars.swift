import BSidesKit
import SwiftUI

/// The seekprint's bars (frame `Mac · Shelf` → Inspector Seekprint, #79, refined in #97): fine
/// bars with round ends, 2 pt wide and 1.5 pt apart, as many as fit (about 85 in the inspector),
/// mirrored about the row's middle so the track reads as one soft envelope. The played part is in
/// the accent and the rest a quiet grey; the bar under the playhead fills partway, so the accent
/// glides rather than stepping. `Seekprint` smooths and eases the heights, `SeekprintLayout`
/// places the bars.
///
/// A click seeks there; a drag shows where it will land and seeks when let go; ← and → step, and
/// VoiceOver adjusts it the same way.
struct SeekprintBars: View {
    let levels: [Double]
    let fraction: Double
    let height: Double
    @Binding var dragged: Double?
    let seek: (Double) -> Void
    let step: (Int) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var isFocused: Bool

    static let gap = 1.5
    static let barWidth = 2.0
    /// The unplayed bars: a quiet grey, lighter than the frame's #D5D8DD so the fine bars don't
    /// read as a block.
    static let unplayed = Color(red: 0xD9 / 255, green: 0xDC / 255, blue: 0xE1 / 255)

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let layout = SeekprintLayout(width: width, barWidth: Self.barWidth, gap: Self.gap)
            let print = Seekprint(levels: levels, bars: layout.count)
            Canvas { context, size in
                Self.draw(print, layout: layout, fraction: fraction, in: &context, size: size)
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
        // It takes ← and → once clicked, but draws no ring: "remove focus!" (#95).
        .focusEffectDisabled()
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

    /// Draws the bars: grey, then the played share of each in the accent, clipped to the bar so
    /// the one under the playhead fills partway.
    static func draw(
        _ print: Seekprint, layout: SeekprintLayout, fraction: Double,
        in context: inout GraphicsContext, size: CGSize
    ) {
        let barWidth = layout.barWidth
        for (index, share) in print.heights.enumerated() {
            // At least a round dot, so the quietest moments still show.
            let barHeight = max(share * size.height, barWidth)
            let rect = CGRect(
                x: layout.x(ofBar: index), y: (size.height - barHeight) / 2,
                width: barWidth, height: barHeight)
            let bar = Path(roundedRect: rect, cornerRadius: barWidth / 2)
            let played = layout.played(ofBar: index, atFraction: fraction)
            if played < 1 {
                context.fill(bar, with: .color(unplayed))
            }
            if played > 0 {
                var playedPart = context
                playedPart.clip(to: Path(CGRect(x: rect.minX, y: 0, width: barWidth * played, height: size.height)))
                playedPart.fill(bar, with: .color(Palette.played))
            }
        }
    }
}
