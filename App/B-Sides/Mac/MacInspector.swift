#if os(macOS)
import AVKit
import BSidesKit
import SwiftUI

/// The inspector beside the Mac's shelf (frame `Mac · Shelf` → Inspector, #22, #70): Now Playing
/// while something is loaded, else the album in the middle of the shelf. Its head switches
/// between the two with one click; `MacInspectorPane` in BSidesKit decides which shows.
struct MacInspector: View {
    let model: ConnectModel
    let library: LoadedLibrary
    /// The shelf's middle album is read here, not by the window, so a roll of the shelf redraws
    /// the inspector and not the whole window (#149).
    let selection: ShelfSelection
    let covers: CoverStore
    /// The pane on show.
    let pane: MacInspectorPane.Pane
    let choose: (MacInspectorPane.Pane) -> Void
    let hide: () -> Void

    @Environment(\.playback) private var playback
    @Environment(\.openWindow) private var openWindow

    /// The inspector's coordinate space, from the top of its head.
    nonisolated static let space = "inspector"

    var body: some View {
        VStack(spacing: 0) {
            head
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 10)
            switch pane {
            case .nowPlaying:
                if let playback {
                    NowPlayingInspector(model: model, playback: playback, library: library, covers: covers)
                }
            case .album:
                AlbumInspector(model: model, library: library, album: selection.album, covers: covers)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Now Playing measures its list against the whole inspector in a debug run (#193).
        .coordinateSpace(.named(Self.space))
        .background {
            if pane == .nowPlaying {
                // The frame's wash, in a neutral grey (#102), fading to white halfway down.
                LinearGradient(
                    stops: [.init(color: Palette.nowPlayingWash, location: 0), .init(color: .white, location: 0.55)],
                    startPoint: .top, endPoint: .bottom)
            } else {
                Palette.background
            }
        }
        .environment(\.colorScheme, .light)
    }

    /// "NOW PLAYING" and "ALBUM" on the left, AirPlay, the mini player and hiding the
    /// inspector on the right (frame → Inspector Head).
    private var head: some View {
        HStack(spacing: 14) {
            paneButton("Now Playing", .nowPlaying)
                .disabled(!(playback?.hasTrack ?? false))
            paneButton("Album", .album)
            Spacer(minLength: 8)
            RoutePicker()
                .frame(width: 18, height: 18)
                .help("AirPlay")
            Button("Mini Player", systemImage: "pip") { openWindow(id: "mini-player") }
                .help("Open the mini player")
            Button("Hide Inspector", systemImage: "sidebar.trailing") { hide() }
                .help("Hide the inspector")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .foregroundStyle(Palette.ink2)
    }

    private func paneButton(_ title: String, _ target: MacInspectorPane.Pane) -> some View {
        let selected = pane == target
        return Button {
            choose(target)
        } label: {
            Text(title.uppercased())
                .font(Typeface.mono(9.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(selected ? Palette.ink : Palette.ink3)
                .contentShape(.rect)
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The system's AirPlay and output picker (docs/design.md → The queue: "AirPlay comes from the
/// system picker").
private struct RoutePicker: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.isRoutePickerButtonBordered = false
        // AppKit's own view: SwiftUI's `focusEffectDisabled` doesn't reach it (#95).
        picker.focusRingType = .none
        return picker
    }

    func updateNSView(_ picker: AVRoutePickerView, context: Context) {}
}

/// A square cover, or its spine colour while it loads (#22, #70).
struct InspectorCover: View {
    let album: ShelfAlbum?
    let covers: CoverStore
    /// Its side in points.
    let size: Double

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let pixels = Int((size * displayScale).rounded())
        ZStack {
            if let album {
                covers.dressed(album).spine.color
                if let image = covers.image(album, pixels: pixels) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                }
            } else {
                Palette.panel
                Image(systemName: "music.note")
                    .font(.system(size: size / 3))
                    .foregroundStyle(Palette.ink3)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: size)
        .accessibilityHidden(true)
        .task(id: album.map { CoverStore.Key($0, pixels: pixels) }) {
            guard let album else { return }
            await covers.load(album, pixels: pixels)
        }
    }
}
#endif

#if os(macOS)
/// Brings back the hidden inspector (frame `Mac · Shelf · inspector hidden (#152)`): a small
/// floating Liquid Glass button at the top right of the main area, above the sort chips and the
/// view switch, so the window shows how to get the inspector back without a toolbar (#95). The
/// View menu's Show Inspector (⌥⌘I) does the same.
struct ShowInspectorButton: View {
    let show: () -> Void

    /// Its side, and how far it sits from the main area's top: clear of the header's chips,
    /// which start about 40 pt down.
    static let size = 28.0
    static let top = 6.0

    var body: some View {
        Button(action: show) {
            Image(systemName: "sidebar.trailing")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: Self.size, height: Self.size)
                // A floating control, so glass (docs/design.md → Liquid Glass).
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help("Show Inspector (\(MacCommand.toggleInspector.shortcut.description))")
        .accessibilityLabel("Show Inspector")
        .accessibilityIdentifier("showInspector")
        .padding(.top, Self.top)
        .padding(.trailing, ShelfLayout.macMargin)
    }
}
#endif
