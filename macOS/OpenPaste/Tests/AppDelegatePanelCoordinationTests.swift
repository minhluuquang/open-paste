import AppKit
import Foundation
import OpenPasteCore
import Testing

@testable import OpenPaste

@MainActor
struct AppDelegatePanelCoordinationTests {
    @Test func coldShowReadsOnceAndCleanWarmShowReadsNothing() async throws {
        let storage = try makeStorage()
        let item = makeItem("history", timestamp: 1)
        try storage.insert(item)
        let countingStorage = CountingStorage(base: storage)
        let panelController = PanelWindowController()
        let appDelegate = AppDelegate(
            storage: countingStorage,
            panelController: panelController
        )
        defer { panelController.dismissPanel() }

        appDelegate.showPanel(nil)
        await appDelegate.waitForPanelRefresh()

        #expect(countingStorage.counts.history == 1)
        #expect(countingStorage.counts.pinboards == 1)
        #expect(countingStorage.counts.pinboardItems == 0)
        #expect(panelController.panelView.items.map(\.id) == [item.id])
        let coldSnapshotApplications = panelController.panelView.snapshotApplicationCount

        panelController.dismissPanel()
        appDelegate.showPanel(nil)
        await appDelegate.waitForPanelRefresh()

        #expect(countingStorage.counts.history == 1)
        #expect(countingStorage.counts.pinboards == 1)
        #expect(countingStorage.counts.pinboardItems == 0)
        #expect(panelController.panelView.snapshotApplicationCount == coldSnapshotApplications)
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
        let countingStorage = CountingStorage(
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
        let appDelegate = AppDelegate(
            storage: countingStorage,
            panelController: panelController
        )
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
        let unavailableStorage = CountingStorage(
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

    @Test func failedDirtyRefreshPreservesCachedCardsForRetry() async throws {
        let storage = try makeStorage()
        let cachedItem = makeItem("cached", timestamp: 1)
        try storage.insert(cachedItem)
        let failureSwitch = StorageReadFailureSwitch(isFailing: false)
        let countingStorage = CountingStorage(
            base: storage,
            beforeHistoryRead: { try failureSwitch.check() }
        )
        let panelController = PanelWindowController()
        let appDelegate = AppDelegate(
            storage: countingStorage,
            panelController: panelController
        )
        defer { panelController.dismissPanel() }
        appDelegate.showPanel(nil)
        await appDelegate.waitForPanelRefresh()
        let cachedSnapshotApplications = panelController.panelView.snapshotApplicationCount

        let newItem = makeItem("new", timestamp: 2)
        try storage.insert(newItem)
        failureSwitch.setFailing(true)
        appDelegate.handleLibraryInvalidation(.history)
        await appDelegate.waitForPanelRefresh()

        #expect(panelController.panelView.contentState == .content)
        #expect(panelController.panelView.items.map(\.id) == [cachedItem.id])
        #expect(panelController.panelView.snapshotApplicationCount == cachedSnapshotApplications)

        failureSwitch.setFailing(false)
        appDelegate.handleLibraryInvalidation(.history)
        await appDelegate.waitForPanelRefresh()

        #expect(panelController.panelView.items.map(\.id) == [newItem.id, cachedItem.id])
    }

    @Test func searchEntryAndCachedExitDoNotReloadLibrarySnapshots() async throws {
        let storage = try makeStorage()
        let item = makeItem("searchable", timestamp: 1)
        try storage.insert(item)
        let countingStorage = CountingStorage(base: storage)
        let panelController = PanelWindowController()
        let appDelegate = AppDelegate(
            storage: countingStorage,
            panelController: panelController
        )
        defer { panelController.dismissPanel() }

        appDelegate.showPanel(nil)
        await appDelegate.waitForPanelRefresh()
        let initialCounts = countingStorage.counts
        let initialSnapshotApplications = panelController.panelView.snapshotApplicationCount

        panelController.panelView.beginSearch(initialText: nil)
        #expect(panelController.panelView.items.map(\.id) == [item.id])
        await appDelegate.waitForSearchRefresh()
        appDelegate.clipboardPanelView(
            panelController.panelView,
            didEndSearchSelecting: nil
        )
        await appDelegate.waitForPanelRefresh()

        #expect(countingStorage.counts.history == initialCounts.history)
        #expect(countingStorage.counts.pinboards == initialCounts.pinboards)
        #expect(countingStorage.counts.pinboardItems == initialCounts.pinboardItems)
        #expect(countingStorage.counts.search == initialCounts.search + 1)
        #expect(countingStorage.counts.searchFilters == initialCounts.searchFilters + 1)
        #expect(panelController.panelView.items.map(\.id) == [item.id])
        #expect(
            panelController.panelView.snapshotApplicationCount
                == initialSnapshotApplications
        )
    }

    @Test func showInLoadsColdDestinationAtMostOnce() async throws {
        let storage = try makeStorage()
        let item = makeItem("pinned result", timestamp: 1)
        try storage.insert(item)
        let pinboard = try storage.createPinboard(
            name: "Destination",
            colorIndex: 0,
            containing: [item.id]
        )
        let countingStorage = CountingStorage(base: storage)
        let panelController = PanelWindowController()
        let appDelegate = AppDelegate(
            storage: countingStorage,
            panelController: panelController
        )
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

        #expect(countingStorage.counts.pinboardItems == 1)
        #expect(panelController.panelView.collectionSelection == .pinboard(pinboard.id))
        #expect(panelController.panelView.items.map(\.id) == [item.id])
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
        let countingStorage = CountingStorage(
            base: storage,
            afterSearchFilterRead: { catalogReads.didReadCatalog() }
        )
        let panelController = PanelWindowController()
        let appDelegate = AppDelegate(
            storage: countingStorage,
            panelController: panelController
        )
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
        for _ in 0..<10 {
            await Task.yield()
        }
        #expect(appDelegate.searchFilterOptionsForTesting.sourceApps.isEmpty)

        catalogReads.releaseSecond.signal()
        await appDelegate.waitForSearchRefresh()
        #expect(
            Set(appDelegate.searchFilterOptionsForTesting.sourceApps.map(\.bundleID))
                == ["com.example.original", "com.example.newer"]
        )
    }

    @Test func fiftyWarmAndSearchCyclesRemainCachedAndBounded() async throws {
        let storage = try makeStorage()
        for index in 0..<200 {
            try storage.insert(makeItem("stress \(index)", timestamp: TimeInterval(index)))
        }
        let countingStorage = CountingStorage(base: storage)
        let panelController = PanelWindowController()
        let appDelegate = AppDelegate(
            storage: countingStorage,
            panelController: panelController
        )
        defer { panelController.dismissPanel() }
        let clock = ContinuousClock()

        appDelegate.showPanel(nil)
        await appDelegate.waitForPanelRefresh()
        let coldCounts = countingStorage.counts
        var warmDurations: [Duration] = []
        for _ in 0..<50 {
            panelController.dismissPanel()
            try? await Task.sleep(for: .milliseconds(20))
            let start = clock.now
            appDelegate.showPanel(nil)
            await appDelegate.waitForPanelRefresh()
            try? await Task.sleep(for: .milliseconds(20))
            warmDurations.append(start.duration(to: clock.now))
        }
        #expect(countingStorage.counts == coldCounts)

        var stableHierarchyCount: Int?
        var searchDurations: [Duration] = []
        for _ in 0..<50 {
            let start = clock.now
            panelController.panelView.beginSearch(initialText: nil)
            await appDelegate.waitForSearchRefresh()
            appDelegate.clipboardPanelView(
                panelController.panelView,
                didEndSearchSelecting: nil
            )
            await appDelegate.waitForPanelRefresh()
            searchDurations.append(start.duration(to: clock.now))
            if stableHierarchyCount == nil {
                stableHierarchyCount = descendantCount(of: panelController.panelView)
            }
        }
        let finalStableHierarchyCount = try #require(stableHierarchyCount)

        #expect(countingStorage.counts.history == coldCounts.history)
        #expect(countingStorage.counts.pinboards == coldCounts.pinboards)
        #expect(countingStorage.counts.pinboardItems == coldCounts.pinboardItems)
        #expect(countingStorage.counts.search == coldCounts.search + 1)
        #expect(countingStorage.counts.searchFilters == coldCounts.searchFilters + 1)
        #expect(panelController.panelView.representedCardCount < panelController.panelView.items.count)
        #expect(descendantCount(of: panelController.panelView) == finalStableHierarchyCount)
        #expect(averageLastFive(warmDurations) <= averageFirstFive(warmDurations) * 3 + .milliseconds(20))
        #expect(averageLastFive(searchDurations) <= averageFirstFive(searchDurations) * 3 + .milliseconds(20))
    }

    private func descendantCount(of view: NSView) -> Int {
        view.subviews.count + view.subviews.reduce(0) {
            $0 + descendantCount(of: $1)
        }
    }

    private func averageFirstFive(_ durations: [Duration]) -> Duration {
        durations.prefix(5).reduce(.zero, +) / 5
    }

    private func averageLastFive(_ durations: [Duration]) -> Duration {
        durations.suffix(5).reduce(.zero, +) / 5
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
