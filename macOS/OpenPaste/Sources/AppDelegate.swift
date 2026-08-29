import AppKit
import OpenPasteCore

private struct CachedSearchResult {
    let request: ClipboardSearchRequest
    let revision: UInt64
    let results: [ClipboardSearchResult]
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panelController: PanelWindowController?
    private var statusBarItem: NSStatusItem?
    private var statusBarMenu: NSMenu?
    private var pipeline: CapturePipeline?
    private var observer: PasteboardObserving?
    private var clipboardLibrary: ClipboardLibraryService?
    private var collectionSelection = ClipboardCollectionSelection.history
    private var pasteTargetApplication: NSRunningApplication?
    private let pasteService = PasteService()
    private var searchSession: ClipboardSearchSession?
    private var isSearchActive = false
    private var preSearchCollection = ClipboardCollectionSelection.history
    private var preSearchFocusedItemID: UUID?
    private var currentSearchRequest = ClipboardSearchRequest()
    private var currentSearchResults: [ClipboardSearchResult] = []
    private var searchFilterOptions = ClipboardSearchFilterOptions()
    private var didLogSearchFilterOptionsError = false
    private var didPresentPanel = false
    private var searchControlsReadyInterval: PanelPerformanceInterval?
    private var searchFirstResultsInterval: PanelPerformanceInterval?
    private var panelRefreshTask: Task<Void, Never>?
    private var panelRefreshGeneration: UInt64 = 0
    private var panelReadyInterval: PanelPerformanceInterval?
    private var collectionSwitchInterval: PanelPerformanceInterval?
    private var renderedSnapshotRevision: UInt64?
    private var renderedSnapshotSelection: ClipboardCollectionSelection?
    private var searchCatalogTask: Task<Void, Never>?
    private var searchCatalogGeneration: UInt64 = 0
    private var searchFilterOptionsRevision: UInt64?
    private var cachedSearchResult: CachedSearchResult?
    var searchFilterOptionsForTesting: ClipboardSearchFilterOptions {
        searchFilterOptions
    }

    init(
        storage: StorageServicing,
        panelController: PanelWindowController? = nil
    ) {
        super.init()
        self.panelController = panelController
        panelController?.panelView.delegate = self
        panelController?.onPanelDidRequestDismiss = { [weak self] in self?.dismissPanel() }
        let clipboardLibrary = ClipboardLibraryService(storage: storage)
        self.clipboardLibrary = clipboardLibrary
        let searchSession = ClipboardSearchSession { request in
            try await clipboardLibrary.search(request)
        }
        searchSession.onResults = { [weak self] request, revision, results in
            self?.applySearchResults(results, for: request, revision: revision)
        }
        searchSession.onError = { [weak self] request, revision, error in
            self?.applySearchError(error, for: request, revision: revision)
        }
        self.searchSession = searchSession

        var exclusions = AppExclusionList()
        exclusions.add("com.apple.Passwords")
        pipeline = CapturePipeline(
            captureService: SystemCaptureServiceAdapter.makeService(
                deviceID: Host.current().localizedName ?? "unknown"
            ),
            exclusions: exclusions,
            storage: storage
        )
        let pipeline = self.pipeline
        Task { [weak self] in
            await pipeline?.setInsertHandler {
                Task { @MainActor in self?.handleLibraryInvalidation(.history) }
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if panelController == nil {
            panelController = PanelWindowController()
        }
        panelController?.panelView.delegate = self
        panelController?.onPanelDidRequestDismiss = { [weak self] in self?.dismissPanel() }
        setupStatusBarItem()
        setupMainMenu()
        registerHotKeys()
        startCaptureObserver()
        showPanel(nil)
    }

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = buildStatusBarMenu()
        item.button?.image = Self.activeStatusIcon
        item.button?.target = self
        item.button?.action = #selector(handleStatusBarItemClick(_:))
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        statusBarMenu = menu
        statusBarItem = item
    }

    private func buildStatusBarMenu() -> NSMenu {
        let menu = NSMenu()
        let togglePanel = NSMenuItem(
            title: "Show Clipboard Panel",
            action: #selector(togglePanel(_:)),
            keyEquivalent: "v"
        )
        togglePanel.keyEquivalentModifierMask = [.command, .shift]
        togglePanel.target = self
        menu.addItem(togglePanel)

        let togglePause = NSMenuItem(
            title: "Resume Capture",
            action: #selector(toggleCapture(_:)),
            keyEquivalent: "p"
        )
        togglePause.keyEquivalentModifierMask = [.command, .shift]
        togglePause.target = self
        menu.addItem(togglePause)

        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(
                title: "Quit OpenPaste",
                action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"
            )
        )
        return menu
    }
    @objc private func handleStatusBarItemClick(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseDown {
            statusBarMenu?.popUp(
                positioning: nil,
                at: NSPoint(x: sender.bounds.minX, y: sender.bounds.maxY),
                in: sender
            )
            return
        }
        togglePanel(sender)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let applicationMenu = NSMenu(title: "OpenPaste")
        let hidePanel = NSMenuItem(
            title: "Toggle Clipboard Panel",
            action: #selector(togglePanel(_:)),
            keyEquivalent: "v"
        )
        hidePanel.keyEquivalentModifierMask = [.command, .shift]
        hidePanel.target = self
        applicationMenu.addItem(hidePanel)

        let pause = NSMenuItem(
            title: "Toggle Capture",
            action: #selector(toggleCapture(_:)),
            keyEquivalent: "p"
        )
        pause.keyEquivalentModifierMask = [.command, .shift]
        pause.target = self
        applicationMenu.addItem(pause)

        applicationMenu.addItem(.separator())
        applicationMenu.addItem(
            NSMenuItem(
                title: "Quit OpenPaste",
                action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"
            )
        )
        let applicationItem = NSMenuItem()
        applicationItem.submenu = applicationMenu
        mainMenu.addItem(applicationItem)
        NSApp.mainMenu = mainMenu
    }

    private func registerHotKeys() {
        HotKeyCenter.shared.register(
            keyCode: 35,
            modifiers: NSEvent.ModifierFlags([.command, .shift])
        ) { [weak self] in
            Task { @MainActor in self?.toggleCapture(nil) }
        }
        HotKeyCenter.shared.register(
            keyCode: 9,
            modifiers: NSEvent.ModifierFlags([.command, .shift])
        ) { [weak self] in
            Task { @MainActor in self?.togglePanel(nil) }
        }
    }

    private func startCaptureObserver() {
        guard let pipeline else { return }
        let observer = PasteboardObserver(interval: 0.5) { [weak pipeline] in
            guard let pipeline else { return }
            Task { await pipeline.processPasteboardChange() }
        }
        observer.start()
        self.observer = observer
    }

    @objc private func toggleCapture(_ sender: Any?) {
        guard let pipeline else { return }
        Task { @MainActor in
            let paused = await pipeline.togglePaused()
            refreshStatus(forPaused: paused)
        }
    }

    @objc private func togglePanel(_ sender: Any?) {
        if panelController?.window?.isVisible == true {
            dismissPanel()
        } else {
            showPanel(nil)
        }
    }

    private func dismissPanel() {
        cancelPanelRefresh()
        panelController?.dismissPanel()
    }

    func showPanel(_ sender: Any?) {
        if let frontmostApplication = NSWorkspace.shared.frontmostApplication,
           frontmostApplication.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            pasteTargetApplication = frontmostApplication
        }
        let cacheHit = clipboardLibrary?.cachedSnapshot(for: collectionSelection) != nil
        panelReadyInterval = PanelPerformance.begin(
            .panelReady,
            cold: !didPresentPanel,
            itemCount: panelController?.panelView.items.count ?? 0,
            cacheHit: cacheHit,
            representedCardCount: panelController?.panelView.representedCardCount ?? 0
        )
        _ = renderCachedPanelSnapshot(for: collectionSelection)
        panelController?.showPanel()
        if cacheHit {
            finishPanelTransitionIntervals(cacheHit: true)
        }
        refreshPanelSnapshotIfNeeded(for: collectionSelection)
        didPresentPanel = true
    }

    @discardableResult
    private func renderCachedPanelSnapshot(
        for selection: ClipboardCollectionSelection
    ) -> Bool {
        guard !isSearchActive, let clipboardLibrary else { return false }
        guard let snapshot = clipboardLibrary.cachedSnapshot(for: selection) else {
            panelController?.panelView.showLoading(
                pinboards: clipboardLibrary.pinboards,
                selection: selection
            )
            renderedSnapshotSelection = nil
            renderedSnapshotRevision = nil
            return false
        }
        applyPanelSnapshot(snapshot, cacheHit: true)
        return true
    }

    private func refreshPanelSnapshotIfNeeded(
        for selection: ClipboardCollectionSelection
    ) {
        guard !isSearchActive, let clipboardLibrary else { return }
        cancelPanelRefresh()
        panelRefreshGeneration += 1
        let generation = panelRefreshGeneration
        panelRefreshTask = Task { [weak self, clipboardLibrary] in
            await Task.yield()
            guard !Task.isCancelled else { return }
            do {
                let snapshot = try await clipboardLibrary.refreshSnapshot(for: selection)
                try Task.checkCancellation()
                guard let self,
                      generation == panelRefreshGeneration,
                      collectionSelection == selection,
                      snapshot.selection == selection,
                      snapshot.revision == clipboardLibrary.revision,
                      !isSearchActive else { return }
                applyPanelSnapshot(snapshot, cacheHit: false)
                if generation == panelRefreshGeneration {
                    panelRefreshTask = nil
                }
            } catch is CancellationError {
                return
            } catch ClipboardLibraryRefreshError.stale {
                return
            } catch {
                guard let self,
                      generation == panelRefreshGeneration,
                      collectionSelection == selection,
                      !isSearchActive else { return }
                NSLog("OpenPaste clipboard collection load failed: \(error.localizedDescription)")
                if clipboardLibrary.cachedSnapshot(for: selection) == nil {
                    panelController?.panelView.showUnavailable(
                        pinboards: clipboardLibrary.pinboards,
                        selection: selection
                    )
                    finishPanelTransitionIntervals(cacheHit: false)
                }
                panelRefreshTask = nil
            }
        }
    }
    func waitForPanelRefresh() async {
        await panelRefreshTask?.value
    }

    private func applyPanelSnapshot(
        _ snapshot: ClipboardLibrarySnapshot,
        cacheHit: Bool
    ) {
        if case .pinboard(let pinboardID) = snapshot.selection,
           !snapshot.pinboards.contains(where: { $0.id == pinboardID }) {
            collectionSelection = .history
            renderedSnapshotSelection = nil
            _ = renderCachedPanelSnapshot(for: .history)
            refreshPanelSnapshotIfNeeded(for: .history)
            return
        }
        if renderedSnapshotSelection != snapshot.selection
            || renderedSnapshotRevision != snapshot.revision
            || panelController?.panelView.contentState != .content {
            panelController?.panelView.update(
                pinboards: snapshot.pinboards,
                selection: snapshot.selection,
                displayedItems: snapshot.displayedItems,
                changedItemIDs: snapshot.changedItemIDs
            )
            panelController?.maintainFullWidth()
            renderedSnapshotSelection = snapshot.selection
            renderedSnapshotRevision = snapshot.revision
        }
        finishPanelTransitionIntervals(cacheHit: cacheHit)
    }

    private func finishPanelTransitionIntervals(cacheHit: Bool) {
        let panelView = panelController?.panelView
        if let interval = panelReadyInterval {
            PanelPerformance.end(
                interval,
                itemCount: panelView?.items.count ?? 0,
                cacheHit: cacheHit,
                representedCardCount: panelView?.representedCardCount ?? 0
            )
            panelReadyInterval = nil
        }
        if let interval = collectionSwitchInterval {
            PanelPerformance.end(
                interval,
                itemCount: panelView?.items.count ?? 0,
                cacheHit: cacheHit,
                representedCardCount: panelView?.representedCardCount ?? 0
            )
            collectionSwitchInterval = nil
        }
    }

    private func cancelPanelRefresh() {
        panelRefreshGeneration += 1
        panelRefreshTask?.cancel()
        panelRefreshTask = nil
    }

    func handleLibraryInvalidation(_ invalidation: ClipboardLibraryInvalidation) {
        guard let clipboardLibrary else { return }
        clipboardLibrary.invalidate(invalidation)
        guard panelController?.window?.isVisible == true else { return }
        if isSearchActive {
            refreshActiveSearchCatalogAndResults()
        } else {
            refreshPanelSnapshotIfNeeded(for: collectionSelection)
        }
    }

    private func refreshVisiblePanelAfterMutation() {
        guard panelController?.window?.isVisible == true else { return }
        if isSearchActive {
            refreshActiveSearchCatalogAndResults()
        } else {
            _ = renderCachedPanelSnapshot(for: collectionSelection)
            refreshPanelSnapshotIfNeeded(for: collectionSelection)
        }
    }

    private func refreshActiveSearchCatalogAndResults(
        mode: ClipboardSearchSession.SubmissionMode = .forced
    ) {
        guard isSearchActive, let clipboardLibrary else { return }
        let revision = clipboardLibrary.revision
        panelController?.panelView.updateSearchControls(
            filterOptions: searchFilterOptions,
            pinboards: clipboardLibrary.pinboards,
            request: currentSearchRequest
        )
        finishSearchControlsReady(
            cacheHit: searchFilterOptionsRevision == revision
        )
        submitCurrentSearch(mode: mode)

        searchCatalogGeneration += 1
        let generation = searchCatalogGeneration
        searchCatalogTask?.cancel()
        guard searchFilterOptionsRevision != revision else { return }
        searchCatalogTask = Task { [weak self, clipboardLibrary] in
            do {
                let options = try await clipboardLibrary.fetchSearchFilterOptions()
                try Task.checkCancellation()
                guard let self,
                      isSearchActive,
                      generation == searchCatalogGeneration,
                      revision == clipboardLibrary.revision else { return }
                didLogSearchFilterOptionsError = false
                searchFilterOptions = options
                searchFilterOptionsRevision = revision
                let requestBeforeReconciliation = currentSearchRequest
                reconcileSearchFilters(
                    with: options,
                    pinboards: clipboardLibrary.pinboards
                )
                panelController?.panelView.updateSearchControls(
                    filterOptions: options,
                    pinboards: clipboardLibrary.pinboards,
                    request: currentSearchRequest
                )
                if requestBeforeReconciliation != currentSearchRequest {
                    submitCurrentSearch(mode: .forced)
                }
                searchCatalogTask = nil
            } catch is CancellationError {
                return
            } catch {
                guard let self,
                      isSearchActive,
                      generation == searchCatalogGeneration else { return }
                if !didLogSearchFilterOptionsError {
                    NSLog("OpenPaste search filter options load failed: \(error.localizedDescription)")
                    didLogSearchFilterOptionsError = true
                }
                searchCatalogTask = nil
            }
        }
    }

    private func reconcileSearchFilters(
        with options: ClipboardSearchFilterOptions,
        pinboards: [Pinboard]
    ) {
        let validAppIDs = Set(options.sourceApps.map(\.bundleID))
        let validDeviceIDs = Set(options.deviceIDs)
        let validPinboardIDs = Set(pinboards.map(\.id))
        currentSearchRequest.filters.sourceAppBundleIDs.formIntersection(validAppIDs)
        currentSearchRequest.filters.deviceIDs.formIntersection(validDeviceIDs)
        currentSearchRequest.filters.pinboardIDs.formIntersection(validPinboardIDs)
    }

    private func submitCurrentSearch(mode: ClipboardSearchSession.SubmissionMode) {
        guard let revision = clipboardLibrary?.revision else { return }
        if mode != .forced,
           let cachedSearchResult,
           cachedSearchResult.request == currentSearchRequest,
           cachedSearchResult.revision == revision {
            applySearchResults(
                cachedSearchResult.results,
                for: currentSearchRequest,
                revision: revision,
                cacheHit: true
            )
            return
        }
        searchSession?.submit(
            currentSearchRequest,
            revision: revision,
            mode: mode
        )
    }

    private func finishSearchControlsReady(cacheHit: Bool) {
        guard let interval = searchControlsReadyInterval else { return }
        let panelView = panelController?.panelView
        PanelPerformance.end(
            interval,
            itemCount: currentSearchResults.count,
            cacheHit: cacheHit,
            representedCardCount: panelView?.representedCardCount ?? 0
        )
        searchControlsReadyInterval = nil
    }

    private func applySearchResults(
        _ results: [ClipboardSearchResult],
        for request: ClipboardSearchRequest,
        revision: UInt64,
        cacheHit: Bool = false
    ) {
        guard isSearchActive,
              request == currentSearchRequest,
              revision == clipboardLibrary?.revision else { return }
        currentSearchResults = results
        cachedSearchResult = CachedSearchResult(
            request: request,
            revision: revision,
            results: results
        )
        panelController?.panelView.updateSearchResults(results, request: request)
        if let interval = searchFirstResultsInterval {
            let panelView = panelController?.panelView
            PanelPerformance.end(
                interval,
                itemCount: results.count,
                cacheHit: cacheHit,
                representedCardCount: panelView?.representedCardCount ?? 0
            )
            searchFirstResultsInterval = nil
        }
    }

    private func applySearchError(
        _ error: any Error,
        for request: ClipboardSearchRequest,
        revision: UInt64
    ) {
        guard isSearchActive,
              request == currentSearchRequest,
              revision == clipboardLibrary?.revision,
              let clipboardLibrary else { return }
        NSLog("OpenPaste search failed: \(error.localizedDescription)")
        currentSearchResults = []
        panelController?.panelView.showSearchUnavailable(
            request: request,
            filterOptions: searchFilterOptions,
            pinboards: clipboardLibrary.pinboards
        )
        if let interval = searchFirstResultsInterval {
            PanelPerformance.end(
                interval,
                itemCount: 0,
                cacheHit: false,
                representedCardCount: 0
            )
            searchFirstResultsInterval = nil
        }
    }

    func waitForSearchRefresh() async {
        await searchCatalogTask?.value
        await searchSession?.waitForCompletion()
    }

    private func endSearch(
        selecting selection: ClipboardCollectionSelection?,
        reveal itemID: UUID? = nil
    ) {
        let searchExitInterval = PanelPerformance.begin(
            .searchExit,
            cold: false,
            cacheHit: clipboardLibrary?.cachedSnapshot(for: selection ?? preSearchCollection) != nil
        )
        let destination = selection ?? preSearchCollection
        let restoredFocusedID = selection == nil ? preSearchFocusedItemID : nil
        searchSession?.cancel()
        searchCatalogGeneration += 1
        searchCatalogTask?.cancel()
        searchCatalogTask = nil
        isSearchActive = false
        currentSearchResults = []
        panelController?.panelView.endSearch()
        collectionSelection = destination
        renderedSnapshotSelection = nil
        let cacheHit = renderCachedPanelSnapshot(for: destination)
        if clipboardLibrary?.requiresRefresh(for: destination) == true {
            refreshPanelSnapshotIfNeeded(for: destination)
        }
        if let itemID {
            panelController?.panelView.select(itemID: itemID)
        } else if let restoredFocusedID {
            panelController?.panelView.select(itemID: restoredFocusedID)
        }
        let panelView = panelController?.panelView
        PanelPerformance.end(
            searchExitInterval,
            itemCount: panelView?.items.count ?? 0,
            cacheHit: cacheHit,
            representedCardCount: panelView?.representedCardCount ?? 0
        )
    }

    private func showSearchItem(_ itemID: UUID, in location: ClipboardSearchLocation) {
        guard isSearchActive, let clipboardLibrary else { return }
        let destination: ClipboardCollectionSelection
        switch location {
        case .history:
            destination = .history
        case .pinboard(let pinboardID):
            destination = .pinboard(pinboardID)
        }
        if let snapshot = clipboardLibrary.cachedSnapshot(for: destination),
           !clipboardLibrary.requiresRefresh(for: destination),
           snapshot.displayedItems.contains(where: { $0.id == itemID }) {
            endSearch(selecting: destination, reveal: itemID)
            return
        }
        cancelPanelRefresh()
        panelRefreshGeneration += 1
        let generation = panelRefreshGeneration
        panelRefreshTask = Task { [weak self, clipboardLibrary] in
            do {
                let snapshot = try await clipboardLibrary.refreshSnapshot(for: destination)
                guard let self,
                      !Task.isCancelled,
                      generation == panelRefreshGeneration,
                      isSearchActive,
                      snapshot.revision == clipboardLibrary.revision,
                      snapshot.pinboards.contains(where: {
                          guard case .pinboard(let pinboardID) = destination else { return true }
                          return $0.id == pinboardID
                      }),
                      snapshot.displayedItems.contains(where: { $0.id == itemID }) else { return }
                endSearch(selecting: destination, reveal: itemID)
            } catch {
                guard let self, generation == panelRefreshGeneration else { return }
                NSLog("OpenPaste search destination load failed: \(error.localizedDescription)")
                refreshVisiblePanelAfterMutation()
            }
        }
    }

    func selectCollection(_ selection: ClipboardCollectionSelection) {
        collectionSwitchInterval = PanelPerformance.begin(
            .collectionSwitch,
            cold: clipboardLibrary?.cachedSnapshot(for: selection) == nil,
            cacheHit: false
        )
        collectionSelection = selection
        let cacheHit = renderCachedPanelSnapshot(for: selection)
        if cacheHit {
            finishPanelTransitionIntervals(cacheHit: true)
        }
        refreshPanelSnapshotIfNeeded(for: selection)
    }

    private func activate(item: ClipboardItem, asPlainText: Bool) {
        guard pasteService.requestAccessibilityPermission() else { return }
        let targetApplication = pasteTargetApplication
        let targetProcessID: pid_t?
        if let targetApplication, !targetApplication.isTerminated {
            targetProcessID = targetApplication.processIdentifier
        } else {
            targetProcessID = nil
        }

        Task {
            await pipeline?.suppressNextCapture()
            do {
                try pasteService.stage(item, asPlainText: asPlainText)
                try clipboardLibrary?.touch(item)
                cancelPanelRefresh()
                NSApp.hide(nil)
                if let targetApplication, targetProcessID != nil {
                    _ = targetApplication.activate()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [pasteService] in
                    pasteService.sendCommandV(toProcessID: targetProcessID)
                }
            } catch {
                await pipeline?.cancelSuppressedCapture()
                NSLog("OpenPaste paste failed: \(error.localizedDescription)")
            }
        }
    }

    private func refreshStatus(forPaused paused: Bool) {
        statusBarItem?.button?.image = paused ? Self.pausedStatusIcon : Self.activeStatusIcon
        if let pauseItem = statusBarMenu?.items.first(
            where: { $0.action == #selector(toggleCapture(_:)) }
        ) {
            pauseItem.title = paused ? "Resume Capture" : "Pause Capture"
        }
    }

    private static var activeStatusIcon: NSImage? {
        NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "OpenPaste capturing")
    }

    private static var pausedStatusIcon: NSImage? {
        NSImage(systemSymbolName: "pause.circle", accessibilityDescription: "OpenPaste paused")
    }
}

extension AppDelegate: ClipboardPanelViewDelegate {
    func clipboardPanelView(_ view: ClipboardPanelView, didFocus item: ClipboardItem) {}

    func clipboardPanelViewDidBeginSearch(_ view: ClipboardPanelView) {
        guard !isSearchActive else { return }
        isSearchActive = true
        preSearchCollection = collectionSelection
        preSearchFocusedItemID = view.focusedItemID
        currentSearchRequest = ClipboardSearchRequest()
        currentSearchResults = []
        searchControlsReadyInterval = PanelPerformance.begin(
            .searchControlsReady,
            cold: true,
            cacheHit: false
        )
        searchFirstResultsInterval = PanelPerformance.begin(
            .searchFirstResults,
            cold: true,
            cacheHit: false
        )
        cancelPanelRefresh()
        refreshActiveSearchCatalogAndResults(mode: .immediate)
    }

    func clipboardPanelView(
        _ view: ClipboardPanelView,
        didChangeSearch request: ClipboardSearchRequest
    ) {
        guard isSearchActive else { return }
        currentSearchRequest = request
        submitCurrentSearch(mode: .debounced)
    }

    func clipboardPanelView(
        _ view: ClipboardPanelView,
        didEndSearchSelecting collection: ClipboardCollectionSelection?
    ) {
        guard isSearchActive else { return }
        endSearch(selecting: collection)
    }

    func clipboardPanelView(
        _ view: ClipboardPanelView,
        didRequestShow itemID: UUID,
        in location: ClipboardSearchLocation
    ) {
        showSearchItem(itemID, in: location)
    }

    func clipboardPanelViewDidRequestDismiss(_ view: ClipboardPanelView) {
        dismissPanel()
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didActivate item: ClipboardItem) {
        activate(item: item, asPlainText: false)
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didRequestPlainTextFor item: ClipboardItem) {
        activate(item: item, asPlainText: true)
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didDeleteItems itemIDs: [UUID]) throws {
        try clipboardLibrary?.deleteItems(itemIDs)
        refreshVisiblePanelAfterMutation()
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didQuickSelect item: ClipboardItem) {
        activate(item: item, asPlainText: false)
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didCommitEdited item: ClipboardItem) throws {
        try clipboardLibrary?.update(item)
        refreshVisiblePanelAfterMutation()
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didSelect collection: ClipboardCollectionSelection) {
        selectCollection(collection)
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didRequestCollectionCycle offset: Int) {
        let collections: [ClipboardCollectionSelection] = [.history]
            + (clipboardLibrary?.pinboards.map { .pinboard($0.id) } ?? [])
        guard !collections.isEmpty else { return }
        let currentIndex = collections.firstIndex(of: collectionSelection) ?? 0
        let nextIndex = ((currentIndex + offset) % collections.count + collections.count) % collections.count
        selectCollection(collections[nextIndex])
    }

    func clipboardPanelView(
        _ view: ClipboardPanelView,
        perform action: ClipboardPanelPinboardAction
    ) throws -> Pinboard? {
        guard let clipboardLibrary else { return nil }
        let result: Pinboard?
        switch action {
        case .create(let name, let colorIndex, let itemIDs):
            let pinboard = try clipboardLibrary.createPinboard(
                name: name,
                colorIndex: colorIndex,
                containing: itemIDs
            )
            collectionSelection = .pinboard(pinboard.id)
            result = pinboard
        case .update(let id, let name, let colorIndex):
            try clipboardLibrary.updatePinboard(id: id, name: name, colorIndex: colorIndex)
            result = nil
        case .deletePinboard(let id):
            try clipboardLibrary.deletePinboardAndItems(id: id)
            collectionSelection = .history
            result = nil
        case .movePinboard(let id, let index):
            try clipboardLibrary.movePinboard(id: id, to: index)
            result = nil
        case .moveItems(let itemIDs, let pinboardID, let index):
            try clipboardLibrary.moveItems(itemIDs, toPinboard: pinboardID, at: index)
            result = nil
        case .unpinItems(let itemIDs):
            try clipboardLibrary.unpinItems(itemIDs)
            result = nil
        }
        refreshVisiblePanelAfterMutation()
        return result
    }
}
