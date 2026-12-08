#if os(macOS)
import AppKit
import SwiftUI

/// The album under the pointer (frame `Mac · Shelf` → Mac Hover Tip, #22): its title in the
/// display face, then the artist and year, and what the user can do with it, on the ink colour.
struct ShelfHoverTip: View {
    let album: ShelfAlbum
    /// The middle album plays with Return and opens its card with Space (#151); another one
    /// comes to the middle with a click.
    let isMiddle: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(album.title)
                .font(Typeface.display(17))
                .foregroundStyle(.white)
            Text(meta)
                .font(Typeface.mono(8.5, weight: .medium))
                .tracking(0.6)
                .foregroundStyle(.white.opacity(0.7))
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Palette.ink, in: .rect(cornerRadius: 10))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shelf.hoverTip")
    }

    private var meta: String {
        var parts = [album.artist.uppercased()]
        if let year = album.year { parts.append(String(year)) }
        parts.append(isMiddle ? "RETURN TO PLAY" : "CLICK TO SELECT")
        return parts.joined(separator: " · ")
    }
}

/// Hands the scroll-wheel events over its own area to `handler`, which says whether it took
/// them: SwiftUI has no scroll-wheel event for a view that isn't a scroll view (#22).
///
/// It listens with a local event monitor while it's in a window, and passes on events for other
/// windows or outside its bounds untouched.
struct ScrollWheelMonitor: NSViewRepresentable {
    struct Event {
        enum Phase { case began, changed, ended, none }

        /// The larger of the two deltas, in points (lines for a plain wheel): a vertical wheel
        /// rolls the shelf too, since most mice have no other.
        let delta: Double
        let phase: Phase
        /// The system's own coasting after the fingers lift, which the shelf replaces with its
        /// own fling.
        let isMomentum: Bool
        /// A trackpad or a smooth-scrolling mouse, rather than a wheel that clicks.
        let isPrecise: Bool
        /// Seconds, on the event clock.
        let time: Double
    }

    let handler: (Event) -> Bool

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.handler = handler
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.handler = handler
    }

    final class MonitorView: NSView {
        var handler: ((Event) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(point), let handler = self.handler else { return event }
                return handler(Self.event(from: event)) ? nil : event
            }
        }

        // Clicks and hovers go through to the shelf above.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        static func event(from event: NSEvent) -> Event {
            let dx = Double(event.scrollingDeltaX)
            let dy = Double(event.scrollingDeltaY)
            let phase: Event.Phase =
                switch event.phase {
                case .began: .began
                case .changed: .changed
                case .ended, .cancelled: .ended
                default: .none
                }
            return Event(
                delta: abs(dx) >= abs(dy) ? dx : dy,
                phase: phase,
                isMomentum: !event.momentumPhase.isEmpty,
                isPrecise: event.hasPreciseScrollingDeltas,
                time: event.timestamp)
        }
    }
}
#endif
