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
