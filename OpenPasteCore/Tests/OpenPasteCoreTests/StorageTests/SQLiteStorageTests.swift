import Foundation
import Testing

@testable import OpenPasteCore

struct SQLiteStorageTests {
    private func makeStorage() throws -> (SQLiteStorage, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let storage = try SQLiteStorage(path: directory.appendingPathComponent("history.sqlite").path)
        return (storage, directory)
    }

    private func makeItem(pinboardID: UUID? = nil) -> ClipboardItem {
        ClipboardItem(
            contentType: .text,
            contentData: Data((pinboardID?.uuidString ?? "persistent clipboard item").utf8),
            searchText: "persistent",
            sourceAppBundleID: "com.example.editor",
            sourceAppName: "Editor",
            createdAt: Date(timeIntervalSince1970: 123_456),
            deviceID: "test-device",
            pinnedPinboardID: pinboardID,
            metadata: ["kind": "snippet"]
        )
    }

    @Test func insertsFetchesAndCountsItems() throws {
        let (storage, _) = try makeStorage()
        let item = makeItem()

        try storage.insert(item)

        #expect(try storage.count() == 1)
        let fetched = try storage.fetchAll()
        #expect(fetched.count == 1)
        #expect(fetched.first?.id == item.id)
        #expect(fetched.first?.contentData == item.contentData)
        #expect(fetched.first?.metadata == item.metadata)
        #expect(fetched.first?.pinnedPinboardID == nil)
    }

    @Test func deletesUnpinnedItemsOnly() throws {
        let (storage, _) = try makeStorage()
        let unpinned = makeItem()
        let pinned = makeItem(pinboardID: UUID())
        try storage.insert(unpinned)
        try storage.insert(pinned)

        try storage.delete(id: unpinned.id)

        #expect(try storage.count() == 1)
    #expect(throws: SQLiteStorageError.pinnedItemProtected.self) {
            try storage.delete(id: pinned.id)
        }
    }

    @Test func rerunsMigrationsIdempotently() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let databaseURL = directory.appendingPathComponent("history.sqlite")
        _ = try SQLiteStorage(path: databaseURL.path)
        let reopened = try SQLiteStorage(path: databaseURL.path)
        let item = makeItem()

        try reopened.insert(item)

        #expect(try reopened.count() == 1)
        #expect(try reopened.fetchAll().first?.id == item.id)
    }
    @Test func duplicateContentKeepsOneEntryAndBumpsTimestamp() throws {
        let (storage, _) = try makeStorage()
        let original = makeItem()
        try storage.insert(original)

        let recapture = ClipboardItem(
            contentType: original.contentType,
            contentData: original.contentData,
            searchText: "updated",
            createdAt: Date(),
            deviceID: original.deviceID
        )
        try storage.insert(recapture)

        #expect(try storage.count() == 1)
        let fetched = try storage.fetchAll()
        #expect(fetched.first?.id == original.id)
        #expect(fetched.first.map { abs($0.createdAt.timeIntervalSince(recapture.createdAt)) < 0.001 } == true)
        #expect(fetched.first?.searchText == recapture.searchText)
    }
}
