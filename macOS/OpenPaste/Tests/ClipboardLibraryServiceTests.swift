import Foundation
import OpenPasteCore
import Testing

@testable import OpenPaste

@MainActor
struct ClipboardLibraryServiceTests {
    private func makeStorage() throws -> SQLiteStorage {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("openpaste-library-tests-\(UUID().uuidString)", isDirectory: true)
        return try SQLiteStorage(path: directory.appendingPathComponent("history.sqlite").path)
    }

    @Test func loadsHistoryAndSelectedPinboardItems() throws {
        let storage = try makeStorage()
        let older = makeItem("older", timestamp: 1)
        let newer = makeItem("newer", timestamp: 2)
        try storage.insert(older)
        try storage.insert(newer)
        let pinboard = try storage.createPinboard(
            name: "Saved",
            colorIndex: 7,
            containing: [older.id]
        )

        let service = ClipboardLibraryService(storage: storage)
        try service.loadItems(for: .pinboard(pinboard.id))

        #expect(service.historyItems.map(\.id) == [newer.id, older.id])
        #expect(service.pinboards == [pinboard])
        #expect(service.items(for: .pinboard(pinboard.id)).map(\.id) == [older.id])
    }

    @Test func createMoveAndUnpinRefreshAffectedCollections() throws {
        let storage = try makeStorage()
        let first = makeItem("first", timestamp: 1)
        let second = makeItem("second", timestamp: 2)
        try storage.insert(first)
        try storage.insert(second)
        let service = ClipboardLibraryService(storage: storage)

        let source = try service.createPinboard(
            name: "Source",
            colorIndex: 0,
            containing: [first.id]
        )
        let destination = try service.createPinboard(
            name: "Destination",
            colorIndex: 1,
            containing: []
        )
        try service.loadItems(for: .pinboard(source.id))
        try service.loadItems(for: .pinboard(destination.id))

        try service.moveItems([first.id, second.id], toPinboard: destination.id, at: nil)
        #expect(service.items(for: .pinboard(source.id)).isEmpty)
        #expect(service.items(for: .pinboard(destination.id)).map(\.id) == [first.id, second.id])
        #expect(service.historyItems.allSatisfy { $0.pinnedPinboardID == destination.id })

        try service.unpinItems([first.id])
        #expect(service.items(for: .pinboard(destination.id)).map(\.id) == [second.id])
        #expect(service.historyItems.first(where: { $0.id == first.id })?.pinnedPinboardID == nil)
    }

    @Test func failedMutationKeepsPreviouslyLoadedCaches() throws {
        let storage = try makeStorage()
        let item = makeItem("cached", timestamp: 1)
        try storage.insert(item)
        let service = ClipboardLibraryService(storage: storage)
        _ = try service.createPinboard(name: "Saved", colorIndex: 0, containing: [item.id])
        let historyBeforeFailure = service.historyItems.map(\.id)
        let pinboardsBeforeFailure = service.pinboards

        #expect(throws: SQLiteStorageError.duplicatePinboardName) {
            try service.createPinboard(name: "saved", colorIndex: 1, containing: [])
        }

        #expect(service.historyItems.map(\.id) == historyBeforeFailure)
        #expect(service.pinboards == pinboardsBeforeFailure)
    }

    @Test func touchUsesDisplayedBoardItemAndKeepsMembership() throws {
        let storage = try makeStorage()
        let item = makeItem("touch", timestamp: 1)
        try storage.insert(item)
        let pinboard = try storage.createPinboard(name: "Saved", colorIndex: 0, containing: [item.id])
        let service = ClipboardLibraryService(storage: storage)
        try service.loadItems(for: .pinboard(pinboard.id))
        let displayedItem = try #require(service.items(for: .pinboard(pinboard.id)).first)

        try service.touch(displayedItem)

        #expect(service.historyItems.first?.id == item.id)
        #expect(service.historyItems.first?.pinnedPinboardID == pinboard.id)
        #expect(service.items(for: .pinboard(pinboard.id)).map(\.id) == [item.id])
    }

    @Test func deletingPopulatedPinboardRemovesItsHistoryItemsAndCache() throws {
        let storage = try makeStorage()
        let pinned = makeItem("pinned", timestamp: 1)
        let unpinned = makeItem("unpinned", timestamp: 2)
        try storage.insert(pinned)
        try storage.insert(unpinned)
        let pinboard = try storage.createPinboard(name: "Saved", colorIndex: 0, containing: [pinned.id])
        let service = ClipboardLibraryService(storage: storage)
        try service.loadItems(for: .pinboard(pinboard.id))

        try service.deletePinboardAndItems(id: pinboard.id)

        #expect(service.pinboards.isEmpty)
        #expect(service.historyItems.map(\.id) == [unpinned.id])
        #expect(service.items(for: .pinboard(pinboard.id)).isEmpty)
    }

    private func makeItem(_ text: String, timestamp: TimeInterval) -> ClipboardItem {
        ClipboardItem(
            contentType: .text,
            contentData: Data(text.utf8),
            searchText: text,
            createdAt: Date(timeIntervalSince1970: timestamp),
            deviceID: "test"
        )
    }
}
