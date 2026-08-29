import AppKit
import Foundation
import OpenPasteCore
import Testing

@testable import OpenPaste

@MainActor
struct AppDelegatePanelCoordinationTests {
    @Test func warmShowImmediatelyPreservesCachedHistoryContent() async throws {
        let storage = try makeStorage()
        let item = makeItem("history", timestamp: 1)
        try storage.insert(item)
        let panelController = PanelWindowController()
        let appDelegate = AppDelegate(storage: storage, panelController: panelController)
        defer { panelController.dismissPanel() }

        appDelegate.showPanel(nil)
        await appDelegate.waitForPanelRefresh()
        #expect(panelController.panelView.contentState == .content)
        #expect(panelController.panelView.items.map(\.id) == [item.id])

        panelController.dismissPanel()
        appDelegate.showPanel(nil)

        #expect(panelController.panelView.contentState == .content)
        #expect(panelController.panelView.items.map(\.id) == [item.id])
        await appDelegate.waitForPanelRefresh()
        #expect(panelController.panelView.items.map(\.id) == [item.id])
    }

    @Test func latePinboardRefreshCannotReplaceNewerSelection() async throws {
        let storage = try makeStorage()
        let first = makeItem("first board", timestamp: 1)
        let second = makeItem("second board", timestamp: 2)
        try storage.insert(first)
        try storage.insert(second)
        let firstBoard = try storage.createPinboard(
            name: "First",
            colorIndex: 0,
            containing: [first.id]
        )
        let secondBoard = try storage.createPinboard(
            name: "Second",
            colorIndex: 1,
            containing: [second.id]
        )
        let firstReadStarted = DispatchSemaphore(value: 0)
        let allowFirstRead = DispatchSemaphore(value: 0)
        let firstReadFinished = DispatchSemaphore(value: 0)
        let hookedStorage = HookedStorage(
            base: storage,
            beforePinboardItemsRead: { pinboardID in
                guard pinboardID == firstBoard.id else { return }
                firstReadStarted.signal()
                allowFirstRead.wait()
            },
            afterPinboardItemsRead: { pinboardID in
                guard pinboardID == firstBoard.id else { return }
                firstReadFinished.signal()
            }
        )
        let panelController = PanelWindowController()
        let appDelegate = AppDelegate(storage: hookedStorage, panelController: panelController)
        defer {
            allowFirstRead.signal()
            panelController.dismissPanel()
        }
        appDelegate.showPanel(nil)
        await appDelegate.waitForPanelRefresh()

        appDelegate.selectCollection(.pinboard(firstBoard.id))
        await waitForSignal(firstReadStarted)
        appDelegate.selectCollection(.pinboard(secondBoard.id))
        await appDelegate.waitForPanelRefresh()
        #expect(panelController.panelView.collectionSelection == .pinboard(secondBoard.id))
        #expect(panelController.panelView.items.map(\.id) == [second.id])

        allowFirstRead.signal()
        await waitForSignal(firstReadFinished)
        await Task.yield()

        #expect(panelController.panelView.collectionSelection == .pinboard(secondBoard.id))
        #expect(panelController.panelView.items.map(\.id) == [second.id])
    }

    @Test func uncachedPanelDistinguishesLoadingEmptyAndUnavailable() async throws {
        let emptyStorage = try makeStorage()
        let emptyPanel = PanelWindowController()
        let emptyDelegate = AppDelegate(storage: emptyStorage, panelController: emptyPanel)
        defer { emptyPanel.dismissPanel() }

        emptyDelegate.showPanel(nil)
        #expect(emptyPanel.panelView.contentState == .loading)
        #expect(emptyPanel.panelView.emptyMessage == "Loading…")
        await emptyDelegate.waitForPanelRefresh()
        #expect(emptyPanel.panelView.contentState == .content)
        #expect(emptyPanel.panelView.emptyMessage == "History is empty")

        emptyPanel.dismissPanel()
        let failureSwitch = StorageReadFailureSwitch(isFailing: true)
        let unavailableStorage = HookedStorage(
            base: try makeStorage(),
            beforeHistoryRead: { try failureSwitch.check() }
        )
        let unavailablePanel = PanelWindowController()
        let unavailableDelegate = AppDelegate(
            storage: unavailableStorage,
            panelController: unavailablePanel
        )
        defer { unavailablePanel.dismissPanel() }

        unavailableDelegate.showPanel(nil)
        await unavailableDelegate.waitForPanelRefresh()
        #expect(unavailablePanel.panelView.contentState == .unavailable)
        #expect(unavailablePanel.panelView.emptyMessage == "Clipboard unavailable")
    }

    @Test func failedDirtyRefreshKeepsLastGoodContentAndCanRetry() async throws {
        let storage = try makeStorage()
        let cachedItem = makeItem("cached", timestamp: 1)
        try storage.insert(cachedItem)
        let failureSwitch = StorageReadFailureSwitch(isFailing: false)
        let hookedStorage = HookedStorage(
            base: storage,
            beforeHistoryRead: { try failureSwitch.check() }
        )
        let panelController = PanelWindowController()
        let appDelegate = AppDelegate(storage: hookedStorage, panelController: panelController)
        defer { panelController.dismissPanel() }
        appDelegate.showPanel(nil)
        await appDelegate.waitForPanelRefresh()

        let newItem = makeItem("new", timestamp: 2)
        try storage.insert(newItem)
        failureSwitch.setFailing(true)
        appDelegate.handleLibraryInvalidation(.history)
        await appDelegate.waitForPanelRefresh()

        #expect(panelController.panelView.contentState == .content)
        #expect(panelController.panelView.items.map(\.id) == [cachedItem.id])

        failureSwitch.setFailing(false)
        appDelegate.handleLibraryInvalidation(.history)
        await appDelegate.waitForPanelRefresh()

        #expect(panelController.panelView.contentState == .content)
        #expect(panelController.panelView.items.map(\.id) == [newItem.id, cachedItem.id])
    }

    @Test func failedSearchShowsUnavailableAndExitRestoresCachedCollection() async throws {
        let storage = try makeStorage()
        let item = makeItem("searchable", timestamp: 1)
        try storage.insert(item)
        let failureSwitch = StorageReadFailureSwitch(isFailing: false)
        let hookedStorage = HookedStorage(
            base: storage,
            beforeSearchRead: { try failureSwitch.check() }
        )
        let panelController = PanelWindowController()
        let appDelegate = AppDelegate(storage: hookedStorage, panelController: panelController)
        defer { panelController.dismissPanel() }

        appDelegate.showPanel(nil)
        await appDelegate.waitForPanelRefresh()
        #expect(panelController.panelView.items.map(\.id) == [item.id])

        failureSwitch.setFailing(true)
        panelController.panelView.beginSearch(initialText: "searchable")
        await appDelegate.waitForSearchRefresh()

        #expect(panelController.panelView.contentState == .unavailable)
        #expect(panelController.panelView.emptyMessage == "Search unavailable")
        #expect(panelController.panelView.items.isEmpty)

        appDelegate.clipboardPanelView(
            panelController.panelView,
            didEndSearchSelecting: nil
        )
        await appDelegate.waitForPanelRefresh()

        #expect(!panelController.panelView.isSearching)
        #expect(panelController.panelView.contentState == .content)
        #expect(panelController.panelView.items.map(\.id) == [item.id])
    }

    @Test func showInLoadsColdDestinationAndRevealsRequestedItem() async throws {
        let storage = try makeStorage()
        let item = makeItem("pinned result", timestamp: 1)
        try storage.insert(item)
        let pinboard = try storage.createPinboard(
            name: "Destination",
            colorIndex: 0,
            containing: [item.id]
        )
        let panelController = PanelWindowController()
        let appDelegate = AppDelegate(storage: storage, panelController: panelController)
        defer { panelController.dismissPanel() }

        appDelegate.showPanel(nil)
        await appDelegate.waitForPanelRefresh()
        panelController.panelView.beginSearch(initialText: nil)
        await appDelegate.waitForSearchRefresh()
        appDelegate.clipboardPanelView(
            panelController.panelView,
            didRequestShow: item.id,
            in: .pinboard(pinboard.id)
        )
        await appDelegate.waitForPanelRefresh()

        #expect(panelController.panelView.collectionSelection == .pinboard(pinboard.id))
        #expect(panelController.panelView.items.map(\.id) == [item.id])
        #expect(panelController.panelView.focusedItemID == item.id)
        #expect(panelController.panelView.selectedItemIDs == [item.id])
    }

    @Test func staleSearchCatalogCompletionCannotReplaceNewerGeneration() async throws {
        let storage = try makeStorage()
        let original = ClipboardItem(
            contentType: .text,
            contentData: Data("original".utf8),
            searchText: "original",
            sourceAppBundleID: "com.example.original",
            sourceAppName: "Original",
            deviceID: "test"
        )
        try storage.insert(original)
        let catalogReads = ControlledSearchCatalogReads()
        let hookedStorage = HookedStorage(
            base: storage,
            afterSearchFilterRead: { catalogReads.didReadCatalog() }
        )
        let panelController = PanelWindowController()
        let appDelegate = AppDelegate(storage: hookedStorage, panelController: panelController)
        defer {
            catalogReads.releaseAll()
            panelController.dismissPanel()
        }

        appDelegate.showPanel(nil)
        await appDelegate.waitForPanelRefresh()
        panelController.panelView.beginSearch(initialText: nil)
        await waitForSignal(catalogReads.firstRead)

        let newer = ClipboardItem(
            contentType: .text,
            contentData: Data("newer".utf8),
            searchText: "newer",
            sourceAppBundleID: "com.example.newer",
            sourceAppName: "Newer",
            deviceID: "test"
        )
        try storage.insert(newer)
        appDelegate.handleLibraryInvalidation(.history)
        await waitForSignal(catalogReads.secondRead)
        catalogReads.releaseFirst.signal()
        await waitForSignal(catalogReads.firstReadReturned)
        await Task.yield()
        #expect(appDelegate.searchFilterOptionsForTesting.sourceApps.isEmpty)

        catalogReads.releaseSecond.signal()
        await appDelegate.waitForSearchRefresh()
        #expect(
            Set(appDelegate.searchFilterOptionsForTesting.sourceApps.map(\.bundleID))
                == ["com.example.original", "com.example.newer"]
        )
    }

    private func waitForSignal(_ semaphore: DispatchSemaphore) async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                semaphore.wait()
                continuation.resume()
            }
        }
    }

    private func makeStorage() throws -> SQLiteStorage {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("openpaste-app-coordination-\(UUID().uuidString)", isDirectory: true)
        return try SQLiteStorage(path: directory.appendingPathComponent("history.sqlite").path)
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

private final class StorageReadFailureSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var isFailing: Bool

    init(isFailing: Bool) {
        self.isFailing = isFailing
    }

    func setFailing(_ isFailing: Bool) {
        lock.withLock {
            self.isFailing = isFailing
        }
    }

    func check() throws {
        if lock.withLock({ isFailing }) {
            throw StorageReadFailure.expected
        }
    }

    private enum StorageReadFailure: Error {
        case expected
    }
}

private final class ControlledSearchCatalogReads: @unchecked Sendable {
    let firstRead = DispatchSemaphore(value: 0)
    let secondRead = DispatchSemaphore(value: 0)
    let firstReadReturned = DispatchSemaphore(value: 0)
    let releaseFirst = DispatchSemaphore(value: 0)
    let releaseSecond = DispatchSemaphore(value: 0)

    private let lock = NSLock()
    private var readCount = 0

    func didReadCatalog() {
        let currentRead = lock.withLock {
            readCount += 1
            return readCount
        }
        switch currentRead {
        case 1:
            firstRead.signal()
            releaseFirst.wait()
            firstReadReturned.signal()
        case 2:
            secondRead.signal()
            releaseSecond.wait()
        default:
            break
        }
    }

    func releaseAll() {
        releaseFirst.signal()
        releaseSecond.signal()
    }
}
