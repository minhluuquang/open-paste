import Foundation
import OpenPasteCore

/// Thread-safe read counts for panel coordination and cache tests.
struct StorageReadCounts: Equatable, Sendable {
    var history = 0
    var pinboards = 0
    var pinboardItems = 0
    var search = 0
    var searchFilters = 0
}

/// Counts storage reads while forwarding every operation to a real isolated storage service.
final class CountingStorage: StorageServicing, @unchecked Sendable {
    private let base: any StorageServicing
    private let beforeHistoryRead: (@Sendable () throws -> Void)?
    private let beforePinboardItemsRead: (@Sendable (UUID) throws -> Void)?
    private let afterPinboardItemsRead: (@Sendable (UUID) -> Void)?
    private let beforeSearchFilterRead: (@Sendable () throws -> Void)?
    private let afterSearchFilterRead: (@Sendable () -> Void)?
    private let lock = NSLock()
    private var readCounts = StorageReadCounts()

    init(
        base: any StorageServicing,
        beforeHistoryRead: (@Sendable () throws -> Void)? = nil,
        beforePinboardItemsRead: (@Sendable (UUID) throws -> Void)? = nil,
        afterPinboardItemsRead: (@Sendable (UUID) -> Void)? = nil,
        beforeSearchFilterRead: (@Sendable () throws -> Void)? = nil,
        afterSearchFilterRead: (@Sendable () -> Void)? = nil
    ) {
        self.base = base
        self.beforeHistoryRead = beforeHistoryRead
        self.beforePinboardItemsRead = beforePinboardItemsRead
        self.afterPinboardItemsRead = afterPinboardItemsRead
        self.beforeSearchFilterRead = beforeSearchFilterRead
        self.afterSearchFilterRead = afterSearchFilterRead
    }

    var counts: StorageReadCounts {
        lock.withLock { readCounts }
    }

    @discardableResult
    func insert(_ item: ClipboardItem) throws -> UUID {
        try base.insert(item)
    }

    func updateSearchText(_ searchText: String?, forItemID id: UUID) throws -> Bool {
        try base.updateSearchText(searchText, forItemID: id)
    }

    func search(_ request: ClipboardSearchRequest) async throws -> [ClipboardSearchResult] {
        increment(\.search)
        return try await base.search(request)
    }

    func fetchSearchFilterOptions() throws -> ClipboardSearchFilterOptions {
        try beforeSearchFilterRead?()
        increment(\.searchFilters)
        let options = try base.fetchSearchFilterOptions()
        afterSearchFilterRead?()
        return options
    }

    func fetchHistoryItems() throws -> [ClipboardItem] {
        try beforeHistoryRead?()
        increment(\.history)
        return try base.fetchHistoryItems()
    }

    func expireHistoryItems(ids: [UUID]) throws {
        try base.expireHistoryItems(ids: ids)
    }

    func deleteItems(ids: [UUID]) throws {
        try base.deleteItems(ids: ids)
    }

    func fetchPinboards() throws -> [Pinboard] {
        increment(\.pinboards)
        return try base.fetchPinboards()
    }

    func fetchPinboardItems(pinboardID: UUID) throws -> [ClipboardItem] {
        try beforePinboardItemsRead?(pinboardID)
        increment(\.pinboardItems)
        let items = try base.fetchPinboardItems(pinboardID: pinboardID)
        afterPinboardItemsRead?(pinboardID)
        return items
    }

    func createPinboard(
        name: String,
        colorIndex: Int,
        containing itemIDs: [UUID]
    ) throws -> Pinboard {
        try base.createPinboard(name: name, colorIndex: colorIndex, containing: itemIDs)
    }

    func updatePinboard(id: UUID, name: String, colorIndex: Int) throws {
        try base.updatePinboard(id: id, name: name, colorIndex: colorIndex)
    }

    func movePinboard(id: UUID, to index: Int) throws {
        try base.movePinboard(id: id, to: index)
    }

    func deletePinboardAndItems(id: UUID) throws {
        try base.deletePinboardAndItems(id: id)
    }

    func moveItems(_ itemIDs: [UUID], toPinboard pinboardID: UUID, at index: Int?) throws {
        try base.moveItems(itemIDs, toPinboard: pinboardID, at: index)
    }

    func unpinItems(_ itemIDs: [UUID]) throws {
        try base.unpinItems(itemIDs)
    }

    func count() throws -> Int {
        try base.count()
    }

    private func increment(_ keyPath: WritableKeyPath<StorageReadCounts, Int>) {
        lock.withLock {
            readCounts[keyPath: keyPath] += 1
        }
    }
}
