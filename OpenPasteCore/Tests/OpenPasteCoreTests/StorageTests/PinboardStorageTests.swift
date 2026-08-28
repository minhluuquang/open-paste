import Foundation
import Testing

@testable import OpenPasteCore

struct PinboardStorageTests {

    @Test func trimsValidatesAndUniquelyKeysPinboardNames() throws {
        let storage = try makeStorage()

        let board = try storage.createPinboard(name: "  Useful Links\n", colorIndex: 7, containing: [])
        #expect(board.name == "Useful Links")
        #expect(try storage.fetchPinboards() == [board])
        #expect(throws: SQLiteStorageError.duplicatePinboardName) {
            try storage.createPinboard(name: "useful links", colorIndex: 0, containing: [])
        }

        try storage.updatePinboard(id: board.id, name: "  useful links ", colorIndex: 3)
        #expect(try storage.fetchPinboards().first?.name == "useful links")
        #expect(try storage.fetchPinboards().first?.colorIndex == 3)
        #expect(throws: SQLiteStorageError.invalidPinboardName) {
            try storage.createPinboard(name: " \n ", colorIndex: 0, containing: [])
        }
        #expect(throws: SQLiteStorageError.invalidPinboardColorIndex) {
            try storage.createPinboard(name: "Invalid Color", colorIndex: 12, containing: [])
        }
    }

    @Test func movesBoardsAndItemsAsOrderedAtomicGroups() throws {
        let storage = try makeStorage()
        let first = makeItem("first", timestamp: 1)
        let second = makeItem("second", timestamp: 2)
        let third = makeItem("third", timestamp: 3)
        let fourth = makeItem("fourth", timestamp: 4)
        for item in [first, second, third, fourth] {
            try storage.insert(item)
        }
        let source = try storage.createPinboard(
            name: "Source",
            colorIndex: 0,
            containing: [first.id, second.id, third.id]
        )
        let destination = try storage.createPinboard(
            name: "Destination",
            colorIndex: 1,
            containing: [fourth.id]
        )
        let thirdBoard = try storage.createPinboard(name: "Third", colorIndex: 2, containing: [])

        try storage.moveItems([second.id, first.id], toPinboard: destination.id, at: nil)
        #expect(try storage.fetchPinboardItems(pinboardID: source.id).map(\.id) == [third.id])
        #expect(try storage.fetchPinboardItems(pinboardID: destination.id).map(\.id) == [fourth.id, second.id, first.id])

        try storage.moveItems([first.id, fourth.id], toPinboard: destination.id, at: 1)
        #expect(try storage.fetchPinboardItems(pinboardID: destination.id).map(\.id) == [second.id, first.id, fourth.id])

        #expect(throws: SQLiteStorageError.invalidPinboardPosition) {
            try storage.moveItems([second.id], toPinboard: destination.id, at: 4)
        }
        #expect(try storage.fetchPinboardItems(pinboardID: destination.id).map(\.id) == [second.id, first.id, fourth.id])

        try storage.movePinboard(id: thirdBoard.id, to: 0)
        let movedBoards = try storage.fetchPinboards()
        #expect(movedBoards.map(\.id) == [thirdBoard.id, source.id, destination.id])
        #expect(movedBoards.map(\.sortOrder) == [0, 1, 2])
        #expect(throws: SQLiteStorageError.invalidPinboardPosition) {
            try storage.movePinboard(id: source.id, to: 3)
        }
        #expect(try storage.fetchPinboards().map(\.id) == [thirdBoard.id, source.id, destination.id])
    }

    @Test func validatesEveryMovedItemBeforeChangingMembership() throws {
        let storage = try makeStorage()
        let item = makeItem("atomic", timestamp: 1)
        try storage.insert(item)
        let source = try storage.createPinboard(name: "Source", colorIndex: 0, containing: [item.id])
        let destination = try storage.createPinboard(name: "Destination", colorIndex: 1, containing: [])

        #expect(throws: SQLiteStorageError.clipboardItemNotFound) {
            try storage.moveItems([item.id, UUID()], toPinboard: destination.id, at: nil)
        }

        #expect(try storage.fetchPinboardItems(pinboardID: source.id).map(\.id) == [item.id])
        #expect(try storage.fetchPinboardItems(pinboardID: destination.id).isEmpty)
    }

    @Test func expiresPinnedHistoryWithoutRemovingPinboardMembership() throws {
        let storage = try makeStorage()
        let item = makeItem("expires", timestamp: 1)
        try storage.insert(item)
        let board = try storage.createPinboard(name: "Saved", colorIndex: 0, containing: [item.id])

        let candidates = RetentionEngine().itemIDsToExpire(
            policy: RetentionPolicy(maxAgeInDays: 0),
            on: try storage.fetchHistoryItems()
        )
        #expect(candidates == [item.id])
        try storage.expireHistoryItems(ids: candidates)

        #expect(try storage.fetchHistoryItems().isEmpty)
        #expect(try storage.fetchPinboardItems(pinboardID: board.id).map(\.id) == [item.id])
        #expect(try storage.count() == 1)
    }

    @Test func unpinsVisibleItemsButDeletesExpiredBoardOnlyItems() throws {
        let storage = try makeStorage()
        let visible = makeItem("visible", timestamp: 1)
        let expired = makeItem("expired", timestamp: 2)
        try storage.insert(visible)
        try storage.insert(expired)
        let board = try storage.createPinboard(
            name: "Saved",
            colorIndex: 0,
            containing: [visible.id, expired.id]
        )

        try storage.unpinItems([visible.id])
        #expect(try storage.fetchHistoryItems().map(\.id).contains(visible.id))
        #expect(try storage.fetchHistoryItems().first(where: { $0.id == visible.id })?.pinnedPinboardID == nil)

        try storage.expireHistoryItems(ids: [expired.id])
        try storage.unpinItems([expired.id])
        #expect(try storage.count() == 1)
        #expect(try storage.fetchPinboardItems(pinboardID: board.id).isEmpty)
    }

    @Test func recaptureRestoresHistoryAndPreservesStoredIdentityAndBoard() throws {
        let storage = try makeStorage()
        let original = makeItem("recapture", timestamp: 1)
        try storage.insert(original)
        let board = try storage.createPinboard(name: "Saved", colorIndex: 0, containing: [original.id])
        try storage.expireHistoryItems(ids: [original.id])

        let recapture = ClipboardItem(
            contentType: .text,
            contentData: original.contentData,
            searchText: "refreshed",
            createdAt: Date(timeIntervalSince1970: 99),
            deviceID: "other-device"
        )
        try storage.insert(recapture)

        let historyItems = try storage.fetchHistoryItems()
        #expect(historyItems.map(\.id) == [original.id])
        #expect(historyItems.first?.searchText == "refreshed")
        #expect(historyItems.first?.pinnedPinboardID == board.id)
        #expect(try storage.fetchPinboardItems(pinboardID: board.id).map(\.id) == [original.id])
        #expect(try storage.count() == 1)
    }

    @Test func sameIdentifierUpdatePreservesHiddenHistoryAndBoardPosition() throws {
        let storage = try makeStorage()
        let first = makeItem("first", timestamp: 1)
        let second = makeItem("second", timestamp: 2)
        try storage.insert(first)
        try storage.insert(second)
        let board = try storage.createPinboard(
            name: "Saved",
            colorIndex: 0,
            containing: [first.id, second.id]
        )
        try storage.expireHistoryItems(ids: [first.id])
        let editedFirst = ClipboardItem(
            id: first.id,
            contentType: .text,
            contentData: Data("edited first".utf8),
            searchText: "edited",
            createdAt: Date(timeIntervalSince1970: 100),
            deviceID: "device"
        )

        try storage.insert(editedFirst)

        let visibleItemsAfterEdit = try storage.fetchHistoryItems()
        #expect(!visibleItemsAfterEdit.contains(where: { $0.id == first.id }))
        #expect(try storage.fetchPinboardItems(pinboardID: board.id).map(\.id) == [first.id, second.id])
    }

    @Test func permanentDeletionRemovesItemsEverywhereAndBoardDeletionRemovesContents() throws {
        let storage = try makeStorage()
        let pinned = makeItem("pinned", timestamp: 1)
        let remaining = makeItem("remaining", timestamp: 2)
        try storage.insert(pinned)
        try storage.insert(remaining)
        let board = try storage.createPinboard(name: "Saved", colorIndex: 0, containing: [pinned.id])

        try storage.deleteItems(ids: [pinned.id])
        let visibleItemsAfterDeletion = try storage.fetchHistoryItems()
        #expect(!visibleItemsAfterDeletion.contains(where: { $0.id == pinned.id }))
        #expect(try storage.fetchPinboardItems(pinboardID: board.id).isEmpty)

        try storage.moveItems([remaining.id], toPinboard: board.id, at: nil)
        try storage.deletePinboardAndItems(id: board.id)
        #expect(try storage.fetchPinboards().isEmpty)
        #expect(try storage.fetchHistoryItems().isEmpty)
        #expect(try storage.count() == 0)
    }

    @Test func rejectsNewPinnedItemsForMissingPinboards() throws {
        let storage = try makeStorage()
        let item = ClipboardItem(
            contentType: .text,
            contentData: Data("missing board".utf8),
            createdAt: Date(),
            deviceID: "device",
            pinnedPinboardID: UUID()
        )

        #expect(throws: SQLiteStorageError.pinboardNotFound) {
            try storage.insert(item)
        }
        #expect(try storage.count() == 0)
    }

    private func makeStorage() throws -> SQLiteStorage {
        try SQLiteStorage(path: temporaryDatabaseURL().path)
    }

    private func makeItem(_ text: String, timestamp: TimeInterval) -> ClipboardItem {
        ClipboardItem(
            contentType: .text,
            contentData: Data(text.utf8),
            searchText: text,
            createdAt: Date(timeIntervalSince1970: timestamp),
            deviceID: "test-device"
        )
    }

    private func temporaryDatabaseURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("history.sqlite")
    }

}

