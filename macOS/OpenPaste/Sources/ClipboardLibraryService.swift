import Foundation
import OpenPasteCore

enum ClipboardCollectionSelection: Hashable, Sendable {
    case history
    case pinboard(UUID)
}

/// An atomic cache view of history, the pinboard catalog, and one displayed collection.
struct ClipboardLibrarySnapshot: Sendable {
    let revision: UInt64
    let historyItems: [ClipboardItem]
    let pinboards: [Pinboard]
    let selection: ClipboardCollectionSelection
    let displayedItems: [ClipboardItem]
    let changedItemIDs: Set<UUID>
}

/// Marks the minimum clipboard library cache scope requiring another storage read.
enum ClipboardLibraryInvalidation: Sendable {
    case history
    case catalog
    case pinboards(Set<UUID>)
    case all
}

private struct ClipboardLibraryRefreshPlan: Sendable {
    let revision: UInt64
    let selection: ClipboardCollectionSelection
    let previousDisplayedItems: [ClipboardItem]
    let fetchHistory: Bool
    let fetchCatalog: Bool
    let fetchPinboardID: UUID?
}

private struct ClipboardLibraryRefreshPayload: Sendable {
    let historyItems: [ClipboardItem]?
    let pinboards: [Pinboard]?
    let pinboardID: UUID?
    let pinboardItems: [ClipboardItem]?
    let changedItemIDs: Set<UUID>
}

enum ClipboardLibraryRefreshError: Error {
    case stale
}

@MainActor
final class ClipboardLibraryService {
    private let storage: StorageServicing
    private(set) var historyItems: [ClipboardItem] = []
    private(set) var pinboards: [Pinboard] = []
    private(set) var revision: UInt64 = 0

    private var pinboardItemsByID: [UUID: [ClipboardItem]] = [:]
    private var hasHistoryCache = false
    private var hasCatalogCache = false
    private var loadedPinboardIDs: Set<UUID> = []
    private var isHistoryDirty = true
    private var isCatalogDirty = true
    private var dirtyPinboardIDs: Set<UUID> = []

    init(storage: StorageServicing) {
        self.storage = storage
    }

    /// Returns cached collection data immediately, including dirty data awaiting refresh.
    func cachedSnapshot(
        for selection: ClipboardCollectionSelection
    ) -> ClipboardLibrarySnapshot? {
        makeSnapshot(for: selection, changedItemIDs: [])
    }

    /// Loads only dirty or uncached collections off-main, then atomically advances the cache.
    func refreshSnapshot(
        for selection: ClipboardCollectionSelection
    ) async throws -> ClipboardLibrarySnapshot {
        if !requiresRefresh(for: selection),
           let snapshot = makeSnapshot(for: selection, changedItemIDs: []) {
            return snapshot
        }

        let fetchPinboardID: UUID?
        if case .pinboard(let pinboardID) = selection,
           !loadedPinboardIDs.contains(pinboardID) || dirtyPinboardIDs.contains(pinboardID) {
            fetchPinboardID = pinboardID
        } else {
            fetchPinboardID = nil
        }
        let plan = ClipboardLibraryRefreshPlan(
            revision: revision,
            selection: selection,
            previousDisplayedItems: items(for: selection),
            fetchHistory: !hasHistoryCache || isHistoryDirty,
            fetchCatalog: !hasCatalogCache || isCatalogDirty,
            fetchPinboardID: fetchPinboardID
        )
        let storage = storage
        let refreshInterval = PanelPerformance.begin(
            .libraryRefresh,
            cold: !hasHistoryCache,
            itemCount: plan.previousDisplayedItems.count,
            cacheHit: false
        )

        do {
            let payload = try await Task.detached(priority: .userInitiated) {
                let historyItems = plan.fetchHistory ? try storage.fetchHistoryItems() : nil
                let pinboards = plan.fetchCatalog ? try storage.fetchPinboards() : nil
                let pinboardItems: [ClipboardItem]?
                if let pinboardID = plan.fetchPinboardID {
                    pinboardItems = try storage.fetchPinboardItems(pinboardID: pinboardID)
                } else {
                    pinboardItems = nil
                }
                let refreshedDisplayedItems: [ClipboardItem]
                switch plan.selection {
                case .history:
                    refreshedDisplayedItems = historyItems ?? plan.previousDisplayedItems
                case .pinboard:
                    refreshedDisplayedItems = pinboardItems ?? plan.previousDisplayedItems
                }
                return ClipboardLibraryRefreshPayload(
                    historyItems: historyItems,
                    pinboards: pinboards,
                    pinboardID: plan.fetchPinboardID,
                    pinboardItems: pinboardItems,
                    changedItemIDs: changedClipboardItemIDs(
                        from: plan.previousDisplayedItems,
                        to: refreshedDisplayedItems
                    )
                )
            }.value
            try Task.checkCancellation()

            guard revision == plan.revision else {
                throw ClipboardLibraryRefreshError.stale
            }
            apply(payload)
            revision += 1
            guard let snapshot = makeSnapshot(
                for: selection,
                changedItemIDs: payload.changedItemIDs
            ) else {
                throw ClipboardLibraryRefreshError.stale
            }
            PanelPerformance.end(
                refreshInterval,
                itemCount: snapshot.displayedItems.count,
                cacheHit: false,
                representedCardCount: 0
            )
            return snapshot
        } catch {
            PanelPerformance.end(
                refreshInterval,
                itemCount: plan.previousDisplayedItems.count,
                cacheHit: false,
                representedCardCount: 0
            )
            throw error
        }
    }

    /// Marks cached data dirty without discarding cards that can render during refresh.
    func invalidate(_ invalidation: ClipboardLibraryInvalidation) {
        switch invalidation {
        case .history:
            isHistoryDirty = true
        case .catalog:
            isCatalogDirty = true
        case .pinboards(let pinboardIDs):
            dirtyPinboardIDs.formUnion(pinboardIDs)
        case .all:
            isHistoryDirty = true
            isCatalogDirty = true
            dirtyPinboardIDs.formUnion(loadedPinboardIDs)
        }
        revision += 1
    }

    func items(for selection: ClipboardCollectionSelection) -> [ClipboardItem] {
        switch selection {
        case .history:
            historyItems
        case .pinboard(let pinboardID):
            pinboardItemsByID[pinboardID] ?? []
        }
    }

    func search(_ request: ClipboardSearchRequest) async throws -> [ClipboardSearchResult] {
        try await storage.search(request)
    }

    func fetchSearchFilterOptions() async throws -> ClipboardSearchFilterOptions {
        let storage = storage
        return try await Task.detached(priority: .userInitiated) {
            try storage.fetchSearchFilterOptions()
        }.value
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
        invalidateAfterMutation(
            history: true,
            catalog: true,
            pinboardIDs: sourceBoardIDs.union([pinboard.id])
        )
        return pinboard
    }

    func updatePinboard(id: UUID, name: String, colorIndex: Int) throws {
        try storage.updatePinboard(id: id, name: name, colorIndex: colorIndex)
        invalidate(.catalog)
    }

    func movePinboard(id: UUID, to index: Int) throws {
        try storage.movePinboard(id: id, to: index)
        invalidate(.catalog)
    }

    func deletePinboardAndItems(id: UUID) throws {
        try storage.deletePinboardAndItems(id: id)
        pinboardItemsByID[id] = nil
        loadedPinboardIDs.remove(id)
        dirtyPinboardIDs.remove(id)
        invalidateAfterMutation(history: true, catalog: true, pinboardIDs: [])
    }

    func moveItems(_ itemIDs: [UUID], toPinboard pinboardID: UUID, at index: Int?) throws {
        let sourceBoardIDs = cachedBoardIDs(containing: itemIDs)
        try storage.moveItems(itemIDs, toPinboard: pinboardID, at: index)
        invalidateAfterMutation(
            history: true,
            catalog: false,
            pinboardIDs: sourceBoardIDs.union([pinboardID])
        )
    }

    func unpinItems(_ itemIDs: [UUID]) throws {
        let sourceBoardIDs = cachedBoardIDs(containing: itemIDs)
        try storage.unpinItems(itemIDs)
        invalidateAfterMutation(history: true, catalog: false, pinboardIDs: sourceBoardIDs)
    }

    func deleteItems(_ itemIDs: [UUID]) throws {
        let sourceBoardIDs = cachedBoardIDs(containing: itemIDs)
        try storage.deleteItems(ids: itemIDs)
        invalidateAfterMutation(history: true, catalog: false, pinboardIDs: sourceBoardIDs)
    }

    func update(_ item: ClipboardItem) throws {
        let previousBoardIDs = cachedBoardIDs(containing: [item.id])
        try storage.insert(item)
        invalidateAfterMutation(
            history: true,
            catalog: false,
            pinboardIDs: previousBoardIDs.union([item.pinnedPinboardID].compactMap { $0 })
        )
    }

    /// Surfaces an existing displayed item as most recently used without changing its board.
    func touch(_ item: ClipboardItem) throws {
        var touchedItem = item
        touchedItem.createdAt = Date()
        try update(touchedItem)
    }

    func requiresRefresh(for selection: ClipboardCollectionSelection) -> Bool {
        guard hasHistoryCache, hasCatalogCache, !isHistoryDirty, !isCatalogDirty else {
            return true
        }
        guard case .pinboard(let pinboardID) = selection else { return false }
        return !loadedPinboardIDs.contains(pinboardID) || dirtyPinboardIDs.contains(pinboardID)
    }

    private func makeSnapshot(
        for selection: ClipboardCollectionSelection,
        changedItemIDs: Set<UUID>
    ) -> ClipboardLibrarySnapshot? {
        guard hasHistoryCache, hasCatalogCache else { return nil }
        if case .pinboard(let pinboardID) = selection,
           !loadedPinboardIDs.contains(pinboardID) {
            return nil
        }
        return ClipboardLibrarySnapshot(
            revision: revision,
            historyItems: historyItems,
            pinboards: pinboards,
            selection: selection,
            displayedItems: items(for: selection),
            changedItemIDs: changedItemIDs
        )
    }

    private func apply(_ payload: ClipboardLibraryRefreshPayload) {
        if let refreshedHistory = payload.historyItems {
            historyItems = refreshedHistory
            hasHistoryCache = true
            isHistoryDirty = false
        }
        if let refreshedPinboards = payload.pinboards {
            pinboards = refreshedPinboards
            hasCatalogCache = true
            isCatalogDirty = false
            let currentPinboardIDs = Set(refreshedPinboards.map(\.id))
            pinboardItemsByID = pinboardItemsByID.filter { currentPinboardIDs.contains($0.key) }
            loadedPinboardIDs.formIntersection(currentPinboardIDs)
            dirtyPinboardIDs.formIntersection(currentPinboardIDs)
        }
        if let pinboardID = payload.pinboardID, let pinboardItems = payload.pinboardItems {
            pinboardItemsByID[pinboardID] = pinboardItems
            loadedPinboardIDs.insert(pinboardID)
            dirtyPinboardIDs.remove(pinboardID)
        }
    }

    private func invalidateAfterMutation(
        history: Bool,
        catalog: Bool,
        pinboardIDs: Set<UUID>
    ) {
        if history {
            isHistoryDirty = true
        }
        if catalog {
            isCatalogDirty = true
        }
        dirtyPinboardIDs.formUnion(pinboardIDs)
        revision += 1
    }

    private func cachedBoardIDs(containing itemIDs: [UUID]) -> Set<UUID> {
        let identifiers = Set(itemIDs)
        var boardIDs = Set(historyItems.compactMap { item in
            identifiers.contains(item.id) ? item.pinnedPinboardID : nil
        })
        boardIDs.formUnion(pinboardItemsByID.compactMap { boardID, items in
            items.contains(where: { identifiers.contains($0.id) }) ? boardID : nil
        })
        return boardIDs
    }

}

func changedClipboardItemIDs(
    from previousItems: [ClipboardItem],
    to refreshedItems: [ClipboardItem]
) -> Set<UUID> {
    let previousByID = Dictionary(uniqueKeysWithValues: previousItems.map { ($0.id, $0) })
    let refreshedByID = Dictionary(uniqueKeysWithValues: refreshedItems.map { ($0.id, $0) })
    let allIDs = Set(previousByID.keys).union(refreshedByID.keys)
    return Set(allIDs.filter { itemID in
        guard let previous = previousByID[itemID],
              let refreshed = refreshedByID[itemID] else {
            return true
        }
        return !clipboardItemsAreEqual(previous, refreshed)
    })
}

func clipboardItemsAreEqual(_ lhs: ClipboardItem, _ rhs: ClipboardItem) -> Bool {
    lhs.id == rhs.id
        && lhs.contentType == rhs.contentType
        && lhs.contentData == rhs.contentData
        && lhs.searchText == rhs.searchText
        && lhs.sourceAppBundleID == rhs.sourceAppBundleID
        && lhs.sourceAppName == rhs.sourceAppName
        && lhs.createdAt == rhs.createdAt
        && lhs.deviceID == rhs.deviceID
        && lhs.pinnedPinboardID == rhs.pinnedPinboardID
        && lhs.metadata == rhs.metadata
}
