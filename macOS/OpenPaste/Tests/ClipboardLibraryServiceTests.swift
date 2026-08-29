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

    @Test func loadsHistoryAndSelectedPinboardItems() async throws {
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
        let snapshot = try await service.refreshSnapshot(for: .pinboard(pinboard.id))

        #expect(snapshot.historyItems.map(\.id) == [newer.id, older.id])
        #expect(snapshot.pinboards == [pinboard])
        #expect(snapshot.displayedItems.map(\.id) == [older.id])
    }

    @Test func createMoveAndUnpinRefreshAffectedCollections() async throws {
        let storage = try makeStorage()
        let first = makeItem("first", timestamp: 1)
        let second = makeItem("second", timestamp: 2)
        try storage.insert(first)
        try storage.insert(second)
        let service = ClipboardLibraryService(storage: storage)
        _ = try await service.refreshSnapshot(for: .history)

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
        _ = try await service.refreshSnapshot(for: .pinboard(source.id))
        _ = try await service.refreshSnapshot(for: .pinboard(destination.id))

        try service.moveItems([first.id, second.id], toPinboard: destination.id, at: nil)
        let sourceAfterMove = try await service.refreshSnapshot(for: .pinboard(source.id))
        let destinationAfterMove = try await service.refreshSnapshot(for: .pinboard(destination.id))
        #expect(sourceAfterMove.displayedItems.isEmpty)
        #expect(destinationAfterMove.displayedItems.map(\.id) == [first.id, second.id])
        #expect(destinationAfterMove.historyItems.allSatisfy { $0.pinnedPinboardID == destination.id })

        try service.unpinItems([first.id])
        let destinationAfterUnpin = try await service.refreshSnapshot(for: .pinboard(destination.id))
        #expect(destinationAfterUnpin.displayedItems.map(\.id) == [second.id])
        #expect(destinationAfterUnpin.historyItems.first(where: { $0.id == first.id })?.pinnedPinboardID == nil)
    }

    @Test func failedMutationKeepsPreviouslyLoadedCaches() async throws {
        let storage = try makeStorage()
        let item = makeItem("cached", timestamp: 1)
        try storage.insert(item)
        let service = ClipboardLibraryService(storage: storage)
        _ = try await service.refreshSnapshot(for: .history)
        _ = try service.createPinboard(name: "Saved", colorIndex: 0, containing: [item.id])
        let snapshotBeforeFailure = try await service.refreshSnapshot(for: .history)

        #expect(throws: SQLiteStorageError.duplicatePinboardName) {
            try service.createPinboard(name: "saved", colorIndex: 1, containing: [])
        }

        let snapshotAfterFailure = try #require(service.cachedSnapshot(for: .history))
        #expect(snapshotAfterFailure.historyItems.map(\.id) == snapshotBeforeFailure.historyItems.map(\.id))
        #expect(snapshotAfterFailure.pinboards == snapshotBeforeFailure.pinboards)
    }

    @Test func touchUsesDisplayedBoardItemAndKeepsMembership() async throws {
        let storage = try makeStorage()
        let item = makeItem("touch", timestamp: 1)
        try storage.insert(item)
        let pinboard = try storage.createPinboard(name: "Saved", colorIndex: 0, containing: [item.id])
        let service = ClipboardLibraryService(storage: storage)
        let initialSnapshot = try await service.refreshSnapshot(for: .pinboard(pinboard.id))
        let displayedItem = try #require(initialSnapshot.displayedItems.first)

        try service.touch(displayedItem)
        let refreshedSnapshot = try await service.refreshSnapshot(for: .pinboard(pinboard.id))

        #expect(refreshedSnapshot.historyItems.first?.id == item.id)
        #expect(refreshedSnapshot.historyItems.first?.pinnedPinboardID == pinboard.id)
        #expect(refreshedSnapshot.displayedItems.map(\.id) == [item.id])
    }

    @Test func deletingPopulatedPinboardRemovesItsHistoryItemsAndCache() async throws {
        let storage = try makeStorage()
        let pinned = makeItem("pinned", timestamp: 1)
        let unpinned = makeItem("unpinned", timestamp: 2)
        try storage.insert(pinned)
        try storage.insert(unpinned)
        let pinboard = try storage.createPinboard(name: "Saved", colorIndex: 0, containing: [pinned.id])
        let service = ClipboardLibraryService(storage: storage)
        _ = try await service.refreshSnapshot(for: .pinboard(pinboard.id))

        try service.deletePinboardAndItems(id: pinboard.id)
        let snapshot = try await service.refreshSnapshot(for: .history)

        #expect(snapshot.pinboards.isEmpty)
        #expect(snapshot.historyItems.map(\.id) == [unpinned.id])
        #expect(service.items(for: .pinboard(pinboard.id)).isEmpty)
    }

    @Test func cleanPinboardCacheAndExactInvalidationAvoidUnrelatedReads() async throws {
        let storage = try makeStorage()
        let item = makeItem("cached board", timestamp: 1)
        try storage.insert(item)
        let pinboard = try storage.createPinboard(name: "Saved", colorIndex: 0, containing: [item.id])
        let countingStorage = CountingStorage(base: storage)
        let service = ClipboardLibraryService(storage: countingStorage)

        _ = try await service.refreshSnapshot(for: .pinboard(pinboard.id))
        _ = try await service.refreshSnapshot(for: .pinboard(pinboard.id))
        #expect(countingStorage.counts == StorageReadCounts(
            history: 1,
            pinboards: 1,
            pinboardItems: 1
        ))

        service.invalidate(.history)
        _ = try await service.refreshSnapshot(for: .pinboard(pinboard.id))
        #expect(countingStorage.counts.history == 2)
        #expect(countingStorage.counts.pinboards == 1)
        #expect(countingStorage.counts.pinboardItems == 1)

        service.invalidate(.catalog)
        _ = try await service.refreshSnapshot(for: .pinboard(pinboard.id))
        #expect(countingStorage.counts.pinboards == 2)
        #expect(countingStorage.counts.pinboardItems == 1)

        service.invalidate(.pinboards([pinboard.id]))
        _ = try await service.refreshSnapshot(for: .pinboard(pinboard.id))
        #expect(countingStorage.counts.pinboardItems == 2)
    }

    @Test func changedItemIDsIncludeSameIdentifierContentEdits() async throws {
        let storage = try makeStorage()
        let item = makeItem("before", timestamp: 1)
        try storage.insert(item)
        let service = ClipboardLibraryService(storage: storage)
        _ = try await service.refreshSnapshot(for: .history)
        let updatedItem = ClipboardItem(
            id: item.id,
            contentType: item.contentType,
            contentData: Data("after".utf8),
            searchText: "after",
            sourceAppBundleID: item.sourceAppBundleID,
            sourceAppName: item.sourceAppName,
            createdAt: item.createdAt,
            deviceID: item.deviceID,
            pinnedPinboardID: item.pinnedPinboardID,
            metadata: item.metadata
        )
        try storage.insert(updatedItem)

        service.invalidate(.history)
        let refreshed = try await service.refreshSnapshot(for: .history)

        #expect(refreshed.changedItemIDs == Set([item.id]))
        #expect(String(data: refreshed.displayedItems[0].contentData, encoding: .utf8) == "after")
    }

    @Test func asynchronousSearchIsGlobalAndFilterOptionsIncludeCurrentDevice() async throws {
        let storage = try makeStorage()
        let visible = makeItem("alpha visible", timestamp: 1)
        let hiddenPinned = makeItem("alpha pinned", timestamp: 2)
        try storage.insert(visible)
        try storage.insert(hiddenPinned)
        let board = try storage.createPinboard(
            name: "Saved",
            colorIndex: 0,
            containing: [hiddenPinned.id]
        )
        try storage.expireHistoryItems(ids: [hiddenPinned.id])
        let service = ClipboardLibraryService(storage: storage)

        let results = try await service.search(ClipboardSearchRequest(query: "alp"))
        let options = try await service.fetchSearchFilterOptions()

        #expect(results.map(\.item.id) == [hiddenPinned.id, visible.id])
        #expect(results.first?.locations == [.pinboard(board.id)])
        #expect(options.deviceIDs == ["test"])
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
