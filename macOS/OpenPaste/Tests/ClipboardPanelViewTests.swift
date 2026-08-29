import AppKit
import OpenPasteCore
import Testing

@testable import OpenPaste

@MainActor
struct ClipboardPanelViewTests {
    @Test func normalPanelEscapeAfterSearchRequestsDismissal() throws {
        let controller = PanelWindowController()
        let view = controller.panelView
        let delegate = ClipboardPanelDelegateSpy()
        view.delegate = delegate
        controller.showPanel()
        let window = try #require(controller.window)
        view.beginSearch(initialText: nil)
        view.endSearch()

        #expect(window.firstResponder === view)
        window.sendEvent(try #require(keyEvent(
            keyCode: 53,
            characters: "\u{1B}",
            windowNumber: window.windowNumber
        )))

        #expect(delegate.didRequestDismiss)
        controller.dismissPanel()
    }


    @Test func panelDismissesWhenItLosesKeyboardFocus() async throws {
        let controller = PanelWindowController()
        controller.showPanel()
        let window = try #require(controller.window)

        window.resignKey()
        await Task.yield()

        #expect(!window.isVisible)
    }

    @Test func arrowNavigationWrapsCarousel() throws {
        let view = makeView()
        let items = makeItems(count: 3)
        update(view, items: items)

        view.select(itemID: items[0].id)
        view.keyDown(with: try #require(keyEvent(keyCode: 123, characters: "")))
        #expect(view.focusedItemID == items.last?.id)

        view.keyDown(with: try #require(keyEvent(keyCode: 124, characters: "")))
        #expect(view.focusedItemID == items.first?.id)
    }

    @Test func shiftArrowExtendsAndCollapsesContiguousSelection() throws {
        let view = makeView()
        let items = makeItems(count: 3)
        update(view, items: items)

        view.keyDown(with: try #require(keyEvent(keyCode: 124, characters: "", modifiers: [.shift])))
        #expect(view.selectedItemIDs == [items[0].id, items[1].id])
        #expect(view.focusedItemID == items[1].id)

        view.keyDown(with: try #require(keyEvent(keyCode: 123, characters: "", modifiers: [.shift])))
        #expect(view.selectedItemIDs == [items[0].id])
        #expect(view.focusedItemID == items[0].id)
    }

    @Test func commandASelectsEveryDisplayedItemInVisibleOrder() throws {
        let view = makeView()
        let items = makeItems(count: 4)
        update(view, items: items)

        view.keyDown(with: try #require(keyEvent(keyCode: 0, characters: "a", modifiers: [.command])))

        #expect(view.selectedItemIDs == items.map(\.id))
        #expect(view.selectedItemsInVisibleOrder.map(\.id) == items.map(\.id))
    }

    @Test func commandArrowRequestsCollectionCycleBeforeItemNavigation() throws {
        let view = makeView()
        let delegate = ClipboardPanelDelegateSpy()
        view.delegate = delegate
        let items = makeItems(count: 2)
        update(view, items: items)

        view.keyDown(with: try #require(keyEvent(keyCode: 124, characters: "", modifiers: [.command])))

        #expect(delegate.collectionCycleOffsets == [1])
        #expect(view.focusedItemID == items[0].id)
    }






    @Test func reorderNormalizesInsertionAfterRemovingDraggedItems() {
        let view = makeView()
        let items = makeItems(count: 5)
        update(view, items: items)

        #expect(
            view.normalizedReorderInsertionIndex(
                moving: [items[1].id, items[2].id],
                proposedIndex: 5
            ) == 3
        )
        #expect(
            view.normalizedReorderInsertionIndex(
                moving: [items[1].id, items[2].id],
                proposedIndex: 1
            ) == 1
        )
    }

    @Test func emptyCollectionMessageDistinguishesHistoryAndPinboard() {
        let view = makeView()
        update(view, items: [])
        #expect(view.subviews.compactMap { $0 as? NSTextField }.contains(where: { $0.stringValue == "History is empty" && !$0.isHidden }))

        let board = Pinboard(name: "Empty", colorIndex: 0, sortOrder: 0)
        view.update(pinboards: [board], selection: .pinboard(board.id), displayedItems: [])
        #expect(view.subviews.compactMap { $0 as? NSTextField }.contains(where: { $0.stringValue == "Pinboard is empty" && !$0.isHidden }))
    }

    @Test func dragWriterPreservesExternalTextAndAddsInternalItemIdentity() {
        let item = makeItems(count: 1)[0]
        let writer = ClipboardPasteboardWriter(item: item)
        let types = writer.writableTypes(for: .general)

        #expect(types.contains(.string))
        #expect(types.contains(.openPasteClipboardItemID))
        #expect(writer.pasteboardPropertyList(forType: .openPasteClipboardItemID) as? String == item.id.uuidString)
    }

    @Test func shiftClickSelectsRangeWithoutActivationThenPlainClickPastes() throws {
        let view = makeView()
        let delegate = ClipboardPanelDelegateSpy()
        view.delegate = delegate
        let items = makeItems(count: 4)
        update(view, items: items)
        let cards = try #require(nonEmptyRepresentedCards(in: view))
        #expect(cards.count >= 4)
        guard cards.count >= 4 else { return }

        view.clipboardCardView(
            cards[2],
            didClickWith: try #require(keyEvent(keyCode: 0, characters: "", modifiers: [.shift]))
        )
        #expect(view.selectedItemIDs == [items[0].id, items[1].id, items[2].id])
        #expect(delegate.activatedItemIDs.isEmpty)

        view.clipboardCardView(
            cards[3],
            didClickWith: try #require(keyEvent(keyCode: 0, characters: ""))
        )
        #expect(view.selectedItemIDs == [items[3].id])
        #expect(delegate.activatedItemIDs == [items[3].id])
    }

    @Test func contextMenuSelectsWithoutActivationAndDisablesCurrentBoard() throws {
        let view = makeView()
        let delegate = ClipboardPanelDelegateSpy()
        view.delegate = delegate
        let board = Pinboard(name: "Saved", colorIndex: 7, sortOrder: 0)
        var items = makeItems(count: 2)
        items[1].pinnedPinboardID = board.id
        view.update(
            pinboards: [board],
            selection: .history,
            displayedItems: items
        )
        let cards = try #require(nonEmptyRepresentedCards(in: view))

        let menu = try #require(view.clipboardCardViewMenu(cards[1]))

        #expect(view.selectedItemIDs == [items[1].id])
        #expect(delegate.activatedItemIDs.isEmpty)
        #expect(menu.items.map(\.title) == ["Pin", "Unpin"])
        let savedItem = menu.items.first?.submenu?.items.first(where: { $0.title == board.name })
        #expect(savedItem?.isEnabled == false)
    }

    @Test func searchResultsSelectFirstAndShowEmptyAndErrorStates() {
        let view = makeView()
        let item = makeItems(count: 1)[0]
        let result = ClipboardSearchResult(item: item, locations: [.history])
        view.updateSearch(
            results: [result],
            filterOptions: ClipboardSearchFilterOptions(),
            pinboards: [],
            request: ClipboardSearchRequest(query: "car")
        )

        #expect(view.focusedItemID == item.id)
        #expect(view.selectedItemIDs == [item.id])

        view.updateSearch(
            results: [],
            filterOptions: ClipboardSearchFilterOptions(),
            pinboards: [],
            request: ClipboardSearchRequest(query: "missing")
        )
        #expect(descendantViews(of: view).compactMap { $0 as? NSTextField }.contains {
            $0.stringValue == "Nothing found" && !$0.isHidden
        })

        view.showSearchUnavailable(
            request: ClipboardSearchRequest(query: "retry"),
            filterOptions: ClipboardSearchFilterOptions(),
            pinboards: []
        )
        #expect(descendantViews(of: view).compactMap { $0 as? NSTextField }.contains {
            $0.stringValue == "Search unavailable" && !$0.isHidden
        })
    }

    @Test func typingBeginsSearchAndEscapeDismissesPanel() throws {
        let view = makeView()
        let delegate = ClipboardPanelDelegateSpy()
        view.delegate = delegate

        view.keyDown(with: try #require(keyEvent(keyCode: 0, characters: "a")))
        #expect(view.isSearching)
        #expect(delegate.beganSearchCount == 1)

        view.keyDown(with: try #require(keyEvent(keyCode: 53, characters: "\u{1B}")))

        #expect(delegate.didRequestDismiss)
        #expect(delegate.endedSearchSelections.isEmpty)
    }

    @Test func searchKeyboardFocusReturnAndShiftReturnDelegateExistingActivationPaths() throws {
        let view = makeView()
        let delegate = ClipboardPanelDelegateSpy()
        view.delegate = delegate
        let item = makeItems(count: 1)[0]
        view.updateSearch(
            results: [ClipboardSearchResult(item: item, locations: [.history])],
            filterOptions: ClipboardSearchFilterOptions(),
            pinboards: [],
            request: ClipboardSearchRequest(query: "car")
        )

        view.keyDown(with: try #require(keyEvent(keyCode: 36, characters: "\\r")))
        view.keyDown(with: try #require(keyEvent(keyCode: 36, characters: "\\r", modifiers: .shift)))

        #expect(delegate.activatedItemIDs == [item.id])
        #expect(delegate.plainTextItemIDs == [item.id])
    }

    @Test func searchContextMenuListsAllLocationsAndCommandGPrefersClipboard() throws {
        let view = makeView()
        let delegate = ClipboardPanelDelegateSpy()
        view.delegate = delegate
        let board = Pinboard(name: "Saved", colorIndex: 3, sortOrder: 0)
        var item = makeItems(count: 1)[0]
        item.pinnedPinboardID = board.id
        view.updateSearch(
            results: [ClipboardSearchResult(
                item: item,
                locations: [.history, .pinboard(board.id)]
            )],
            filterOptions: ClipboardSearchFilterOptions(),
            pinboards: [board],
            request: ClipboardSearchRequest(query: "car")
        )
        let card = try #require(nonEmptyRepresentedCards(in: view)?.first)

        let menu = try #require(view.clipboardCardViewMenu(card))
        #expect(menu.items.first?.title == "Show in")
        #expect(menu.items.first?.submenu?.items.map(\.title) == ["Show in Clipboard", "Saved"])

        view.keyDown(with: try #require(keyEvent(
            keyCode: 5,
            characters: "g",
            modifiers: .command
        )))
        #expect(delegate.showRequests.count == 1)
        #expect(delegate.showRequests.first?.0 == item.id)
        #expect(delegate.showRequests.first?.1 == .history)
    }

    @Test func searchRefreshPreservesQueryFieldEditorAndSelection() throws {
        let view = makeView()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 295),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        view.beginSearch(initialText: "alpha")
        view.focusSearchQuery()
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.setSelectedRange(NSRange(location: 2, length: 1))

        view.updateSearch(
            results: [ClipboardSearchResult(item: makeItems(count: 1)[0], locations: [.history])],
            filterOptions: ClipboardSearchFilterOptions(),
            pinboards: [],
            request: ClipboardSearchRequest(query: "alpha")
        )

        #expect(window.firstResponder === editor)
        #expect(editor.selectedRange() == NSRange(location: 2, length: 1))
        window.orderOut(nil)
    }
    @Test func searchAndCloseButtonsReceiveWindowMouseClicks() throws {
        let controller = PanelWindowController()
        let view = controller.panelView
        let delegate = ClipboardPanelDelegateSpy()
        view.delegate = delegate
        controller.showPanel()

        let window = try #require(controller.window)
        let contentView = try #require(window.contentView)
        contentView.layoutSubtreeIfNeeded()
        let searchButton = try #require(
            descendantViews(of: view)
                .compactMap { $0 as? NSButton }
                .first { $0.accessibilityLabel() == "Search Clipboard" }
        )

        try sendWindowMouseClick(to: searchButton, in: window)

        #expect(view.isSearching)
        #expect(delegate.beganSearchCount == 1)
        contentView.layoutSubtreeIfNeeded()
        let closeButton = try #require(
            descendantViews(of: view)
                .compactMap { $0 as? NSButton }
                .first { $0.accessibilityLabel() == "Close Search" }
        )

        try sendWindowMouseClick(to: closeButton, in: window)

        #expect(delegate.endedSearchSelections == [nil])
        controller.dismissPanel()
    }

    @Test func commandKeyEquivalentsWorkWhileQueryFieldEditorIsFirstResponder() throws {
        let controller = PanelWindowController()
        let view = controller.panelView
        let delegate = ClipboardPanelDelegateSpy()
        view.delegate = delegate
        let item = makeItems(count: 1)[0]
        update(view, items: [item])
        controller.showPanel()
        defer {
            view.endSearch()
            controller.dismissPanel()
        }
        let window = try #require(controller.window)
        let commandF = try #require(keyEvent(
            keyCode: 3,
            characters: "f",
            modifiers: .command,
            windowNumber: window.windowNumber
        ))

        window.sendEvent(commandF)
        #expect(view.isSearching)
        #expect(delegate.beganSearchCount == 1)

        view.updateSearch(
            results: [ClipboardSearchResult(item: item, locations: [.history])],
            filterOptions: ClipboardSearchFilterOptions(),
            pinboards: [],
            request: ClipboardSearchRequest(query: "alpha")
        )
        view.focusSearchQuery()
        #expect(window.firstResponder is NSTextView)

        #expect(view.performKeyEquivalent(with: try #require(keyEvent(
            keyCode: 5,
            characters: "g",
            modifiers: .command,
            windowNumber: window.windowNumber
        ))))
        #expect(delegate.showRequests.first?.0 == item.id)
        #expect(delegate.showRequests.first?.1 == .history)

        #expect(view.performKeyEquivalent(with: commandF))

        #expect(completeFilterPaletteIsVisible(excluding: window))
    }

    @Test func pinboardEditorShowsTwelveAccessibleSwatchesAndInlineDuplicateError() throws {
        let controller = PinboardEditorViewController(
            name: "Existing",
            colorIndex: 0,
            commitTitle: "Create"
        )
        controller.onCommit = { _, _ in throw SQLiteStorageError.duplicatePinboardName }
        let descendants = descendantViews(of: controller.view)
        let swatches = descendants.compactMap { $0 as? NSButton }.filter {
            $0.accessibilityLabel()?.contains("pinboard color") == true
        }
        #expect(swatches.count == 12)

        let createButton = try #require(
            descendants.compactMap { $0 as? NSButton }.first(where: { $0.title == "Create" })
        )
        createButton.performClick(nil)

        let duplicateLabel = descendants.compactMap { $0 as? NSTextField }.first {
            $0.stringValue == "A pinboard with this name already exists."
        }
        #expect(duplicateLabel?.isHidden == false)
    }

    @Test func pinboardTabMouseClickForwardsBoardSelection() throws {
        let controller = PanelWindowController()
        let view = controller.panelView
        let board = Pinboard(name: "Saved Board", colorIndex: 0, sortOrder: 0)
        view.update(
            pinboards: [board],
            selection: .history,
            displayedItems: []
        )
        let bar = try #require(view.subviews.compactMap { $0 as? PinboardBarView }.first)
        var selectedCollection: ClipboardCollectionSelection?
        bar.onSelectCollection = { selectedCollection = $0 }
        controller.showPanel()
        defer { controller.dismissPanel() }
        let window = try #require(controller.window)
        window.becomeKey()
        window.contentView?.layoutSubtreeIfNeeded()

        let tab = try #require(
            tabsScrollView(in: bar)?.documentView?.subviews
                .compactMap { $0 as? NSStackView }
                .first?.arrangedSubviews.first
        )
        tab.layoutSubtreeIfNeeded()

        try sendWindowMouseClick(to: tab, in: window)

        #expect(selectedCollection == .pinboard(board.id))
    }




    private func makeView() -> ClipboardPanelView {
        ClipboardPanelView(frame: NSRect(x: 0, y: 0, width: 1_200, height: 295))
    }

    private func update(_ view: ClipboardPanelView, items: [ClipboardItem]) {
        view.update(pinboards: [], selection: .history, displayedItems: items)
    }

    private func nonEmptyRepresentedCards(
        in view: ClipboardPanelView
    ) -> [ClipboardCardView]? {
        view.layoutCollectionViewForTesting()
        let cards = view.representedCardViewsForTesting
        return cards.isEmpty ? nil : cards
    }

    private func descendantViews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendantViews)
    }

    private func completeFilterPaletteIsVisible(excluding panelWindow: NSWindow) -> Bool {
        let candidateWindows = NSApp.windows + (panelWindow.childWindows ?? [])
        return candidateWindows.contains { window in
            guard window !== panelWindow, window.isVisible, let contentView = window.contentView else {
                return false
            }
            let descendants = descendantViews(of: contentView)
            let labels = descendants.compactMap { ($0 as? NSTextField)?.stringValue }
            let buttonTitles = descendants.compactMap { ($0 as? NSButton)?.title }
            return labels.contains("Type") && buttonTitles.contains("Text")
        }
    }

    private func keyEvent(
        keyCode: UInt16,
        characters: String,
        modifiers: NSEvent.ModifierFlags = [],
        windowNumber: Int = 0
    ) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        )
    }

    private func sendWindowMouseClick(to target: NSView, in window: NSWindow) throws {
        let contentView = try #require(window.contentView)
        let pointInContentView = target.convert(
            NSPoint(x: target.bounds.midX, y: target.bounds.midY),
            to: contentView
        )
        #expect(contentView.hitTest(pointInContentView) === target)
        let pointInWindow = contentView.convert(pointInContentView, to: nil)
        let mouseDown = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: pointInWindow,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ))
        let mouseUp = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: pointInWindow,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 0
        ))

        NSApp.sendEvent(mouseDown)
        NSApp.sendEvent(mouseUp)
    }

    private func makeItems(count: Int) -> [ClipboardItem] {
        (0..<count).map { index in
            ClipboardItem(
                contentType: .text,
                contentData: Data("carousel-\(index)".utf8),
                createdAt: Date(timeIntervalSince1970: TimeInterval(index)),
                deviceID: "test"
            )
        }
    }

    private func barControlsStack(in bar: PinboardBarView) -> NSStackView? {
        bar.subviews.compactMap { $0 as? NSStackView }.first
    }

    private func tabsScrollView(in bar: PinboardBarView) -> NSScrollView? {
        barControlsStack(in: bar)?.arrangedSubviews.compactMap { $0 as? NSScrollView }.first
    }



}

@MainActor
final class ClipboardPanelDelegateSpy: ClipboardPanelViewDelegate {
    var didRequestDismiss = false
    var activatedItemIDs: [UUID] = []
    var plainTextItemIDs: [UUID] = []
    var collectionCycleOffsets: [Int] = []
    var beganSearchCount = 0
    var searchRequests: [ClipboardSearchRequest] = []
    var endedSearchSelections: [ClipboardCollectionSelection?] = []
    var showRequests: [(UUID, ClipboardSearchLocation)] = []

    func clipboardPanelView(_ view: ClipboardPanelView, didFocus item: ClipboardItem) {}

    func clipboardPanelViewDidBeginSearch(_ view: ClipboardPanelView) {
        beganSearchCount += 1
    }

    func clipboardPanelView(
        _ view: ClipboardPanelView,
        didChangeSearch request: ClipboardSearchRequest
    ) {
        searchRequests.append(request)
    }

    func clipboardPanelView(
        _ view: ClipboardPanelView,
        didEndSearchSelecting collection: ClipboardCollectionSelection?
    ) {
        endedSearchSelections.append(collection)
    }

    func clipboardPanelView(
        _ view: ClipboardPanelView,
        didRequestShow itemID: UUID,
        in location: ClipboardSearchLocation
    ) {
        showRequests.append((itemID, location))
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didActivate item: ClipboardItem) {
        activatedItemIDs.append(item.id)
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didRequestPlainTextFor item: ClipboardItem) {
        plainTextItemIDs.append(item.id)
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didDeleteItems itemIDs: [UUID]) throws {}

    func clipboardPanelView(_ view: ClipboardPanelView, didQuickSelect item: ClipboardItem) {}


    func clipboardPanelView(_ view: ClipboardPanelView, didCommitEdited item: ClipboardItem) throws {}

    func clipboardPanelView(_ view: ClipboardPanelView, didSelect collection: ClipboardCollectionSelection) {}

    func clipboardPanelView(_ view: ClipboardPanelView, didRequestCollectionCycle offset: Int) {
        collectionCycleOffsets.append(offset)
    }

    func clipboardPanelView(
        _ view: ClipboardPanelView,
        perform action: ClipboardPanelPinboardAction
    ) throws -> Pinboard? {
        nil
    }

    func clipboardPanelViewDidRequestDismiss(_ view: ClipboardPanelView) {
        didRequestDismiss = true
    }
}
