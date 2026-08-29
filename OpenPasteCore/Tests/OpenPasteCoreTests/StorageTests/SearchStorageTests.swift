import Foundation
import Testing

@testable import OpenPasteCore

struct SearchStorageTests {
  @Test func compilesWordPrefixesPhrasesAndUnfinishedQuotes() async throws {
    #expect(ClipboardFTSQueryCompiler.compile("  alpha roadmap ") == "\"alpha\"* AND \"roadmap\"*")
    #expect(ClipboardFTSQueryCompiler.compile("\"alpha roadmap\"") == "\"alpha roadmap\"")
    #expect(
      ClipboardFTSQueryCompiler.compile("alpha \"road map")
        == "\"alpha\"* AND \"road\"* AND \"map\"*")
    #expect(ClipboardFTSQueryCompiler.compile("  \n ") == nil)

    let storage = try makeStorage()
    let exact = makeItem("alpha roadmap", timestamp: 2)
    let separated = makeItem("alpha delayed roadmap", timestamp: 1)
    try storage.insert(exact)
    try storage.insert(separated)

    #expect(
      try await storage.search(ClipboardSearchRequest(query: "alp road")).map(\.item.id) == [
        exact.id, separated.id,
      ])
    #expect(
      try await storage.search(ClipboardSearchRequest(query: "\"alpha roadmap\"")).map(\.item.id)
        == [exact.id])
    #expect(
      try await storage.search(ClipboardSearchRequest(query: "alpha \"road")).map(\.item.id) == [
        exact.id, separated.id,
      ])
  }

  @Test func bindsPunctuationAndQuoteLikeInputWithoutFTSSyntaxErrors() async throws {
    let storage = try makeStorage()
    let item = makeItem("atlas release candidate", timestamp: 1)
    try storage.insert(item)

    #expect(
      try await storage.search(ClipboardSearchRequest(query: "atlas:")).map(\.item.id) == [item.id])
    #expect(
      try await storage.search(ClipboardSearchRequest(query: "atlas \"release")).map(\.item.id) == [
        item.id
      ])
    #expect(try await storage.search(ClipboardSearchRequest(query: "atlas OR *")).isEmpty)
  }

  @Test func blankQuerySupportsFiveTypeFiltersAndTextIncludesRichText() async throws {
    let storage = try makeStorage()
    let fixtures: [(ContentType, ClipboardSearchContentType)] = [
      (.text, .text),
      (.richText, .text),
      (.image, .image),
      (.url, .link),
      (.file, .file),
      (.color, .color),
    ]
    for (index, fixture) in fixtures.enumerated() {
      try storage.insert(
        makeItem(
          "fixture-\(index)",
          contentType: fixture.0,
          timestamp: TimeInterval(index)
        ))
    }

    for searchType in ClipboardSearchContentType.allCases {
      let request = ClipboardSearchRequest(
        filters: ClipboardSearchFilters(contentTypes: [searchType])
      )
      let results = try await storage.search(request)
      let expectedCount = searchType == .text ? 2 : 1
      #expect(results.count == expectedCount)
      #expect(
        results.allSatisfy {
          ClipboardSearchContentType(contentType: $0.item.contentType) == searchType
        })
    }
  }

  @Test func valuesWithinCategoriesWidenAndCategoriesAcrossFiltersNarrow() async throws {
    let storage = try makeStorage()
    let editorImage = makeItem(
      "editor image",
      contentType: .image,
      sourceBundleID: "com.example.editor",
      deviceID: "Mac A",
      timestamp: 3
    )
    let browserLink = makeItem(
      "browser link",
      contentType: .url,
      sourceBundleID: "com.example.browser",
      deviceID: "Mac B",
      timestamp: 2
    )
    let editorText = makeItem(
      "editor text",
      sourceBundleID: "com.example.editor",
      deviceID: "Mac B",
      timestamp: 1
    )
    for item in [editorImage, browserLink, editorText] {
      try storage.insert(item)
    }

    let widened = ClipboardSearchRequest(
      filters: ClipboardSearchFilters(
        contentTypes: [.image, .link],
        sourceAppBundleIDs: ["com.example.editor", "com.example.browser"]
      ))
    #expect(try await storage.search(widened).map(\.item.id) == [editorImage.id, browserLink.id])

    let narrowed = ClipboardSearchRequest(
      filters: ClipboardSearchFilters(
        contentTypes: [.image, .link],
        sourceAppBundleIDs: ["com.example.editor"],
        deviceIDs: ["Mac A", "Mac B"]
      ))
    #expect(try await storage.search(narrowed).map(\.item.id) == [editorImage.id])
  }

  @Test func dateIntervalsUseInclusiveStartAndExclusiveEnd() async throws {
    let storage = try makeStorage()
    let before = makeItem("before", timestamp: 99)
    let start = makeItem("start", timestamp: 100)
    let inside = makeItem("inside", timestamp: 199.999)
    let end = makeItem("end", timestamp: 200)
    for item in [before, start, inside, end] {
      try storage.insert(item)
    }

    let request = ClipboardSearchRequest(
      filters: ClipboardSearchFilters(
        dateInterval: DateInterval(
          start: Date(timeIntervalSince1970: 100),
          end: Date(timeIntervalSince1970: 200)
        )
      ))
    #expect(try await storage.search(request).map(\.item.id) == [inside.id, start.id])
  }

  @Test func returnsNewestFirstAndReportsEveryReachableLocation() async throws {
    let storage = try makeStorage()
    let hidden = makeItem("hidden pinned", timestamp: 3)
    let visiblePinned = makeItem("visible pinned", timestamp: 2)
    let visible = makeItem("visible", timestamp: 1)
    for item in [hidden, visiblePinned, visible] {
      try storage.insert(item)
    }
    let board = try storage.createPinboard(
      name: "Saved",
      colorIndex: 2,
      containing: [hidden.id, visiblePinned.id]
    )
    try storage.expireHistoryItems(ids: [hidden.id])

    let results = try await storage.search(ClipboardSearchRequest())
    #expect(results.map(\.item.id) == [hidden.id, visiblePinned.id, visible.id])
    #expect(results[0].locations == [.pinboard(board.id)])
    #expect(results[1].locations == [.history, .pinboard(board.id)])
    #expect(results[2].locations == [.history])

    let pinboardFiltered = try await storage.search(
      ClipboardSearchRequest(
        filters: ClipboardSearchFilters(pinboardIDs: [board.id])
      ))
    #expect(pinboardFiltered.map(\.item.id) == [hidden.id, visiblePinned.id])
  }

  @Test func filterOptionsUseLatestNonemptyAppNamesAndDistinctDevices() async throws {
    let storage = try makeStorage()
    let olderEditor = makeItem(
      "older editor",
      sourceBundleID: "com.example.editor",
      sourceName: "Éditor",
      deviceID: "Z Device",
      timestamp: 1
    )
    let newerEmptyEditor = makeItem(
      "newer editor",
      sourceBundleID: "com.example.editor",
      sourceName: "  ",
      deviceID: "A Device",
      timestamp: 4
    )
    let latestEditor = makeItem(
      "latest editor",
      sourceBundleID: "com.example.editor",
      sourceName: "Editor Latest",
      deviceID: "A Device",
      timestamp: 5
    )
    let fallback = makeItem(
      "fallback",
      sourceBundleID: "com.example.fallback",
      sourceName: nil,
      deviceID: "Z Device",
      timestamp: 3
    )
    let missingBundle = makeItem(
      "missing",
      sourceBundleID: nil,
      sourceName: "Missing",
      deviceID: "A Device",
      timestamp: 2
    )
    for item in [olderEditor, newerEmptyEditor, latestEditor, fallback, missingBundle] {
      try storage.insert(item)
    }

    let options = try storage.fetchSearchFilterOptions()
    #expect(
      options.sourceApps == [
        ClipboardSearchSourceAppOption(
          bundleID: "com.example.fallback", name: "com.example.fallback"),
        ClipboardSearchSourceAppOption(bundleID: "com.example.editor", name: "Editor Latest"),
      ])
    #expect(options.deviceIDs == ["A Device", "Z Device"])
  }

  @Test func currentDeviceRemainsAvailableAsTheOnlyDeviceOption() async throws {
    let storage = try makeStorage()
    try storage.insert(makeItem("only", deviceID: "Current Mac", timestamp: 1))

    #expect(try storage.fetchSearchFilterOptions().deviceIDs == ["Current Mac"])
  }

  @Test func FTSStaysSynchronizedAcrossEditsOCRRecaptureAndDelete() async throws {
    let storage = try makeStorage()
    let original = makeItem("same payload", searchText: "original term", timestamp: 1)
    let originalID = try storage.insert(original)
    #expect(
      try await storage.search(ClipboardSearchRequest(query: "orig")).map(\.item.id) == [originalID]
    )

    var edited = original
    edited.searchText = "edited term"
    let editedID = try storage.insert(edited)
    #expect(editedID == originalID)
    #expect(try await storage.search(ClipboardSearchRequest(query: "orig")).isEmpty)
    #expect(
      try await storage.search(ClipboardSearchRequest(query: "edit")).map(\.item.id) == [originalID]
    )

    #expect(try storage.updateSearchText("recognized image words", forItemID: originalID))
    #expect(
      try await storage.search(ClipboardSearchRequest(query: "recogn")).map(\.item.id) == [
        originalID
      ])

    let recapture = makeItem("same payload", searchText: "recaptured term", timestamp: 2)
    let recapturedID = try storage.insert(recapture)
    #expect(recapturedID == originalID)
    #expect(try await storage.search(ClipboardSearchRequest(query: "recogn")).isEmpty)
    #expect(
      try await storage.search(ClipboardSearchRequest(query: "recap")).map(\.item.id) == [
        originalID
      ])

    try storage.deleteItems(ids: [originalID])
    #expect(try await storage.search(ClipboardSearchRequest(query: "recap")).isEmpty)
    #expect(try storage.updateSearchText("too late", forItemID: originalID) == false)
  }

  private func makeStorage() throws -> SQLiteStorage {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    return try SQLiteStorage(path: directory.appendingPathComponent("history.sqlite").path)
  }

  private func makeItem(
    _ content: String,
    contentType: ContentType = .text,
    searchText: String? = nil,
    sourceBundleID: String? = "com.example.source",
    sourceName: String? = "Source",
    deviceID: String = "Test Device",
    timestamp: TimeInterval
  ) -> ClipboardItem {
    ClipboardItem(
      contentType: contentType,
      contentData: Data(content.utf8),
      searchText: searchText ?? content,
      sourceAppBundleID: sourceBundleID,
      sourceAppName: sourceName,
      createdAt: Date(timeIntervalSince1970: timestamp),
      deviceID: deviceID
    )
  }
}
