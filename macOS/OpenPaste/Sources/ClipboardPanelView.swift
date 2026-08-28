import AppKit
import OpenPasteCore
import Quartz

enum ClipboardPanelPinboardAction {
    case create(name: String, colorIndex: Int, itemIDs: [UUID])
    case update(id: UUID, name: String, colorIndex: Int)
    case deletePinboard(id: UUID)
    case movePinboard(id: UUID, to: Int)
    case moveItems(itemIDs: [UUID], pinboardID: UUID, index: Int?)
    case unpinItems(itemIDs: [UUID])
}

@MainActor
protocol ClipboardPanelViewDelegate: AnyObject {
    func clipboardPanelView(_ view: ClipboardPanelView, didFocus item: ClipboardItem)
    func clipboardPanelView(_ view: ClipboardPanelView, didActivate item: ClipboardItem)
    func clipboardPanelView(_ view: ClipboardPanelView, didRequestPlainTextFor item: ClipboardItem)
    func clipboardPanelView(_ view: ClipboardPanelView, didDeleteItems itemIDs: [UUID]) throws
    func clipboardPanelView(_ view: ClipboardPanelView, didQuickSelect item: ClipboardItem)
    func clipboardPanelView(_ view: ClipboardPanelView, didCommitEdited item: ClipboardItem) throws
    func clipboardPanelView(_ view: ClipboardPanelView, didSelect collection: ClipboardCollectionSelection)
    func clipboardPanelView(_ view: ClipboardPanelView, didRequestCollectionCycle offset: Int)
    func clipboardPanelView(
        _ view: ClipboardPanelView,
        perform action: ClipboardPanelPinboardAction
    ) throws -> Pinboard?
    func clipboardPanelViewDidRequestDismiss(_ view: ClipboardPanelView)
}

@MainActor
final class ClipboardPanelView: NSView {
    weak var delegate: (any ClipboardPanelViewDelegate)?
    private(set) var items: [ClipboardItem] = []
    private(set) var pinboards: [Pinboard] = []
    private(set) var collectionSelection = ClipboardCollectionSelection.history
    private(set) var focusedItemID: UUID?
    private(set) var selectedItemIDs: [UUID] = []

    private let pinboardBar = PinboardBarView()
    private let stackView = NSStackView()
    private let documentView = ClipboardShelfDocumentView()
    private let scrollView = NSScrollView()
    private let emptyLabel = NSTextField(labelWithString: "History is empty")
    private var cardViews: [UUID: ClipboardCardView] = [:]
    private var selectionAnchorID: UUID?
    private var editor: TextCardEditor?
    private var pinboardPopover: NSPopover?
    private let cardWidth: CGFloat = 240
    private let cardHeight: CGFloat = 180
    private let horizontalPadding: CGFloat = 16
    private let verticalPadding: CGFloat = 10

    var focusedItem: ClipboardItem? {
        focusedItemID.flatMap { focusedID in items.first(where: { $0.id == focusedID }) }
    }

    var selectedItemsInVisibleOrder: [ClipboardItem] {
        let selectedIDs = Set(selectedItemIDs)
        return items.filter { selectedIDs.contains($0.id) }
    }

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) { nil }

    func update(
        historyItems: [ClipboardItem],
        pinboards: [Pinboard],
        selection: ClipboardCollectionSelection,
        displayedItems: [ClipboardItem]
    ) {
        let selectionChanged = collectionSelection != selection
        let previousFocusedID = focusedItemID
        let previousSelectedIDs = Set(selectedItemIDs)
        collectionSelection = selection
        self.pinboards = pinboards
        items = displayedItems
        pinboardBar.update(pinboards: pinboards, selection: selection)

        for view in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        cardViews.removeAll()
        for item in displayedItems {
            let card = ClipboardCardView(item: item)
            card.delegate = self
            card.translatesAutoresizingMaskIntoConstraints = false
            card.widthAnchor.constraint(equalToConstant: cardWidth).isActive = true
            card.heightAnchor.constraint(equalToConstant: cardHeight).isActive = true
            stackView.addArrangedSubview(card)
            cardViews[item.id] = card
            configureAccessibilityActions(for: card, item: item)
        }

        let visibleIDs = Set(displayedItems.map(\.id))
        selectedItemIDs = displayedItems.map(\.id).filter { previousSelectedIDs.contains($0) }
        focusedItemID = previousFocusedID.flatMap { visibleIDs.contains($0) ? $0 : nil }
        if focusedItemID == nil, let firstID = displayedItems.first?.id {
            focusedItemID = firstID
            selectedItemIDs = [firstID]
            selectionAnchorID = firstID
        } else if selectedItemIDs.isEmpty, let focusedItemID {
            selectedItemIDs = [focusedItemID]
        }
        if selectionChanged, let focusedItemID {
            selectionAnchorID = focusedItemID
        }

        emptyLabel.stringValue = selection == .history ? "History is empty" : "Pinboard is empty"
        emptyLabel.isHidden = !displayedItems.isEmpty
        scrollView.isHidden = displayedItems.isEmpty
        documentView.visibleItemIDs = displayedItems.map(\.id)
        documentView.isReorderingEnabled = {
            if case .pinboard = selection { return true }
            return false
        }()
        refreshSelection(scrollToLeading: selectionChanged)
    }

    override func layout() {
        super.layout()
        updateDocumentSize()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let barPoint = pinboardBar.convert(point, from: self)
        if pinboardBar.bounds.contains(barPoint) {
            return pinboardBar.hitTest(barPoint)
        }
        return super.hitTest(point)
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers.contains(.command), event.keyCode == 123 || event.keyCode == 124 {
            delegate?.clipboardPanelView(
                self,
                didRequestCollectionCycle: event.keyCode == 123 ? -1 : 1
            )
            return
        }
        if modifiers.contains([.command, .shift]), event.keyCode == 45 {
            presentCreatePinboard(containing: [], relativeTo: pinboardBar.creationAnchorView)
            return
        }
        if modifiers.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "a" {
            selectAllDisplayedItems()
            return
        }

        switch event.keyCode {
        case 53:
            delegate?.clipboardPanelViewDidRequestDismiss(self)
        case 123:
            moveFocus(-1, extendingSelection: modifiers.contains(.shift))
        case 124:
            moveFocus(1, extendingSelection: modifiers.contains(.shift))
        case 49:
            let ignoredModifiers: NSEvent.ModifierFlags = [.numericPad, .function]
            if modifiers.subtracting(ignoredModifiers).isEmpty {
                requestQuickLook()
            } else {
                super.keyDown(with: event)
            }
        case 51:
            requestDeletion()
        case 36:
            if modifiers.contains(.shift) {
                requestPlainText()
            } else {
                activateFocusedItem()
            }
        case 14 where modifiers.contains(.command):
            beginEditing()
        default:
            if modifiers.contains(.command),
               let character = event.charactersIgnoringModifiers,
               let number = Int(character),
               items.indices.contains(number - 1) {
                delegate?.clipboardPanelView(self, didQuickSelect: items[number - 1])
                return
            }
            super.keyDown(with: event)
        }
    }

    func moveSelection(_ offset: Int) {
        moveFocus(offset, extendingSelection: false)
    }

    func select(itemID: UUID) {
        guard items.contains(where: { $0.id == itemID }) else { return }
        focusedItemID = itemID
        selectionAnchorID = itemID
        selectedItemIDs = [itemID]
        refreshSelection(scrollToLeading: false)
    }

    func beginEditing() {
        guard let focusedItem,
              focusedItem.contentType == .text || focusedItem.contentType == .richText,
              let card = cardViews[focusedItem.id] else { return }
        editor?.removeFromSuperview()
        let cardFrame = card.convert(card.bounds, to: self)
        let textEditor = TextCardEditor(
            frame: cardFrame.insetBy(dx: -4, dy: -4),
            text: CardContentPresenter().displayTitle(for: focusedItem)
        )
        textEditor.onCancel = { [weak self] in
            guard let self else { return }
            self.editor?.removeFromSuperview()
            self.editor = nil
            self.window?.makeFirstResponder(self)
        }
        textEditor.onCommit = { [weak self] newText in
            guard let self, let focusedItem = self.focusedItem else { return }
            let updatedItem = ClipboardItem(
                id: focusedItem.id,
                contentType: .text,
                contentData: Data(newText.utf8),
                searchText: newText,
                sourceAppBundleID: focusedItem.sourceAppBundleID,
                sourceAppName: focusedItem.sourceAppName,
                createdAt: focusedItem.createdAt,
                deviceID: focusedItem.deviceID,
                pinnedPinboardID: focusedItem.pinnedPinboardID,
                metadata: focusedItem.metadata
            )
            do {
                try self.delegate?.clipboardPanelView(self, didCommitEdited: updatedItem)
                self.editor?.removeFromSuperview()
                self.editor = nil
                self.window?.makeFirstResponder(self)
            } catch {
                self.presentOperationError(
                    title: "Unable to Update Clipboard Item",
                    logPrefix: "OpenPaste clipboard item update failed:",
                    error: error
                )
            }
        }
        addSubview(textEditor)
        editor = textEditor
        window?.makeFirstResponder(textEditor)
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        pinboardBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pinboardBar)
        configurePinboardBar()

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = false
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        scrollView.documentView = documentView
        addSubview(scrollView)

        documentView.addSubview(stackView)
        stackView.orientation = .horizontal
        stackView.distribution = .fill
        stackView.spacing = 12
        stackView.alignment = .centerY
        stackView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: documentView.topAnchor, constant: verticalPadding),
            stackView.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: horizontalPadding),
            stackView.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -horizontalPadding),
            stackView.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -verticalPadding),
        ])

        emptyLabel.font = .systemFont(ofSize: 14, weight: .medium)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.setAccessibilityLabel("Clipboard collection empty state")
        addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            pinboardBar.topAnchor.constraint(equalTo: topAnchor),
            pinboardBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            pinboardBar.trailingAnchor.constraint(equalTo: trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: pinboardBar.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
        ])

        documentView.onMoveItems = { [weak self] itemIDs, index in
            guard let self, let pinboardID = self.selectedPinboardID else { return false }
            return self.performPinboardAction(
                .moveItems(itemIDs: itemIDs, pinboardID: pinboardID, index: index)
            )
        }
    }

    private func configurePinboardBar() {
        pinboardBar.onSelectCollection = { [weak self] selection in
            guard let self else { return }
            self.delegate?.clipboardPanelView(self, didSelect: selection)
        }
        pinboardBar.onCreatePinboard = { [weak self] anchor in
            self?.presentCreatePinboard(containing: [], relativeTo: anchor)
        }
        pinboardBar.onEditPinboard = { [weak self] pinboard, anchor in
            self?.presentEditPinboard(pinboard, relativeTo: anchor)
        }
        pinboardBar.onDeletePinboard = { [weak self] pinboard in
            self?.confirmDeletePinboard(pinboard)
        }
        pinboardBar.onMoveItems = { [weak self] itemIDs, pinboardID in
            self?.performPinboardAction(
                .moveItems(itemIDs: itemIDs, pinboardID: pinboardID, index: nil)
            ) ?? false
        }
        pinboardBar.onMovePinboard = { [weak self] pinboardID, index in
            self?.performPinboardAction(.movePinboard(id: pinboardID, to: index)) ?? false
        }
    }

    private var selectedPinboardID: UUID? {
        guard case .pinboard(let pinboardID) = collectionSelection else { return nil }
        return pinboardID
    }

    private func updateDocumentSize() {
        let cardCount = stackView.arrangedSubviews.count
        let cardsWidth = CGFloat(cardCount) * cardWidth
            + CGFloat(max(0, cardCount - 1)) * stackView.spacing
        let targetWidth = max(scrollView.contentView.bounds.width, cardsWidth + horizontalPadding * 2)
        let targetHeight = max(scrollView.contentView.bounds.height, cardHeight + verticalPadding * 2)
        let targetSize = NSSize(width: targetWidth, height: targetHeight)
        if documentView.frame.size != targetSize {
            documentView.setFrameSize(targetSize)
            documentView.layoutSubtreeIfNeeded()
            stackView.layoutSubtreeIfNeeded()
        }
    }

    private func moveFocus(_ offset: Int, extendingSelection: Bool) {
        guard !items.isEmpty else { return }
        let currentIndex = focusedItemID.flatMap { focusedID in
            items.firstIndex(where: { $0.id == focusedID })
        } ?? (offset < 0 ? 0 : items.count - 1)
        let nextIndex: Int
        if extendingSelection {
            nextIndex = min(max(currentIndex + offset, 0), items.count - 1)
        } else {
            let candidate = currentIndex + offset
            nextIndex = ((candidate % items.count) + items.count) % items.count
        }
        focusedItemID = items[nextIndex].id
        if extendingSelection {
            let anchorID = selectionAnchorID ?? items[currentIndex].id
            selectionAnchorID = anchorID
            selectRange(from: anchorID, to: items[nextIndex].id)
        } else {
            selectionAnchorID = items[nextIndex].id
            selectedItemIDs = [items[nextIndex].id]
        }
        refreshSelection(scrollToLeading: false)
    }

    private func selectRange(from anchorID: UUID, to focusedID: UUID) {
        guard let anchorIndex = items.firstIndex(where: { $0.id == anchorID }),
              let focusedIndex = items.firstIndex(where: { $0.id == focusedID }) else { return }
        let bounds = min(anchorIndex, focusedIndex)...max(anchorIndex, focusedIndex)
        selectedItemIDs = bounds.map { items[$0].id }
    }

    private func selectAllDisplayedItems() {
        guard !items.isEmpty else { return }
        selectedItemIDs = items.map(\.id)
        focusedItemID = focusedItemID ?? items.first?.id
        selectionAnchorID = items.first?.id
        refreshSelection(scrollToLeading: false)
    }

    private func refreshSelection(scrollToLeading: Bool) {
        let selectedIDs = Set(selectedItemIDs)
        for (index, item) in items.enumerated() {
            cardViews[item.id]?.isSelected = selectedIDs.contains(item.id)
            let focusedIndex = focusedItemID.flatMap { focusedID in
                items.firstIndex(where: { $0.id == focusedID })
            }
            cardViews[item.id]?.isNeighbor = focusedIndex.map { abs(index - $0) == 1 } ?? false
        }
        updateDocumentSize()
        documentView.layoutSubtreeIfNeeded()
        if scrollToLeading {
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        } else {
            scrollFocusedCardIntoView()
        }
        if let focusedItem {
            delegate?.clipboardPanelView(self, didFocus: focusedItem)
        }
    }

    private func scrollFocusedCardIntoView() {
        guard let focusedItemID, let card = cardViews[focusedItemID] else { return }
        let cardFrame = card.convert(card.bounds, to: documentView)
        let visibleBounds = scrollView.contentView.bounds
        var targetX = visibleBounds.origin.x
        if cardFrame.minX < visibleBounds.minX {
            targetX = cardFrame.minX - horizontalPadding
        } else if cardFrame.maxX > visibleBounds.maxX {
            targetX = cardFrame.maxX - visibleBounds.width + horizontalPadding
        }
        let maximumX = max(0, documentView.bounds.width - visibleBounds.width)
        targetX = min(max(0, targetX), maximumX)
        scrollView.contentView.scroll(to: NSPoint(x: targetX, y: visibleBounds.origin.y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func activateFocusedItem() {
        guard let focusedItem else { return }
        delegate?.clipboardPanelView(self, didActivate: focusedItem)
    }

    private func requestPlainText() {
        guard let focusedItem else { return }
        delegate?.clipboardPanelView(self, didRequestPlainTextFor: focusedItem)
    }

    private func requestQuickLook() {
        guard let focusedItem,
              let url = Self.fileURL(for: focusedItem),
              let previewItem = url as QLPreviewItem? else { return }
        let panel = QLPreviewPanel.shared()
        panel?.dataSource = Self.quickLookDataSource(previewItem)
        panel?.makeKeyAndOrderFront(nil)
    }

    private func requestDeletion() {
        let selectedItems = selectedItemsInVisibleOrder
        guard !selectedItems.isEmpty else { return }
        let requiresConfirmation = selectedItems.count != 1
            || selectedItems.contains(where: { $0.pinnedPinboardID != nil })
            || selectedPinboardID != nil
        guard requiresConfirmation else {
            deleteItems(selectedItems.map(\.id))
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete selected items?"
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        presentConfirmation(alert) { [weak self] in
            self?.deleteItems(selectedItems.map(\.id))
        }
    }

    private func deleteItems(_ itemIDs: [UUID]) {
        do {
            try delegate?.clipboardPanelView(self, didDeleteItems: itemIDs)
        } catch {
            presentOperationError(
                title: "Unable to Delete Clipboard Items",
                logPrefix: "OpenPaste clipboard item delete failed:",
                error: error
            )
        }
    }

    private func presentCreatePinboard(containing itemIDs: [UUID], relativeTo anchor: NSView) {
        let usedColors = Set(pinboards.map(\.colorIndex))
        let defaultColorIndex = Pinboard.validColorIndices.first(where: { !usedColors.contains($0) })
            ?? (pinboards.count % Pinboard.validColorIndices.count)
        presentPinboardEditor(
            name: "",
            colorIndex: defaultColorIndex,
            commitTitle: "Create",
            relativeTo: anchor
        ) { [weak self] name, colorIndex in
            guard let self else { return }
            _ = try self.delegate?.clipboardPanelView(
                self,
                perform: .create(name: name, colorIndex: colorIndex, itemIDs: itemIDs)
            )
        }
    }

    private func presentEditPinboard(_ pinboard: Pinboard, relativeTo anchor: NSView) {
        presentPinboardEditor(
            name: pinboard.name,
            colorIndex: pinboard.colorIndex,
            commitTitle: "Save",
            relativeTo: anchor
        ) { [weak self] name, colorIndex in
            guard let self else { return }
            _ = try self.delegate?.clipboardPanelView(
                self,
                perform: .update(id: pinboard.id, name: name, colorIndex: colorIndex)
            )
        }
    }

    private func presentPinboardEditor(
        name: String,
        colorIndex: Int,
        commitTitle: String,
        relativeTo anchor: NSView,
        onCommit: @escaping (String, Int) throws -> Void
    ) {
        pinboardPopover?.performClose(nil)
        let editorController = PinboardEditorViewController(
            name: name,
            colorIndex: colorIndex,
            commitTitle: commitTitle
        )
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = editorController
        editorController.onCancel = { [weak popover] in popover?.performClose(nil) }
        editorController.onCommit = { [weak popover] name, colorIndex in
            try onCommit(name, colorIndex)
            popover?.performClose(nil)
        }
        editorController.onError = { [weak self] error in self?.presentPinboardOperationError(error) }
        pinboardPopover = popover
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
    }

    private func confirmDeletePinboard(_ pinboard: Pinboard) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete “\(pinboard.name)”?"
        alert.informativeText = "The Pinboard and all its content will be deleted. This action cannot be undone."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        presentConfirmation(alert) { [weak self] in
            self?.performPinboardAction(.deletePinboard(id: pinboard.id))
        }
    }

    private func presentConfirmation(_ alert: NSAlert, confirmed: @escaping () -> Void) {
        guard let window else { return }
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            confirmed()
        }
    }

    @discardableResult
    private func performPinboardAction(_ action: ClipboardPanelPinboardAction) -> Bool {
        do {
            _ = try delegate?.clipboardPanelView(self, perform: action)
            return true
        } catch {
            presentPinboardOperationError(error)
            return false
        }
    }

    private func presentPinboardOperationError(_ error: Error) {
        presentOperationError(
            title: "Unable to Update Pinboards",
            logPrefix: "OpenPaste pinboard operation failed:",
            error: error
        )
    }

    private func presentOperationError(title: String, logPrefix: String, error: Error) {
        NSLog("\(logPrefix) \(error.localizedDescription)")
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        if let window {
            alert.beginSheetModal(for: window)
        }
    }

    private func configureAccessibilityActions(for card: ClipboardCardView, item: ClipboardItem) {
        var actions = pinboards.map { pinboard in
            NSAccessibilityCustomAction(name: "Pin to \(pinboard.name)") { [weak self] in
                guard let self else { return false }
                prepareManagementSelection(cardItemID: item.id)
                return performPinboardAction(
                    .moveItems(
                        itemIDs: selectedItemsInVisibleOrder.map(\.id),
                        pinboardID: pinboard.id,
                        index: nil
                    )
                )
            }
        }
        if item.pinnedPinboardID != nil {
            actions.append(
                NSAccessibilityCustomAction(name: "Unpin") { [weak self] in
                    guard let self else { return false }
                    prepareManagementSelection(cardItemID: item.id)
                    return performPinboardAction(
                        .unpinItems(itemIDs: selectedItemsInVisibleOrder.map(\.id))
                    )
                }
            )
        }
        card.setAccessibilityCustomActions(actions)
    }

    private func prepareManagementSelection(cardItemID: UUID) {
        guard !selectedItemIDs.contains(cardItemID) else { return }
        focusedItemID = cardItemID
        selectionAnchorID = cardItemID
        selectedItemIDs = [cardItemID]
        refreshSelection(scrollToLeading: false)
    }


    private func contextMenu(for card: ClipboardCardView) -> NSMenu? {
        guard let item = card.item else { return nil }
        if !selectedItemIDs.contains(item.id) {
            focusedItemID = item.id
            selectionAnchorID = item.id
            selectedItemIDs = [item.id]
            refreshSelection(scrollToLeading: false)
        }
        let selectedItems = selectedItemsInVisibleOrder
        let menu = NSMenu()
        let pinMenuItem = NSMenuItem(title: "Pin", action: nil, keyEquivalent: "")
        let pinMenu = NSMenu(title: "Pin")
        for pinboard in pinboards {
            let item = NSMenuItem(title: pinboard.name, action: #selector(pinSelection(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = pinboard.id.uuidString
            item.image = PinboardColorPalette.dotImage(colorIndex: pinboard.colorIndex)
            item.isEnabled = !selectedItems.allSatisfy { $0.pinnedPinboardID == pinboard.id }
            pinMenu.addItem(item)
        }
        if !pinboards.isEmpty {
            pinMenu.addItem(.separator())
        }
        let createItem = NSMenuItem(title: "Create Pinboard…", action: #selector(createPinboardFromSelection(_:)), keyEquivalent: "")
        createItem.target = self
        createItem.representedObject = card.item?.id.uuidString
        pinMenu.addItem(createItem)
        pinMenuItem.submenu = pinMenu
        menu.addItem(pinMenuItem)

        if selectedItems.contains(where: { $0.pinnedPinboardID != nil }) {
            let unpinItem = NSMenuItem(title: "Unpin", action: #selector(unpinSelection(_:)), keyEquivalent: "")
            unpinItem.target = self
            menu.addItem(unpinItem)
        }
        return menu
    }

    @objc private func pinSelection(_ sender: NSMenuItem) {
        guard let rawID = sender.representedObject as? String,
              let pinboardID = UUID(uuidString: rawID) else { return }
        performPinboardAction(
            .moveItems(itemIDs: selectedItemsInVisibleOrder.map(\.id), pinboardID: pinboardID, index: nil)
        )
    }

    @objc private func createPinboardFromSelection(_ sender: NSMenuItem) {
        let anchor = sender.menu?.supermenu?.items
            .compactMap { $0.view }
            .first ?? cardViews[focusedItemID ?? UUID()] ?? pinboardBar
        presentCreatePinboard(
            containing: selectedItemsInVisibleOrder.map(\.id),
            relativeTo: anchor
        )
    }

    @objc private func unpinSelection(_ sender: NSMenuItem) {
        performPinboardAction(.unpinItems(itemIDs: selectedItemsInVisibleOrder.map(\.id)))
    }

    private static func fileURL(for item: ClipboardItem) -> URL? {
        if case .file = item.contentType,
           let raw = String(data: item.contentData, encoding: .utf8),
           let url = URL(string: raw) {
            return url
        }
        guard let text = String(data: item.contentData, encoding: .utf8) else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openpaste-\(item.id.uuidString).txt")
        try? text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static func quickLookDataSource(_ item: QLPreviewItem) -> NSObject & QLPreviewPanelDataSource {
        SingleItemQuickLookDataSource(item: item)
    }
}

extension ClipboardPanelView: ClipboardCardViewDelegate {
    func clipboardCardView(_ card: ClipboardCardView, didClickWith event: NSEvent) {
        guard let item = card.item else { return }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers.contains(.shift) {
            let anchorID = selectionAnchorID ?? focusedItemID ?? item.id
            focusedItemID = item.id
            selectionAnchorID = anchorID
            selectRange(from: anchorID, to: item.id)
            refreshSelection(scrollToLeading: false)
            return
        }
        focusedItemID = item.id
        selectionAnchorID = item.id
        selectedItemIDs = [item.id]
        refreshSelection(scrollToLeading: false)
        delegate?.clipboardPanelView(self, didActivate: item)
    }

    func clipboardCardViewDragItems(_ card: ClipboardCardView) -> [ClipboardItem] {
        guard let item = card.item else { return [] }
        if !selectedItemIDs.contains(item.id) {
            focusedItemID = item.id
            selectionAnchorID = item.id
            selectedItemIDs = [item.id]
            refreshSelection(scrollToLeading: false)
        }
        return selectedItemsInVisibleOrder
    }

    func clipboardCardViewMenu(_ card: ClipboardCardView) -> NSMenu? {
        contextMenu(for: card)
    }
}

private final class SingleItemQuickLookDataSource: NSObject, QLPreviewPanelDataSource {
    private let item: QLPreviewItem

    init(item: QLPreviewItem) {
        self.item = item
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { 1 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        item
    }
}

@MainActor
private final class ClipboardShelfDocumentView: NSView {
    var isReorderingEnabled = false
    var visibleItemIDs: [UUID] = []
    var onMoveItems: (([UUID], Int) -> Bool)?
    private var insertionX: CGFloat?
    private var rawInsertionIndex: Int?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.openPasteClipboardItemID])
    }

    required init?(coder: NSCoder) { nil }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        updateInsertion(for: sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        updateInsertion(for: sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        clearInsertion()
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { clearInsertion() }
        let itemIDs = draggedClipboardItemIDs(from: sender.draggingPasteboard)
        guard !itemIDs.isEmpty, let rawInsertionIndex else { return false }
        let movedIDs = Set(itemIDs)
        let removedBeforeInsertion = visibleItemIDs.prefix(rawInsertionIndex).count(where: { movedIDs.contains($0) })
        return onMoveItems?(itemIDs, rawInsertionIndex - removedBeforeInsertion) ?? false
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let insertionX else { return }
        NSColor.controlAccentColor.setFill()
        NSBezierPath(
            rect: NSRect(x: insertionX - 1, y: 8, width: 2, height: max(0, bounds.height - 16))
        ).fill()
    }

    private func updateInsertion(for sender: any NSDraggingInfo) -> NSDragOperation {
        guard isReorderingEnabled,
              !draggedClipboardItemIDs(from: sender.draggingPasteboard).isEmpty else { return [] }
        let location = convert(sender.draggingLocation, from: nil)
        let cardFrames = subviews
            .compactMap { $0 as? NSStackView }
            .first?.arrangedSubviews.map(\.frame) ?? []
        let index = cardFrames.firstIndex(where: { location.x < $0.midX }) ?? cardFrames.count
        rawInsertionIndex = index
        if index == 0 {
            insertionX = cardFrames.first?.minX ?? 16
        } else if index == cardFrames.count {
            insertionX = cardFrames.last?.maxX ?? 16
        } else {
            insertionX = (cardFrames[index - 1].maxX + cardFrames[index].minX) / 2
        }
        needsDisplay = true
        return .move
    }

    private func clearInsertion() {
        insertionX = nil
        rawInsertionIndex = nil
        needsDisplay = true
    }
}

private final class TextCardEditor: NSView {
    var onCommit: ((String) -> Void)?
    var onCancel: (() -> Void)?
    private let textView = NSTextView()

    init(frame frameRect: NSRect, text: String) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        layer?.borderWidth = 1
        textView.frame = bounds.insetBy(dx: 8, dy: 8)
        textView.autoresizingMask = [.width, .height]
        textView.string = text
        addSubview(textView)
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(textView)
        textView.selectAll(nil)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
        } else if event.keyCode == 36 && event.modifierFlags.contains(.command) {
            onCommit?(textView.string)
        } else {
            super.keyDown(with: event)
        }
    }
}

private func draggedClipboardItemIDs(from pasteboard: NSPasteboard) -> [UUID] {
    let identifiers = pasteboard.pasteboardItems?.compactMap { item -> UUID? in
        item.string(forType: .openPasteClipboardItemID).flatMap(UUID.init(uuidString:))
    } ?? []
    var seen = Set<UUID>()
    return identifiers.filter { seen.insert($0).inserted }
}
