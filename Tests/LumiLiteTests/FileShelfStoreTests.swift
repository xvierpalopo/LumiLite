import Foundation
import Testing
@testable import LumiLiteCore

@Suite("FileShelfStore")
@MainActor
struct FileShelfStoreTests {
    @Test("Persists path references with metadata, deduplicates, and has no item cap")
    func persistsMetadataDeduplicatesAndHasNoItemCap() throws {
        let suiteName = "com.lumilite.tests.shelf.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-shelf-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var urls: [URL] = []
        for idx in 1...15 {
            let fileURL = tempDir.appendingPathComponent("note-\(idx).txt")
            try Data("hello \(idx)".utf8).write(to: fileURL)
            urls.append(fileURL)
        }

        let store = FileShelfStore(userDefaults: defaults, key: "test.shelf")
        store.add(urls: urls)
        // Re-adding duplicates must not create duplicate entries
        store.add(urls: [urls[0], urls[1]])

        #expect(store.items.count == 15)
        #expect(store.items[0].path == urls[0].standardizedFileURL.path)
        #expect(store.items[0].size > 0)
        #expect(!store.items[0].isDirectory)

        // Reloading from UserDefaults restores all 15 references persistently
        let reloaded = FileShelfStore(userDefaults: defaults, key: "test.shelf")
        #expect(reloaded.items.count == 15)
        #expect(reloaded.items.map(\.path) == store.items.map(\.path))

        // Remove single item & clear all
        reloaded.remove(id: reloaded.items[0].id)
        #expect(reloaded.items.count == 14)

        reloaded.clear()
        #expect(reloaded.items.isEmpty)

        let reloadedEmpty = FileShelfStore(userDefaults: defaults, key: "test.shelf")
        #expect(reloadedEmpty.items.isEmpty)
    }
}
