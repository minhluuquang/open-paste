import Foundation
import SQLite3
import Testing

@testable import OpenPasteCore

struct SQLiteStorageTests {
  private func makeStorage() throws -> (SQLiteStorage, URL) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString, isDirectory: true)
    let storage = try SQLiteStorage(path: directory.appendingPathComponent("history.sqlite").path)
    return (storage, directory)
  }

  private func makeItem(pinboardID: UUID? = nil) -> ClipboardItem {
    ClipboardItem(
      contentType: .text,
      contentData: Data((pinboardID?.uuidString ?? "persistent clipboard item").utf8),
      searchText: "persistent",
      sourceAppBundleID: "com.example.editor",
      sourceAppName: "Editor",
      createdAt: Date(timeIntervalSince1970: 123_456),
      deviceID: "test-device",
      pinnedPinboardID: pinboardID,
      metadata: ["kind": "snippet"]
    )
  }

  @Test func insertsFetchesAndCountsItems() throws {
    let (storage, _) = try makeStorage()
    let item = makeItem()

    try storage.insert(item)

    #expect(try storage.count() == 1)
    let fetched = try storage.fetchHistoryItems()
    #expect(fetched.count == 1)
    #expect(fetched.first?.id == item.id)
    #expect(fetched.first?.contentData == item.contentData)
    #expect(fetched.first?.metadata == item.metadata)
    #expect(fetched.first?.pinnedPinboardID == nil)
  }

  @Test func permanentlyDeletesPinnedAndUnpinnedItems() throws {
    let (storage, _) = try makeStorage()
    let unpinned = makeItem()
    let pinned = ClipboardItem(
      contentType: .text,
      contentData: Data("pinned clipboard item".utf8),
      createdAt: Date(timeIntervalSince1970: 123_457),
      deviceID: "test-device"
    )
    try storage.insert(unpinned)
    try storage.insert(pinned)
    _ = try storage.createPinboard(name: "Saved", colorIndex: 0, containing: [pinned.id])

    try storage.deleteItems(ids: [unpinned.id, pinned.id])

    #expect(try storage.count() == 0)
  }

  @Test func reopensCurrentSchemaWithoutChangingData() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("history.sqlite")
    let storage = try SQLiteStorage(path: databaseURL.path)
    let item = makeItem()
    try storage.insert(item)

    let reopened = try SQLiteStorage(path: databaseURL.path)

    #expect(try reopened.count() == 1)
    #expect(try reopened.fetchHistoryItems().first?.id == item.id)
  }

  @Test func repairsMissingFTSIndexRowsBeforeMovedItemDeletion() async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("history.sqlite")
    let item: ClipboardItem
    let pinboard: Pinboard
    do {
      let storage = try SQLiteStorage(path: databaseURL.path)
      item = makeItem()
      try storage.insert(item)
      pinboard = try storage.createPinboard(
        name: "Useful Links",
        colorIndex: 0,
        containing: []
      )
    }

    var rawDatabase: OpaquePointer?
    #expect(sqlite3_open(databaseURL.path, &rawDatabase) == SQLITE_OK)
    let openedDatabase = try #require(rawDatabase)
    #expect(
      sqlite3_exec(
        openedDatabase,
        "DELETE FROM clipboard_items_fts; PRAGMA user_version = 0",
        nil,
        nil,
        nil
      ) == SQLITE_OK)
    sqlite3_close(openedDatabase)

    let reopened = try SQLiteStorage(path: databaseURL.path)
    try reopened.moveItems([item.id], toPinboard: pinboard.id, at: nil)
    #expect(
      try await reopened.search(ClipboardSearchRequest(query: "persistent")).map(\.item.id)
        == [item.id]
    )
    try reopened.deleteItems(ids: [item.id])

    #expect(try reopened.count() == 0)
    #expect(try reopened.fetchPinboardItems(pinboardID: pinboard.id).isEmpty)
  }
  @Test func duplicateContentKeepsOneEntryAndBumpsTimestamp() throws {
    let (storage, _) = try makeStorage()
    let original = makeItem()
    try storage.insert(original)

    let recapture = ClipboardItem(
      contentType: original.contentType,
      contentData: original.contentData,
      searchText: "updated",
      createdAt: Date(),
      deviceID: original.deviceID
    )
    try storage.insert(recapture)

    #expect(try storage.count() == 1)
    let fetched = try storage.fetchHistoryItems()
    #expect(fetched.first?.id == original.id)
    #expect(
      fetched.first.map { abs($0.createdAt.timeIntervalSince(recapture.createdAt)) < 0.001 } == true
    )
    #expect(fetched.first?.searchText == recapture.searchText)
  }
}
