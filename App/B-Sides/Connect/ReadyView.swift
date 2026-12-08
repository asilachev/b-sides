import BSidesKit
import SwiftUI

/// The shelf of the loaded library, with the settings button and a note when a refresh behind it
/// failed (#55). On the Mac, the library window with its sidebar and inspector (#22).
struct ReadyView: View {
    let model: ConnectModel
    let library: LoadedLibrary
    @State private var showsSettings = Self.launchSettings
    @State private var covers = CoverStore(cache: CoverCache(library: UnreachableLibrary(), directory: nil))

    var body: some View {
        content
            .task(id: model.libraryGeneration) {
                // Covers live in one folder per server; the demo's in its own (#8).
                let server = library.isDemo ? "demo" : model.choice?.serverID ?? "_"
                covers = CoverStore(library: model.library ?? UnreachableLibrary(), server: server)
            }
    }

    @ViewBuilder
    private var content: some View {
        #if os(macOS)
        // The settings live in the app's Settings window (⌘,) on the Mac.
        MacLibraryWindow(model: model, library: library, covers: covers)
        #else
        NavigationStack {
            LibraryShelf(model: model, library: library, covers: covers)
                .toolbar {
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
        #endif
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

/// The account, the library and sign-out, in a sheet on the iPhone.
struct SettingsView: View {
    let model: ConnectModel
    let library: LoadedLibrary
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsForm(model: model, library: library) { dismiss() }
                .navigationTitle("Settings")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        #if os(macOS)
            .frame(minWidth: 420, minHeight: 360)
        #else
            .presentationDetents([.medium, .large])
        #endif
    }
}

/// The settings themselves: the sheet's on the iPhone, the Settings window's on the Mac (#22).
struct SettingsForm: View {
    let model: ConnectModel
    let library: LoadedLibrary
    /// Closes the sheet or the window before an action that leaves the library.
    let close: () -> Void
    @State private var confirmsSignOut = false
    @Environment(\.lastFM) private var lastFM

    var body: some View {
        Form {
            if library.isDemo {
                Section {
                    LabeledContent("Library", value: "Demo Library")
                    Button("Leave the Demo") {
                        close()
                        model.leaveDemo()
                    }
                } footer: {
                    Text("Made-up artists and albums, to look around without a Plex account.")
                }
                StorageSettingsSection()
            } else {
                Section("Plex") {
                    LabeledContent("Account", value: "Signed in with plex.tv")
                    if let server = library.serverName {
                        LabeledContent("Server", value: server)
                    }
                    LabeledContent("Library", value: library.title)
                    LabeledContent("Albums", value: library.albums.count.formatted())
                    Button("Choose Another Library") {
                        close()
                        Task { await model.chooseAnotherLibrary() }
                    }
                }
                StorageSettingsSection()
                if let lastFM {
                    LastFMSettings(lastFM: lastFM)
                }
                Section {
                    Button("Sign Out", role: .destructive) { confirmsSignOut = true }
                } footer: {
                    Text("Signing out removes your Plex sign-in and the library saved on this device.")
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "Sign out of Plex?", isPresented: $confirmsSignOut, titleVisibility: .visible
        ) {
            Button("Sign Out", role: .destructive) {
                close()
                Task { await model.signOut() }
            }
        } message: {
            Text("The library saved on this device is removed too.")
        }
    }
}
