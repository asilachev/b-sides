import BSidesKit
import SwiftUI

/// The app's root: one screen per `ConnectPhase`, from sign-in to the shelf (#55).
///
/// These screens use plain native controls: the owner asked to build first, and the designed
/// versions follow in #4.
struct ConnectView: View {
    let model: ConnectModel
    @State private var webSignIn = WebSignIn()

    var body: some View {
        Group {
            switch model.phase {
            case .starting:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .signedOut, .signingIn:
                SignInView(model: model)
            case .choosingServer(let servers):
                ConnectStack {
                    ServerListView(model: model, servers: servers)
                }
            case .choosingLibrary(let server, let sections):
                ConnectStack {
                    LibraryListView(model: model, server: server, sections: sections)
                }
            case .loading(let progress):
                LoadingView(progress: progress)
            case .ready(let library):
                ReadyView(model: model, library: library)
            case .failed(let problem):
                ProblemView(model: model, problem: problem)
            }
        }
        // The sign-in sheet follows the phase: open while plex.tv waits, closed once it's done.
        .onChange(of: model.phase, initial: true) { _, phase in
            if case .signingIn(let url?) = phase {
                if !webSignIn.isOpen {
                    webSignIn.open(url) { model.cancelSignIn() }
                }
            } else {
                webSignIn.close()
            }
        }
    }
}

/// The server and library lists: in a navigation stack on the iPhone, for their toolbars; on the
/// Mac they're cards in the window, with their buttons in them (#22).
struct ConnectStack<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        content
        #else
        NavigationStack { content }
        #endif
    }
}

/// The first screen: sign in with plex.tv, or look around the demo.
struct SignInView: View {
    let model: ConnectModel

    private var isWaiting: Bool {
        if case .signingIn = model.phase { true } else { false }
    }

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            VStack(spacing: 10) {
                Text("B-Sides")
                    .font(.largeTitle.weight(.heavy))
                Text("The music on your Plex server, as a shelf of records.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            VStack(spacing: 14) {
                Button {
                    Task { await model.signIn() }
                } label: {
                    Group {
                        if isWaiting {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Waiting for plex.tv…")
                            }
                        } else {
                            Text("Sign In with Plex")
                        }
                    }
                    .frame(maxWidth: 320)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isWaiting)
                // The prominent button answers Return, as the Mac's default button does (HIG →
                // Buttons, #201).
                .keyboardShortcut(.defaultAction)

                Button("Try the Demo") {
                    Task { await model.tryDemo() }
                }
                .controlSize(.large)
                .disabled(isWaiting)

                Text("B-Sides talks only to plex.tv and your Plex servers.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background.ignoresSafeArea())
    }
}

/// The user's servers, each saying whether it answers.
struct ServerListView: View {
    let model: ConnectModel
    let servers: [PlexServer]?

    var body: some View {
        #if os(macOS)
        ConnectCard(title: "Choose a Server") {
            list
        } actions: {
            Button("Sign Out") { Task { await model.signOut() } }
            Spacer()
            Button("Check Again") { Task { await model.retry() } }
        }
        #else
        list
            .navigationTitle("Choose a Server")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Sign Out") { Task { await model.signOut() } }
                }
            }
        #endif
    }

    private var list: some View {
        Group {
            if let servers {
                if servers.isEmpty {
                    ContentUnavailableView {
                        Label("No Plex Servers", systemImage: "server.rack")
                    } description: {
                        Text("Your Plex account has no servers B-Sides can use.")
                    } actions: {
                        Button("Check Again") { Task { await model.retry() } }
                    }
                } else {
                    List(servers) { server in
                        Button {
                            Task { await model.choose(server) }
                        } label: {
                            ServerRow(server: server, status: model.serverStatuses[server.id])
                        }
                        .buttonStyle(.plain)
                    }
                    .refreshable { await model.retry() }
                }
            } else {
                ProgressView("Asking plex.tv for your servers…")
                    .frame(maxWidth: .infinity, minHeight: 200)
            }
        }
    }
}

struct ServerRow: View {
    let server: PlexServer
    let status: PlexServerStatus?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "server.rack")
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(server.name)
                    .font(.headline)
                Text(owner)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let status {
                    Text(status.message(serverName: server.name))
                        .font(.footnote)
                        .foregroundStyle(isTrouble(status) ? Color.orange : Color.secondary)
                }
            }
            Spacer()
            if status == .connecting {
                ProgressView()
            } else {
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(.rect)
        .padding(.vertical, 4)
    }

    private var owner: String {
        if server.isOwned { return "Your server" }
        if let owner = server.ownerName, !owner.isEmpty { return "Shared by \(owner)" }
        return "Shared with you"
    }

    private func isTrouble(_ status: PlexServerStatus) -> Bool {
        switch status {
        case .offline, .unauthorized, .startingUp: true
        case .connecting, .connected: false
        }
    }
}

/// A server's music libraries; several can be picked and merge into one shelf.
struct LibraryListView: View {
    let model: ConnectModel
    let server: PlexServer
    let sections: [PlexSection]?
    @State private var picked: Set<String> = []

    var body: some View {
        #if os(macOS)
        ConnectCard(title: server.name) {
            list
        } actions: {
            Button("Servers") { Task { await model.backToServers() } }
            Spacer()
            openButton
                .keyboardShortcut(.defaultAction)
        }
        #else
        list
            .navigationTitle(server.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Servers") { Task { await model.backToServers() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    openButton
                }
            }
        #endif
    }

    private var openButton: some View {
        Button("Open") {
            let chosen = (sections ?? []).filter { picked.contains($0.key) }
            Task { await model.open(chosen, on: server) }
        }
        .disabled(picked.isEmpty)
    }

    private var list: some View {
        Group {
            if let sections {
                if sections.isEmpty {
                    ContentUnavailableView {
                        Label("No Music", systemImage: "music.note")
                    } description: {
                        Text("\(server.name) has no music libraries.")
                    } actions: {
                        Button("Choose Another Server") { Task { await model.backToServers() } }
                    }
                } else {
                    List {
                        Section {
                            ForEach(sections, id: \.key) { section in
                                Button {
                                    toggle(section.key)
                                } label: {
                                    HStack {
                                        Text(section.title)
                                        Spacer()
                                        if picked.contains(section.key) {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(.tint)
                                        }
                                    }
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            }
                        } footer: {
                            Text("Pick one or more. Several libraries share one shelf.")
                        }
                    }
                    .onAppear {
                        // One library needs no choosing.
                        if sections.count == 1, picked.isEmpty { picked = [sections[0].key] }
                    }
                }
            } else {
                ProgressView("Asking \(server.name) for its music…")
                    .frame(maxWidth: .infinity, minHeight: 200)
            }
        }
    }

    private func toggle(_ key: String) {
        if picked.contains(key) { picked.remove(key) } else { picked.insert(key) }
    }
}

/// Loading the chosen libraries into the cache, with how far it has got.
struct LoadingView: View {
    let progress: LoadingProgress

    var body: some View {
        VStack(spacing: 16) {
            if let fraction = progress.fraction {
                ProgressView(value: fraction)
                    .frame(maxWidth: 280)
            } else {
                ProgressView()
            }
            Text(progress.message)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background.ignoresSafeArea())
    }
}

/// A problem in words, with the one thing that may fix it.
struct ProblemView: View {
    let model: ConnectModel
    let problem: ConnectProblem

    var body: some View {
        ContentUnavailableView {
            Label("Something’s Wrong", systemImage: "exclamationmark.triangle")
        } description: {
            Text(problem.message)
        } actions: {
            Button(problem.recovery.title) { Task { await model.recover() } }
                .buttonStyle(.borderedProminent)
                // Return tries the one recovery, as a default button (HIG → Buttons, #201).
                .keyboardShortcut(.defaultAction)
            if problem.recovery != .signIn {
                Button("Sign Out") { Task { await model.signOut() } }
            }
        }
        .background(Palette.background.ignoresSafeArea())
    }
}

extension ConnectProblem.Recovery {
    var title: String {
        switch self {
        case .retry: "Try Again"
        case .signIn: "Sign In Again"
        case .chooseServer: "Choose Another Server"
        }
    }
}
