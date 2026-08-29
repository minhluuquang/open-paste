import Foundation
import SQLite3
import Testing

@testable import OpenPasteCore

struct SQLiteStorageTests {
  private func makeStorage() throws -> SQLiteStorage {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString, isDirectory: true)
    return try SQLiteStorage(path: directory.appendingPathComponent("history.sqlite").path)
  }

  private func makeItem() -> ClipboardItem {
    ClipboardItem(
      contentType: .text,
      contentData: Data("persistent clipboard item".utf8),
      searchText: "persistent",
      sourceAppBundleID: "com.example.editor",
      sourceAppName: "Editor",
      createdAt: Date(timeIntervalSince1970: 123_456),
      deviceID: "test-device",
      metadata: ["kind": "snippet"]
    )
  }

  @Test func persistsItemsAndBlobsAcrossStorageReopen() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let databaseURL = directory.appendingPathComponent("history.sqlite")
    let older = ClipboardItem(
      contentType: .text,
      contentData: Data("older payload".utf8),
      searchText: "older searchable text",
      sourceAppBundleID: "com.example.writer",
      sourceAppName: "Writer",
      createdAt: Date(timeIntervalSince1970: 100),
      deviceID: "Older Mac",
      metadata: ["kind": "note"]
    )
    let newer = ClipboardItem(
      contentType: .image,
      contentData: Data([0x89, 0x50, 0x4E, 0x47]),
      searchText: "newer searchable text",
      sourceAppBundleID: "com.example.images",
      sourceAppName: "Images",
      createdAt: Date(timeIntervalSince1970: 200),
      deviceID: "Newer Mac",
      metadata: ["kind": "screenshot"]
    )
    do {
      let storage = try SQLiteStorage(path: databaseURL.path)
      try storage.insert(older)
      try storage.insert(newer)
    }

    let reopened = try SQLiteStorage(path: databaseURL.path)
    let fetched = try reopened.fetchHistoryItems()
    #expect(fetched.map(\.id) == [newer.id, older.id])
    let fetchedNewer = try #require(fetched.first)
    #expect(fetchedNewer.contentType == newer.contentType)
    #expect(fetchedNewer.contentData == newer.contentData)
    #expect(fetchedNewer.searchText == newer.searchText)
    #expect(fetchedNewer.sourceAppBundleID == newer.sourceAppBundleID)
    #expect(fetchedNewer.sourceAppName == newer.sourceAppName)
    #expect(fetchedNewer.createdAt == newer.createdAt)
    #expect(fetchedNewer.deviceID == newer.deviceID)
    #expect(fetchedNewer.metadata == newer.metadata)
    let fetchedOlder = try #require(fetched.last)
    #expect(fetchedOlder.contentType == older.contentType)
    #expect(fetchedOlder.contentData == older.contentData)
    #expect(fetchedOlder.searchText == older.searchText)
    #expect(fetchedOlder.sourceAppBundleID == older.sourceAppBundleID)
    #expect(fetchedOlder.sourceAppName == older.sourceAppName)
    #expect(fetchedOlder.createdAt == older.createdAt)
    #expect(fetchedOlder.deviceID == older.deviceID)
    #expect(fetchedOlder.metadata == older.metadata)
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
    let storage = try makeStorage()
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
