import AppKit
import OpenPasteCore
import Testing

@testable import OpenPaste

@MainActor
struct ClipboardPanelViewTests {
    @Test func escapeRequestsPanelDismissal() throws {
        let view = makeView()
        let delegate = ClipboardPanelDelegateSpy()
        view.delegate = delegate

        view.keyDown(with: try #require(keyEvent(keyCode: 53, characters: "\u{1B}")))

        #expect(delegate.didRequestDismiss)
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

    @Test func arrowNavigationWrapsAroundCarousel() {
        let view = makeView()
        let items = makeItems(count: 3)
        update(view, items: items)

        view.select(itemID: items[2].id)
        view.moveSelection(1)
        #expect(view.focusedItem?.id == items[0].id)

        view.moveSelection(-1)
        #expect(view.focusedItem?.id == items[2].id)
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

    @Test func refreshingCarouselKeepsOneArrangedCardPerItem() {
        let view = makeView()
        update(view, items: makeItems(count: 4))
        update(view, items: makeItems(count: 2))

        #expect(carouselStack(in: view)?.arrangedSubviews.count == 2)
    }

    @Test func carouselCardFramesDoNotOverlapAfterLayout() {
        let view = makeView()
        update(view, items: makeItems(count: 4))
        view.layoutSubtreeIfNeeded()

        let frames = carouselStack(in: view)?.arrangedSubviews.map(\.frame) ?? []
        #expect(frames.count == 4)
        #expect(zip(frames, frames.dropFirst()).allSatisfy { previous, next in
            previous.maxX <= next.minX
        })
    }

    @Test func emptyCollectionMessageDistinguishesHistoryAndPinboard() {
        let view = makeView()
        update(view, items: [])
        #expect(view.subviews.compactMap { $0 as? NSTextField }.contains(where: { $0.stringValue == "History is empty" && !$0.isHidden }))

        let board = Pinboard(name: "Empty", colorIndex: 0, sortOrder: 0)
        view.update(historyItems: [], pinboards: [board], selection: .pinboard(board.id), displayedItems: [])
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
        let cards = try #require(carouselStack(in: view)?.arrangedSubviews.compactMap { $0 as? ClipboardCardView })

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
            historyItems: items,
            pinboards: [board],
            selection: .history,
            displayedItems: items
        )
        let cards = try #require(carouselStack(in: view)?.arrangedSubviews.compactMap { $0 as? ClipboardCardView })

        let menu = try #require(view.clipboardCardViewMenu(cards[1]))

        #expect(view.selectedItemIDs == [items[1].id])
        #expect(delegate.activatedItemIDs.isEmpty)
        #expect(menu.items.map(\.title) == ["Pin", "Unpin"])
        let savedItem = menu.items.first?.submenu?.items.first(where: { $0.title == board.name })
        #expect(savedItem?.isEnabled == false)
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
            historyItems: [item],
            pinboards: [board],
            selection: .pinboard(board.id),
            displayedItems: [item]
        )
        view.update(
            historyItems: [item],
            pinboards: [board],
            selection: .pinboard(board.id),
            displayedItems: []
        )

        #expect(view.collectionSelection == .pinboard(board.id))
    }




    private func makeView() -> ClipboardPanelView {
        ClipboardPanelView(frame: NSRect(x: 0, y: 0, width: 800, height: 250))
    }

    private func update(_ view: ClipboardPanelView, items: [ClipboardItem]) {
        view.update(historyItems: items, pinboards: [], selection: .history, displayedItems: items)
    }

    private func carouselStack(in view: ClipboardPanelView) -> NSStackView? {
        view.subviews
            .compactMap { $0 as? NSScrollView }
            .first?.documentView?.subviews
            .compactMap { $0 as? NSStackView }
            .first
    }

    private func descendantViews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendantViews)
    }

    private func keyEvent(
        keyCode: UInt16,
        characters: String,
        modifiers: NSEvent.ModifierFlags = []
    ) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        )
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
    @Test func centersClipboardPinboardsAndAddButtonAsOneGroup() throws {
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
        let addButton = try #require(
            barControlsStack(in: bar)?.arrangedSubviews.compactMap { $0 as? NSButton }.first
        )
        let clipboardTab = try #require(clipboardSelectionTab(in: bar))
        let boardTab = try #require(
            tabsView.documentView?.subviews
                .compactMap { $0 as? NSStackView }
                .first?.arrangedSubviews.first
        )
        let groupStart = clipboardTab.convert(clipboardTab.bounds, to: bar).minX
        let groupEnd = addButton.convert(addButton.bounds, to: bar).maxX
        let groupCenter = (groupStart + groupEnd) / 2

        #expect(tabsView.frame.width > 0)
        #expect(abs(groupCenter - bar.bounds.midX) <= 0.5)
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
        #expect(bar.hitTest(clipboardPoint) === clipboardTab)
        #expect(bar.hitTest(boardPoint) === boardTab)
        #expect(bar.hitTest(addPoint) === addButton)
    }


}

@MainActor
private final class ClipboardPanelDelegateSpy: ClipboardPanelViewDelegate {
    var didRequestDismiss = false
    var activatedItemIDs: [UUID] = []
    var collectionCycleOffsets: [Int] = []

    func clipboardPanelView(_ view: ClipboardPanelView, didFocus item: ClipboardItem) {}

    func clipboardPanelView(_ view: ClipboardPanelView, didActivate item: ClipboardItem) {
        activatedItemIDs.append(item.id)
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didRequestPlainTextFor item: ClipboardItem) {}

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
