import Foundation
import Testing
import OpenPasteCore
@testable import OpenPaste

@MainActor
struct HistoryServiceTests {
    private func makeStorage() throws -> SQLiteStorage {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("openpaste-history-tests-\(UUID().uuidString)", isDirectory: true)
        return try SQLiteStorage(path: directory.appendingPathComponent("history.sqlite").path)
    }

    @Test func reloadSortsItemsNewestFirst() throws {
        let storage = try makeStorage()
        let older = ClipboardItem(
            contentType: .text,
            contentData: Data("older".utf8),
            createdAt: Date(timeIntervalSinceNow: -10),
            deviceID: "test"
        )
        let newer = ClipboardItem(
            contentType: .text,
            contentData: Data("newer".utf8),
            deviceID: "test"
        )

        try storage.insert(older)
        try storage.insert(newer)

        let service = HistoryService(storage: storage)
        #expect(service.items.map(\.id) == [newer.id, older.id])
    }

    @Test func deleteRemovesUnpinnedButNotPinned() throws {
        let storage = try makeStorage()
        let pinned = ClipboardItem(
            contentType: .text,
            contentData: Data("pinned".utf8),
            deviceID: "test",
            pinnedPinboardID: UUID()
        )
        let unpinned = ClipboardItem(
            contentType: .text,
            contentData: Data("history".utf8),
            deviceID: "test"
        )
        try storage.insert(pinned)
        try storage.insert(unpinned)

        let service = HistoryService(storage: storage)
        service.delete(pinned)
        service.delete(unpinned)

        #expect(service.items.map(\.id) == [pinned.id])
    }

    @Test func touchBumpsItemToFrontWithFreshTimestamp() throws {
        let storage = try makeStorage()
        let older = ClipboardItem(
            contentType: .text,
            contentData: Data("older".utf8),
            createdAt: Date(timeIntervalSinceNow: -60),
            deviceID: "test"
        )
        let newer = ClipboardItem(
            contentType: .text,
            contentData: Data("newer".utf8),
            deviceID: "test"
        )
        try storage.insert(older)
        try storage.insert(newer)

        let service = HistoryService(storage: storage)
        service.touch(older.id)

        #expect(service.items.map(\.id) == [older.id, newer.id])
        #expect(service.items.first?.createdAt.timeIntervalSinceNow ?? -1 > -1)
    }
}
