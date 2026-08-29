import Foundation
import OpenPasteCore
import Testing

@testable import OpenPaste

struct CountingStorageTests {
    @Test func countsPanelStorageReadsWithoutCountingMutations() async throws { let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("openpaste-counting-storage-\(UUID().uuidString)", isDirectory: true)
    let base = try SQLiteStorage(path: directory.appendingPathComponent("history.sqlite").path)
    let item = ClipboardItem(
        contentType: .text,
        contentData: Data("counted storage".utf8),
        searchText: "counted storage",
        deviceID: "test"
    )
    try base.insert(item)
    let pinboard = try base.createPinboard(name: "Counted", colorIndex: 0, containing: [item.id])
    let storage = CountingStorage(base: base)
    
    _ = try storage.fetchHistoryItems()
    _ = try storage.fetchPinboards()
    _ = try storage.fetchPinboardItems(pinboardID: pinboard.id)
    _ = try await storage.search(ClipboardSearchRequest(query: "counted"))
    _ = try storage.fetchSearchFilterOptions()
    _ = try storage.count()
    
    #expect(storage.counts == StorageReadCounts(
        history: 1,
        pinboards: 1,
        pinboardItems: 1,
        search: 1,
        searchFilters: 1
    ))
         }
}
