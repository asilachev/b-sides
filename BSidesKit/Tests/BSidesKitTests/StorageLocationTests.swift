import Foundation
import Testing

@testable import BSidesKit

/// #74: an isolated debug run keeps everything apart from the owner's data.
@Suite("Storage location")
struct StorageLocationTests {
    @Test("An isolated run keeps its folders inside its own folder")
    func isolatedFolders() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "isolated-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let support = try StorageLocation.folder(
            .applicationSupportDirectory, isolatedName: "Application Support", root: root)
        let caches = try StorageLocation.folder(.cachesDirectory, isolatedName: "Caches", root: root)
        #expect(support.path().hasPrefix(root.path()))
        #expect(caches.path().hasPrefix(root.path()))
        #expect(FileManager.default.fileExists(atPath: support.path(percentEncoded: false)))
    }

    @Test("An isolated folder the run can write raises no problem")
    func writableIsolatedFolder() {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "isolated-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(StorageLocation.problem(isolatedRoot: root) == nil)
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "Caches").path(percentEncoded: false)))
    }

    /// #105: a sandboxed Mac run pointed outside its container saved nothing, silently.
    @Test("An isolated folder the run can't write is named, with where to put it instead")
    func unwritableIsolatedFolder() throws {
        let parent = FileManager.default.temporaryDirectory
            .appending(path: "isolated-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        // Read-only, like a folder outside the sandbox's container.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent.path(percentEncoded: false))
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path(percentEncoded: false))
            try? FileManager.default.removeItem(at: parent)
        }
        let problem = try #require(StorageLocation.problem(isolatedRoot: parent.appending(path: "run")))
        #expect(problem.contains("Application Support"))
        #expect(problem.contains("Containers/com.silachev.bsides"))
    }

    @Test("Without isolation the folders are the system's")
    func realFolders() throws {
        let support = try StorageLocation.folder(
            .applicationSupportDirectory, isolatedName: "Application Support", root: nil)
        let system = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        #expect(support == system)
    }

    @Test("An isolated run uses its own Keychain service, never the app's")
    func isolatedKeychain() {
        #expect(StorageLocation.keychainService(isolated: false) == KeychainCredentialsStore.appService)
        #expect(StorageLocation.keychainService(isolated: true) != KeychainCredentialsStore.appService)
    }
}
