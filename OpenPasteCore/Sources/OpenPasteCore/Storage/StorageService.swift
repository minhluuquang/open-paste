import Foundation

/// Persists clipboard history and ordered personal pinboard membership.
public protocol StorageServicing: Sendable {
    @discardableResult
    func insert(_ item: ClipboardItem) throws -> UUID
    func updateSearchText(_ searchText: String?, forItemID id: UUID) throws -> Bool
    func search(_ request: ClipboardSearchRequest) async throws -> [ClipboardSearchResult]
    func fetchSearchFilterOptions() throws -> ClipboardSearchFilterOptions
    func fetchHistoryItems() throws -> [ClipboardItem]
    func expireHistoryItems(ids: [UUID]) throws
    func deleteItems(ids: [UUID]) throws
    func fetchPinboards() throws -> [Pinboard]
    func fetchPinboardItems(pinboardID: UUID) throws -> [ClipboardItem]
    func createPinboard(name: String, colorIndex: Int, containing itemIDs: [UUID]) throws -> Pinboard
    func updatePinboard(id: UUID, name: String, colorIndex: Int) throws
    func movePinboard(id: UUID, to index: Int) throws
    func deletePinboardAndItems(id: UUID) throws
    func moveItems(_ itemIDs: [UUID], toPinboard pinboardID: UUID, at index: Int?) throws
    func unpinItems(_ itemIDs: [UUID]) throws
    func count() throws -> Int
}

