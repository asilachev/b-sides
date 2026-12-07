#if os(macOS)
import BSidesKit
import SwiftUI

/// The Settings window, ⌘, (#22): the iPhone's settings sheet (#55) in the Mac's own window.
/// Before a library is open there is nothing to set, so it says how to get one.
struct MacSettings: View {
    let model: ConnectModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if case .ready(let library) = model.phase {
                SettingsForm(model: model, library: library) { dismiss() }
            } else {
                ContentUnavailableView(
                    "Not Signed In", systemImage: "person.crop.circle",
                    description: Text("Sign in with Plex, or try the demo, in the B-Sides window."))
            }
        }
        .frame(width: 460)
        .frame(minHeight: 260)
    }
}

/// A connect screen on the Mac (#22): a card of a sensible width in the middle of the window,
/// with its title above and its buttons below, rather than a phone screen stretched across it.
struct ConnectCard<Content: View, Actions: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.title2.weight(.bold))
            content
                .frame(maxHeight: 420)
                .clipShape(.rect(cornerRadius: 10))
            HStack {
                actions
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(.background, in: .rect(cornerRadius: 16))
        .shadow(color: .black.opacity(0.08), radius: 20, y: 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background)
    }
}
#endif
