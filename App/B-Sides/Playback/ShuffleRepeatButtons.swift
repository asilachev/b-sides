import BSidesKit
import SwiftUI

/// Shuffle (#77): shuffles the rest of the album, or puts it back in order (docs/design.md → The
/// queue). Grayscale like the rest of the interface (#102): ink when on, a quiet grey when off,
/// with a dot under it when on, so the state doesn't hang on the shade alone.
struct ShuffleButton: View {
    let player: Player
    var size = 15.0

    var body: some View {
        let isOn = player.queue.isShuffled
        Button {
            Task { await player.toggleShuffle() }
        } label: {
            ModeIcon(systemImage: "shuffle", isOn: isOn, size: size)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel("Shuffle")
        .accessibilityValue(isOn ? "On" : "Off")
        .help(isOn ? "Shuffle is on" : "Shuffle")
    }
}

/// Repeat (#77): each click moves off → all → one → off, as in the Music app; repeat one shows
/// the "1" icon.
struct RepeatButton: View {
    let player: Player
    var size = 15.0

    var body: some View {
        let mode = player.queue.repeatMode
        Button {
            Task { await player.cycleRepeatMode() }
        } label: {
            ModeIcon(systemImage: mode == .one ? "repeat.1" : "repeat", isOn: mode != .off, size: size)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel("Repeat")
        .accessibilityValue(Self.spoken(mode))
        .help("Repeat: \(Self.spoken(mode))")
    }

    static func spoken(_ mode: PlayQueue<String>.RepeatMode) -> String {
        switch mode {
        case .off: "Off"
        case .all: "All"
        case .one: "One"
        }
    }
}

private struct ModeIcon: View {
    let systemImage: String
    let isOn: Bool
    let size: Double

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: systemImage)
                .font(.system(size: size, weight: .semibold))
            Circle()
                .frame(width: 4, height: 4)
                .opacity(isOn ? 1 : 0)
        }
        .foregroundStyle(isOn ? Palette.ink : Palette.ink3)
        .frame(minWidth: 28, minHeight: 28)
        .contentShape(.rect)
    }
}
