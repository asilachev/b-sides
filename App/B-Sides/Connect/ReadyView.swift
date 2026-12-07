import BSidesKit
import SwiftUI

/// The shelf of the loaded library, with the settings button and a note when a refresh behind it
/// failed (#55).
struct ReadyView: View {
    let model: ConnectModel
    let library: LoadedLibrary
    @Environment(\.playback) private var playback
    @State private var showsSettings = Self.launchSettings

    var body: some View {
        NavigationStack {
            LibraryShelf(model: model, library: library)
                .toolbar {
                    #if os(macOS)
                        // A small transport until the Mac window's mini player (#22).
                        if let playback {
                            ToolbarItem(placement: .navigation) {
                                ToolbarTransport(player: playback.player)
                            }
                        }
                    #endif
                    ToolbarItem(placement: .primaryAction) {
                        Button("Settings", systemImage: "gearshape") { showsSettings = true }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if let problem = model.refreshProblem {
                        RefreshNote(model: model, problem: problem)
                    }
                }
        }
        .sheet(isPresented: $showsSettings) {
            SettingsView(model: model, library: library)
        }
    }

    /// `-BSidesSettings YES` opens the settings sheet in a debug build, for screenshots: the
    /// simulator can't be tapped from a script.
    private static var launchSettings: Bool {
        #if DEBUG
            UserDefaults.standard.bool(forKey: "BSidesSettings")
        #else
            false
        #endif
    }
}

/// Says why the shelf may be out of date, under the shelf, with a retry.
struct RefreshNote: View {
    let model: ConnectModel
    let problem: ConnectProblem

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "icloud.slash")
                .foregroundStyle(.secondary)
            Text(problem.message + " Showing the library saved on this device.")
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(problem.recovery.title) { Task { await model.recoverRefresh() } }
                .font(.footnote.weight(.semibold))
        }
        .padding(14)
        .background(.background, in: .rect(cornerRadius: 14))
        .padding(.horizontal)
        .padding(.bottom, 8)
    }
}

/// The account, the library and sign-out.
struct SettingsView: View {
    let model: ConnectModel
    let library: LoadedLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsSignOut = false

    var body: some View {
        NavigationStack {
            Form {
                if library.isDemo {
                    Section {
                        LabeledContent("Library", value: "Demo Library")
                        Button("Leave the Demo") {
                            dismiss()
                            model.leaveDemo()
                        }
                    } footer: {
                        Text("Made-up artists and albums, to look around without a Plex account.")
                    }
                } else {
                    Section("Plex") {
                        LabeledContent("Account", value: "Signed in with plex.tv")
                        if let server = library.serverName {
                            LabeledContent("Server", value: server)
                        }
                        LabeledContent("Library", value: library.title)
                        LabeledContent("Albums", value: library.albums.count.formatted())
                        Button("Choose Another Library") {
                            dismiss()
                            Task { await model.chooseAnotherLibrary() }
                        }
                    }
                    Section {
                        Button("Sign Out", role: .destructive) { confirmsSignOut = true }
                    } footer: {
                        Text("Signing out removes your Plex sign-in and the library saved on this device.")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog(
                "Sign out of Plex?", isPresented: $confirmsSignOut, titleVisibility: .visible
            ) {
                Button("Sign Out", role: .destructive) {
                    dismiss()
                    Task { await model.signOut() }
                }
            } message: {
                Text("The library saved on this device is removed too.")
            }
        }
        #if os(macOS)
            .frame(minWidth: 420, minHeight: 360)
        #else
            .presentationDetents([.medium, .large])
        #endif
    }
}
