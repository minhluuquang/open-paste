import Foundation
import OpenPasteCore

enum ClipboardCollectionSelection: Equatable {
    case history
    case pinboard(UUID)
}

@MainActor
final class ClipboardLibraryService {
    private let storage: StorageServicing
    private(set) var historyItems: [ClipboardItem] = []
    private(set) var pinboards: [Pinboard] = []
    private var pinboardItemsByID: [UUID: [ClipboardItem]] = [:]

    init(storage: StorageServicing) {
        self.storage = storage
        reload()
    }

    func reload() {
        do {
            let refreshedHistory = try storage.fetchHistoryItems()
            let refreshedPinboards = try storage.fetchPinboards()
            historyItems = refreshedHistory
            pinboards = refreshedPinboards
            pinboardItemsByID = pinboardItemsByID.filter { boardID, _ in
                refreshedPinboards.contains(where: { $0.id == boardID })
            }
        } catch {
            NSLog("OpenPaste clipboard library load failed: \(error.localizedDescription)")
            historyItems = []
            pinboards = []
            pinboardItemsByID = [:]
        }
    }

    func loadItems(for selection: ClipboardCollectionSelection) throws {
        guard case .pinboard(let pinboardID) = selection else { return }
        pinboardItemsByID[pinboardID] = try storage.fetchPinboardItems(pinboardID: pinboardID)
    }

    func items(for selection: ClipboardCollectionSelection) -> [ClipboardItem] {
        switch selection {
        case .history:
            historyItems
        case .pinboard(let pinboardID):
            pinboardItemsByID[pinboardID] ?? []
        }
    }

    func createPinboard(
        name: String,
        colorIndex: Int,
        containing itemIDs: [UUID]
    ) throws -> Pinboard {
        let sourceBoardIDs = cachedBoardIDs(containing: itemIDs)
        let pinboard = try storage.createPinboard(
            name: name,
            colorIndex: colorIndex,
            containing: itemIDs
        )
        try reloadCollections(boardIDs: sourceBoardIDs.union([pinboard.id]))
        return pinboards.first(where: { $0.id == pinboard.id }) ?? pinboard
    }

    func updatePinboard(id: UUID, name: String, colorIndex: Int) throws {
        try storage.updatePinboard(id: id, name: name, colorIndex: colorIndex)
        pinboards = try storage.fetchPinboards()
    }

    func movePinboard(id: UUID, to index: Int) throws {
        try storage.movePinboard(id: id, to: index)
        pinboards = try storage.fetchPinboards()
    }

    func deletePinboardAndItems(id: UUID) throws {
        try storage.deletePinboardAndItems(id: id)
        let refreshedHistory = try storage.fetchHistoryItems()
        let refreshedPinboards = try storage.fetchPinboards()
        historyItems = refreshedHistory
        pinboards = refreshedPinboards
        pinboardItemsByID[id] = nil
    }

    func moveItems(_ itemIDs: [UUID], toPinboard pinboardID: UUID, at index: Int?) throws {
        let sourceBoardIDs = cachedBoardIDs(containing: itemIDs)
        try storage.moveItems(itemIDs, toPinboard: pinboardID, at: index)
        try reloadCollections(boardIDs: sourceBoardIDs.union([pinboardID]))
    }

    func unpinItems(_ itemIDs: [UUID]) throws {
        let sourceBoardIDs = cachedBoardIDs(containing: itemIDs)
        try storage.unpinItems(itemIDs)
        try reloadCollections(boardIDs: sourceBoardIDs)
    }

    func deleteItems(_ itemIDs: [UUID]) throws {
        let sourceBoardIDs = cachedBoardIDs(containing: itemIDs)
        try storage.deleteItems(ids: itemIDs)
        try reloadCollections(boardIDs: sourceBoardIDs)
    }

    func update(_ item: ClipboardItem) throws {
        try storage.insert(item)
        try reloadCollections(boardIDs: Set([item.pinnedPinboardID].compactMap { $0 }))
    }

    /// Surfaces an existing displayed item as most recently used without changing its board.
    func touch(_ item: ClipboardItem) throws {
        var touchedItem = item
        touchedItem.createdAt = Date()
        try update(touchedItem)
    }

    private func reloadCollections(boardIDs: Set<UUID>) throws {
        let refreshedHistory = try storage.fetchHistoryItems()
        let refreshedPinboards = try storage.fetchPinboards()
        let currentBoardIDs = Set(refreshedPinboards.map(\.id))
        var refreshedBoardItems: [UUID: [ClipboardItem]] = [:]
        for boardID in boardIDs where currentBoardIDs.contains(boardID) {
            refreshedBoardItems[boardID] = try storage.fetchPinboardItems(pinboardID: boardID)
        }

        historyItems = refreshedHistory
        pinboards = refreshedPinboards
        for boardID in boardIDs {
            pinboardItemsByID[boardID] = refreshedBoardItems[boardID]
        }
    }

    private func cachedBoardIDs(containing itemIDs: [UUID]) -> Set<UUID> {
        let identifiers = Set(itemIDs)
        return Set(pinboardItemsByID.compactMap { boardID, items in
            items.contains(where: { identifiers.contains($0.id) }) ? boardID : nil
        })
    }
}
