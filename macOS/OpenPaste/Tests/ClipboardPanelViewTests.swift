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

    @Test func showingPanelUsesTranslucentRoundedVisualEffectShelf() {
        let controller = PanelWindowController()

        controller.showPanel()

        #expect(controller.window?.firstResponder === controller.panelView)
        #expect(controller.window != nil)
        #expect(NSScreen.main != nil)
        if let window = controller.window, let screen = NSScreen.main {
            #expect(abs(window.frame.width - screen.visibleFrame.width) < 0.5)
            #expect(abs(window.frame.minY - screen.visibleFrame.minY) < 0.5)
            #expect(abs(window.frame.height - 250) < 0.5)
            #expect(!window.isOpaque)
            #expect(window.backgroundColor == .clear)
            let effectView = window.contentView as? NSVisualEffectView
            #expect(effectView?.material == .hudWindow)
            #expect(effectView?.blendingMode == .behindWindow)
            #expect(effectView?.layer?.cornerRadius == 12)
        }
        controller.dismissPanel()
    }

    @Test func arrowNavigationWrapsAroundCarouselAndShowsFocus() throws {
        let controller = PanelWindowController()
        controller.showPanel()
        defer { controller.dismissPanel() }
        let view = controller.panelView
        let items = makeItems(count: 12)
        update(view, items: items)
        view.layoutCollectionViewForTesting()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))

        view.select(itemID: items[0].id)
        view.keyDown(with: try #require(keyEvent(keyCode: 123, characters: "")))
        view.layoutCollectionViewForTesting()

        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        #expect(view.focusedItem?.id == items.last?.id)
        let focusedCard = try #require(
            view.representedCardViewsForTesting.first { $0.item?.id == items.last?.id }
        )
        #expect(focusedCard.isSelected)

        view.keyDown(with: try #require(keyEvent(keyCode: 124, characters: "")))
        #expect(view.focusedItem?.id == items.first?.id)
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

    @Test func refreshingCarouselRepresentsOnlyVisibleCards() {
        let view = makeView()
        update(view, items: makeItems(count: 200))
        view.layoutCollectionViewForTesting()

        #expect(view.representedCardCount > 0)
        #expect(view.representedCardCount < 200)
    }

    @Test func representedCardFramesDoNotOverlapAfterLayout() {
        let view = makeView()
        update(view, items: makeItems(count: 8))
        view.layoutCollectionViewForTesting()

        let frames = view.representedCardViewsForTesting.map(\.frame)
        #expect(frames.count > 1)
        #expect(zip(frames, frames.dropFirst()).allSatisfy { previous, next in
            previous.maxX <= next.minX
        })
    }
    @Test func noOpSnapshotPreservesRepresentedCardsAndSkipsApplication() {
        let view = makeView()
        let items = makeItems(count: 4)
        update(view, items: items)
        view.layoutCollectionViewForTesting()
        let objectIDs = view.representedCardObjectIDsByItemIDForTesting
        let applicationCount = view.snapshotApplicationCount

        update(view, items: items)
        view.layoutCollectionViewForTesting()

        #expect(view.snapshotApplicationCount == applicationCount)
        #expect(view.representedCardObjectIDsByItemIDForTesting == objectIDs)
    }

    @Test func insertRemoveAndSameIdentifierEditPreservesRepresentedCards() throws {
        let view = makeView()
        var items = makeItems(count: 4)
        update(view, items: items)
        view.layoutCollectionViewForTesting()

        let inserted = makeItems(count: 1)[0]
        items.insert(inserted, at: 1)
        update(view, items: items)
        view.layoutCollectionViewForTesting()
        #expect(view.items.map(\.id) == items.map(\.id))

        items.remove(at: 1)
        update(view, items: items)
        view.layoutCollectionViewForTesting()
        #expect(view.items.map(\.id) == items.map(\.id))
        let generationsBeforeEdit = view.representedCardGenerationsByItemIDForTesting
        let objectIDsBeforeEdit = view.representedCardObjectIDsByItemIDForTesting

        let original = items[2]
        items[2] = ClipboardItem(
            id: original.id,
            contentType: .text,
            contentData: Data("edited".utf8),
            searchText: "edited",
            createdAt: original.createdAt,
            deviceID: original.deviceID
        )
        view.update(
            pinboards: [],
            selection: .history,
            displayedItems: items,
            changedItemIDs: [original.id]
        )
        view.layoutCollectionViewForTesting()

        #expect(
            view.representedCardGenerationsByItemIDForTesting[original.id]
                != generationsBeforeEdit[original.id]
        )
        #expect(
            view.representedCardObjectIDsByItemIDForTesting[original.id]
                == objectIDsBeforeEdit[original.id]
        )
        for item in items where item.id != original.id {
            #expect(
                view.representedCardGenerationsByItemIDForTesting[item.id]
                    == generationsBeforeEdit[item.id]
            )
        }
    }

    @Test func pinStateMutationUpdatesItemWithoutReconfiguringCard() throws {
        let view = makeView()
        var items = makeItems(count: 4)
        update(view, items: items)
        view.layoutCollectionViewForTesting()

        let itemID = items[1].id
        let generationsBeforePin = view.representedCardGenerationsByItemIDForTesting
        let objectIDsBeforePin = view.representedCardObjectIDsByItemIDForTesting
        let pinboardID = UUID()
        items[1].pinnedPinboardID = pinboardID

        view.update(
            pinboards: [],
            selection: .history,
            displayedItems: items,
            changedItemIDs: [itemID]
        )
        view.layoutCollectionViewForTesting()

        #expect(
            view.representedCardObjectIDsByItemIDForTesting[itemID]
                == objectIDsBeforePin[itemID]
        )
        #expect(
            view.representedCardGenerationsByItemIDForTesting[itemID]
                == generationsBeforePin[itemID]
        )
        let representedItem = try #require(
            view.representedCardViewsForTesting.first { $0.item?.id == itemID }?.item
        )
        #expect(representedItem.pinnedPinboardID == pinboardID)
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
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 250),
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
        let view = makeView()
        let delegate = ClipboardPanelDelegateSpy()
        view.delegate = delegate
        let item = makeItems(count: 1)[0]
        view.updateSearch(
            results: [ClipboardSearchResult(item: item, locations: [.history])],
            filterOptions: ClipboardSearchFilterOptions(),
            pinboards: [],
            request: ClipboardSearchRequest(query: "alpha")
        )

        #expect(view.performKeyEquivalent(with: try #require(keyEvent(
            keyCode: 3,
            characters: "f",
            modifiers: .command
        ))))
        #expect(view.performKeyEquivalent(with: try #require(keyEvent(
            keyCode: 5,
            characters: "g",
            modifiers: .command
        ))))
        #expect(delegate.showRequests.first?.0 == item.id)
        #expect(delegate.showRequests.first?.1 == .history)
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

    @Test func pinboardPaletteUsesDocumentedSystemColorOrder() {
        #expect(PinboardColorPalette.names == [
            "Red", "Orange", "Yellow", "Green", "Mint", "Teal",
            "Cyan", "Blue", "Indigo", "Purple", "Pink", "Brown",
        ])
    }
    @Test func pinboardTabHitTestingTargetsTabInsteadOfItsLabel() throws {
        let bar = PinboardBarView(frame: NSRect(x: 0, y: 0, width: 800, height: 44))
        let board = Pinboard(name: "Saved Board", colorIndex: 0, sortOrder: 0)
        bar.update(pinboards: [board], selection: .history)
        bar.layoutSubtreeIfNeeded()

        let tab = try #require(
            tabsScrollView(in: bar)?.documentView?.subviews
                .compactMap { $0 as? NSStackView }
                .first?.arrangedSubviews.first
        )
        tab.layoutSubtreeIfNeeded()
        let tabPoint = NSPoint(x: tab.bounds.midX, y: tab.bounds.midY)

        #expect(tab.hitTest(tabPoint) === tab)
    }
    @Test func pinboardTabMouseClickForwardsBoardSelection() throws {
        let bar = PinboardBarView(frame: NSRect(x: 0, y: 0, width: 800, height: 44))
        let board = Pinboard(name: "Saved Board", colorIndex: 0, sortOrder: 0)
        var selectedCollection: ClipboardCollectionSelection?
        bar.onSelectCollection = { selectedCollection = $0 }
        bar.update(pinboards: [board], selection: .history)
        bar.layoutSubtreeIfNeeded()

        let tab = try #require(
            tabsScrollView(in: bar)?.documentView?.subviews
                .compactMap { $0 as? NSStackView }
                .first?.arrangedSubviews.first
        )
        tab.layoutSubtreeIfNeeded()
        let clickPoint = NSPoint(x: tab.bounds.midX, y: tab.bounds.midY)
        let target = try #require(tab.hitTest(clickPoint))
        let mouseDown = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: clickPoint,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 1
            )
        )
        let mouseUp = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: clickPoint,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                eventNumber: 2,
                clickCount: 1,
                pressure: 0
            )
        )

        target.mouseDown(with: mouseDown)
        target.mouseUp(with: mouseUp)

        #expect(selectedCollection == .pinboard(board.id))
    }
    @Test func refreshingSelectedPinboardKeepsCollectionSelection() {
        let view = makeView()
        let board = Pinboard(name: "Saved Board", colorIndex: 0, sortOrder: 0)
        let item = makeItems(count: 1)[0]

        view.update(
            pinboards: [board],
            selection: .pinboard(board.id),
            displayedItems: [item]
        )
        view.update(
            pinboards: [board],
            selection: .pinboard(board.id),
            displayedItems: []
        )

        #expect(view.collectionSelection == .pinboard(board.id))
    }




    private func makeView() -> ClipboardPanelView {
        ClipboardPanelView(frame: NSRect(x: 0, y: 0, width: 1_200, height: 250))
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

    private func sendWindowMouseClick(to button: NSButton, in window: NSWindow) throws {
        let contentView = try #require(window.contentView)
        let pointInContentView = button.convert(
            NSPoint(x: button.bounds.midX, y: button.bounds.midY),
            to: contentView
        )
        #expect(contentView.hitTest(pointInContentView) === button)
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

        window.sendEvent(mouseDown)
        window.sendEvent(mouseUp)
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

    private func clipboardSelectionTab(in bar: PinboardBarView) -> NSView? {
        barControlsStack(in: bar)?.arrangedSubviews.first(where: {
            $0.accessibilityLabel() == "Clipboard"
        })
    }
    @Test func pinboardBarHitTestingRoutesPinboardClickToTab() throws {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 44))
        let bar = PinboardBarView(frame: .zero)
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bar.topAnchor.constraint(equalTo: container.topAnchor),
            bar.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        let board = Pinboard(name: "Saved Board", colorIndex: 0, sortOrder: 0)
        bar.update(pinboards: [board], selection: .history)
        container.layoutSubtreeIfNeeded()

        let tab = try #require(
            tabsScrollView(in: bar)?.documentView?.subviews
                .compactMap { $0 as? NSStackView }
                .first?.arrangedSubviews.first
        )
        tab.layoutSubtreeIfNeeded()
        let tabPoint = NSPoint(x: tab.bounds.midX, y: tab.bounds.midY)
        let barPoint = tab.convert(tabPoint, to: bar)

        #expect(bar.hitTest(barPoint) === tab)
    }
    @Test func clipboardTabKeepsNativeContentGapInsideMatchingPadding() throws {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 44))
        let bar = PinboardBarView(frame: .zero)
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bar.topAnchor.constraint(equalTo: container.topAnchor),
            bar.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        let board = Pinboard(name: "Saved Board", colorIndex: 0, sortOrder: 0)
        bar.update(pinboards: [board], selection: .pinboard(board.id))
        container.layoutSubtreeIfNeeded()

        let clipboardTab = try #require(clipboardSelectionTab(in: bar))
        let clipboardButton = try #require(
            clipboardTab.subviews.compactMap { $0 as? NSButton }.first
        )
        let buttonPoint = NSPoint(x: clipboardTab.bounds.midX, y: clipboardTab.bounds.midY)
        let barPoint = clipboardTab.convert(buttonPoint, to: bar)

        #expect(abs(clipboardButton.frame.minX - 10) < 0.5)
        #expect(abs(clipboardButton.frame.maxX - clipboardTab.bounds.width + 10) < 0.5)
        #expect(bar.hitTest(barPoint) === clipboardTab)
    }
    @Test func centersSearchClipboardPinboardsAndAddButtonAsOneGroup() throws {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 44))
        let bar = PinboardBarView(frame: .zero)
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bar.topAnchor.constraint(equalTo: container.topAnchor),
            bar.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        let boards = [
            Pinboard(name: "Useful Links", colorIndex: 0, sortOrder: 0),
            Pinboard(name: "Code Snippets", colorIndex: 7, sortOrder: 1),
        ]
        bar.update(pinboards: boards, selection: .history)
        container.layoutSubtreeIfNeeded()

        let tabsView = try #require(tabsScrollView(in: bar))
        let searchButton = try #require(
            barControlsStack(in: bar)?.arrangedSubviews.first(where: {
                $0.accessibilityLabel() == "Search Clipboard"
            }) as? NSButton
        )
        let addButton = try #require(
            barControlsStack(in: bar)?.arrangedSubviews.first(where: {
                $0.accessibilityLabel() == "Create Pinboard"
            }) as? NSButton
        )
        let clipboardTab = try #require(clipboardSelectionTab(in: bar))
        let boardTab = try #require(
            tabsView.documentView?.subviews
                .compactMap { $0 as? NSStackView }
                .first?.arrangedSubviews.first
        )
        let groupStart = searchButton.convert(searchButton.bounds, to: bar).minX
        let groupEnd = addButton.convert(addButton.bounds, to: bar).maxX
        let groupCenter = (groupStart + groupEnd) / 2

        #expect(tabsView.frame.width > 0)
        #expect(abs(groupCenter - bar.bounds.midX) <= 0.5)
        let searchPoint = searchButton.convert(
            NSPoint(x: searchButton.bounds.midX, y: searchButton.bounds.midY),
            to: bar
        )
        let clipboardPoint = clipboardTab.convert(
            NSPoint(x: clipboardTab.bounds.midX, y: clipboardTab.bounds.midY),
            to: bar
        )
        let boardPoint = boardTab.convert(
            NSPoint(x: boardTab.bounds.midX, y: boardTab.bounds.midY),
            to: bar
        )
        let addPoint = addButton.convert(
            NSPoint(x: addButton.bounds.midX, y: addButton.bounds.midY),
            to: bar
        )
        #expect(bar.hitTest(searchPoint) === searchButton)
        #expect(bar.hitTest(clipboardPoint) === clipboardTab)
        #expect(bar.hitTest(boardPoint) === boardTab)
        #expect(bar.hitTest(addPoint) === addButton)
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
