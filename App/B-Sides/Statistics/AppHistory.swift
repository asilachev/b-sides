import BSidesDemo
import BSidesKit
import Foundation
import SwiftUI
import os

extension EnvironmentValues {
    /// The listening history, for the Statistics screen (#130).
    @Entry var history: AppHistory?
}

/// The app's listening history (#130): a `PlayRecorder` on the player, the `PlayHistory` it fills
/// in Application Support, and, when the build has iCloud, a `PlayHistorySync` with the user's
/// private iCloud database.
///
/// - An isolated debug run (#74) keeps its history in its own folder and never syncs, so it can't
///   write into the owner's iCloud.
/// - `-BSidesDemoHistory YES` in a debug build replaces the history with the demo's made-up one,
///   in memory only, for screenshots of the Statistics screen.
@MainActor
final class AppHistory {
    let history: PlayHistory
    let recorder: PlayRecorder
    private let sync: PlayHistorySync?
    /// Whether the history is the demo's made-up one.
    let isMadeUp: Bool

    init(playback: AppPlayback, model: ConnectModel) {
        let madeUp = Self.wantsDemoHistory
        isMadeUp = madeUp
        history = PlayHistory(store: madeUp ? nil : try? FilePlayHistoryStore.standard())
        recorder = PlayRecorder(
            player: playback.player,
            library: { [weak playback] in playback?.session.libraryKey },
            genre: { [weak model] key in
                guard let key, let model, case .ready(let loaded) = model.phase else { return nil }
                return loaded.albums.first { $0.id == key }?.genres.first
            })
        if !madeUp, !StorageLocation.isIsolated, let cloud = CloudKitPlayHistory.fromBundle() {
            sync = PlayHistorySync(history: history, cloud: cloud)
        } else {
            sync = nil
        }
        let history = history
        let sync = sync
        recorder.listen { event in
            #if DEBUG
            // What the recorder saw, by rating key only, for checking a run without a screenshot.
            switch event {
            case .started(let now):
                Self.logger.notice("History: started \(now.trackKey, privacy: .public) in \(now.library, privacy: .public)")
            case .recorded(let play):
                Self.logger.notice("History: recorded \(play.trackKey, privacy: .public), \(play.listened) s, finished \(play.finished)")
            }
            #endif
            guard case .recorded(let play) = event else { return }
            history.record(play)
            sync?.sync()
        }
        sync?.sync()
        if madeUp {
            Task { [history] in
                history.replaceForDemo(await DemoPlayHistory.make(now: .now))
            }
        }
    }

    /// The app came back: fetch what other devices recorded and send what waited.
    func flush() {
        sync?.sync()
    }

    /// The app quits: keep the play in progress.
    func finish() {
        recorder.finishCurrent()
    }

    private static let logger = Logger(subsystem: "com.silachev.bsides", category: "history")

    private static var wantsDemoHistory: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "BSidesDemoHistory")
        #else
        false
        #endif
    }
}
