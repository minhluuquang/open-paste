import Foundation
import OpenPasteCore

/// Injects narrow storage read hooks while forwarding operations to real storage.
final class HookedStorage: StorageServicing, @unchecked Sendable {
    private let base: any StorageServicing
    private let beforeHistoryRead: (@Sendable () throws -> Void)?
    private let beforeSearchRead: (@Sendable () throws -> Void)?
    private let beforePinboardItemsRead: (@Sendable (UUID) throws -> Void)?
    private let afterPinboardItemsRead: (@Sendable (UUID) -> Void)?
    private let afterSearchFilterRead: (@Sendable () -> Void)?

    init(
        base: any StorageServicing,
        beforeHistoryRead: (@Sendable () throws -> Void)? = nil,
        beforeSearchRead: (@Sendable () throws -> Void)? = nil,
        beforePinboardItemsRead: (@Sendable (UUID) throws -> Void)? = nil,
        afterPinboardItemsRead: (@Sendable (UUID) -> Void)? = nil,
        afterSearchFilterRead: (@Sendable () -> Void)? = nil
    ) {
        self.base = base
        self.beforeHistoryRead = beforeHistoryRead
        self.beforeSearchRead = beforeSearchRead
        self.beforePinboardItemsRead = beforePinboardItemsRead
        self.afterPinboardItemsRead = afterPinboardItemsRead
        self.afterSearchFilterRead = afterSearchFilterRead
    }

    @discardableResult
    func insert(_ item: ClipboardItem) throws -> UUID {
        try base.insert(item)
    }

    func updateSearchText(_ searchText: String?, forItemID id: UUID) throws -> Bool {
        try base.updateSearchText(searchText, forItemID: id)
    }

    func search(_ request: ClipboardSearchRequest) async throws -> [ClipboardSearchResult] {
        try beforeSearchRead?()
        return try await base.search(request)
    }

    func fetchSearchFilterOptions() throws -> ClipboardSearchFilterOptions {
        let options = try base.fetchSearchFilterOptions()
        afterSearchFilterRead?()
        return options
    }

    func fetchHistoryItems() throws -> [ClipboardItem] {
        try beforeHistoryRead?()
        return try base.fetchHistoryItems()
    }

    func expireHistoryItems(ids: [UUID]) throws {
        try base.expireHistoryItems(ids: ids)
    }

    func deleteItems(ids: [UUID]) throws {
        try base.deleteItems(ids: ids)
    }

    func fetchPinboards() throws -> [Pinboard] {
        try base.fetchPinboards()
    }

    func fetchPinboardItems(pinboardID: UUID) throws -> [ClipboardItem] {
        try beforePinboardItemsRead?(pinboardID)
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
}
