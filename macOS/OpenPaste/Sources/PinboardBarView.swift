import AppKit
import OpenPasteCore

@MainActor
final class PinboardBarView: NSView {
    var onSelectCollection: ((ClipboardCollectionSelection) -> Void)?
    var onCreatePinboard: ((NSView) -> Void)?
    var onEditPinboard: ((Pinboard, NSView) -> Void)?
    var onDeletePinboard: ((Pinboard) -> Void)?
    var onMoveItems: (([UUID], UUID) -> Bool)?
    var onMovePinboard: ((UUID, Int) -> Bool)?
    var onBeginSearch: (() -> Void)?
    var onSearchRequestChange: ((ClipboardSearchRequest) -> Void)?
    var onFocusSearchResults: (() -> Void)?
    var onEndSearch: ((ClipboardCollectionSelection?) -> Void)?
    var onRequestDismiss: (() -> Void)?

    private let clipboardTab = ClipboardTabContainerView()
    private let clipboardButton = PinboardBarButton()
    private let tabsScrollView = NSScrollView()
    private let tabsDocumentView = PinboardTabsDocumentView()
    private let tabsStackView = NSStackView()
    private let addButton = NSButton()
    private let searchButton = NSButton()
    private let collectionControlsStackView = NSStackView()
    private let searchControlsStackView = NSStackView()
    private let compactCollectionStackView = NSStackView()
    private let searchBar = ClipboardSearchBarView()
    private var pinboards: [Pinboard] = []
    private var selection = ClipboardCollectionSelection.history
    private var searchRequest = ClipboardSearchRequest()
    private var searchFilterOptions = ClipboardSearchFilterOptions()
    private var compactPinboardIDByButton: [ObjectIdentifier: UUID] = [:]
    private var tabsWidthConstraint: NSLayoutConstraint?
    private var filtersPopover: NSPopover?
    private(set) var isSearching = false
    private(set) var lastRevealedFilterCategory: ClipboardSearchFilterCategory?
    private(set) var filterPresentationCount = 0

    var creationAnchorView: NSView { addButton }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) { nil }

    func update(pinboards: [Pinboard], selection: ClipboardCollectionSelection) {
        self.pinboards = pinboards
        self.selection = selection
        clipboardTab.isTabSelected = selection == .history
        for view in tabsStackView.arrangedSubviews {
            tabsStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        for pinboard in pinboards {
            let tab = PinboardTabView(pinboard: pinboard)
            tab.isTabSelected = selection == .pinboard(pinboard.id)
            tab.onSelect = { [weak self] in self?.onSelectCollection?(.pinboard(pinboard.id)) }
            tab.onEdit = { [weak self, weak tab] in
                guard let tab else { return }
                self?.onEditPinboard?(pinboard, tab)
            }
            tab.onDelete = { [weak self] in self?.onDeletePinboard?(pinboard) }
            tab.onMoveItems = { [weak self] itemIDs in
                self?.onMoveItems?(itemIDs, pinboard.id) ?? false
            }
            tabsStackView.addArrangedSubview(tab)
        }
        tabsDocumentView.pinboards = pinboards
        tabsDocumentView.onMovePinboard = onMovePinboard
        needsLayout = true
        updateTabsViewportWidth()
        if isSearching {
            rebuildCompactCollectionControls()
            searchBar.update(
                request: searchRequest,
                filterOptions: searchFilterOptions,
                pinboards: pinboards
            )
        }
    }

    func beginSearch(initialText: String?) {
        isSearching = true
        collectionControlsStackView.isHidden = true
        searchButton.isHidden = true
        searchControlsStackView.isHidden = false
        rebuildCompactCollectionControls()
        searchBar.activate(initialText: initialText)
    }

    func updateSearch(
        request: ClipboardSearchRequest,
        filterOptions: ClipboardSearchFilterOptions,
        pinboards: [Pinboard]
    ) {
        searchRequest = request
        searchFilterOptions = filterOptions
        self.pinboards = pinboards
        rebuildCompactCollectionControls()
        searchBar.update(request: request, filterOptions: filterOptions, pinboards: pinboards)
    }

    var isSearchQueryFocused: Bool {
        searchBar.isQueryFocused
    }

    func focusQuery() {
        searchBar.focusQuery()
    }
    func restoreSearchQueryFocus(selectedRange: NSRange?) {
        searchBar.restoreQueryFocus(selectedRange: selectedRange)
    }


    func endSearch() {
        isSearching = false
        filtersPopover?.close()
        filtersPopover = nil
        _ = searchBar.closeSuggestions()
        searchControlsStackView.isHidden = true
        collectionControlsStackView.isHidden = false
        searchButton.isHidden = false
    }

    func showAllFilters(_ category: ClipboardSearchFilterCategory? = nil) {
        lastRevealedFilterCategory = category
        filterPresentationCount += 1
        filtersPopover?.close()
        let controller = ClipboardSearchFiltersViewController(
            request: searchRequest,
            filterOptions: searchFilterOptions,
            pinboards: pinboards,
            revealCategory: category
        )
        controller.onRequestChange = { [weak self] request in
            guard let self else { return }
            searchBar.replaceRequest(request)
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.contentSize = controller.preferredContentSize
        filtersPopover = popover
        guard window != nil else { return }
        popover.show(relativeTo: searchBar.bounds, of: searchBar, preferredEdge: .maxY)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // NSStackView can route the shared field editor across sibling search buttons.
        // Hit-test each toolbar region directly before falling back to the outer stack.
        if isSearching {
            if let searchTarget = toolbarHitTarget(in: searchBar, at: point) {
                return searchTarget
            }
            if let collectionTarget = toolbarHitTarget(
                in: compactCollectionStackView,
                at: point
            ) {
                return collectionTarget
            }
            return super.hitTest(point)
        }
        if let searchTarget = toolbarHitTarget(in: searchButton, at: point) {
            return searchTarget
        }
        if let clipboardTarget = toolbarHitTarget(in: clipboardTab, at: point) {
            return clipboardTarget
        }
        if let addTarget = toolbarHitTarget(in: addButton, at: point) {
            return addTarget
        }
        let scrollPoint = tabsScrollView.convert(point, from: self)
        guard tabsScrollView.bounds.contains(scrollPoint) else {
            return super.hitTest(point)
        }
        let stackPoint = tabsStackView.convert(point, from: self)
        if let tab = tabsStackView.arrangedSubviews.first(where: { $0.frame.contains(stackPoint) }) {
            return tab
        }
        return tabsScrollView
    }

    private func toolbarHitTarget(in view: NSView, at point: NSPoint) -> NSView? {
        guard !view.isHidden else { return nil }
        let localPoint = view.convert(point, from: self)
        guard view.bounds.contains(localPoint) else { return nil }
        return view.hitTest(localPoint)
    }
    override func layout() {
        updateTabsViewportWidth()
        super.layout()
    }

    private func updateTabsViewportWidth() {
        guard let tabsWidthConstraint else { return }
        let contentWidth = tabsStackView.arrangedSubviews.reduce(0) { width, view in
            width + view.intrinsicContentSize.width
        } + CGFloat(max(0, tabsStackView.arrangedSubviews.count - 1)) * tabsStackView.spacing
        let clipboardWidth = max(clipboardTab.frame.width, clipboardTab.intrinsicContentSize.width)
        let addWidth = max(addButton.frame.width, addButton.intrinsicContentSize.width)
        let searchWidth = max(searchButton.frame.width, searchButton.intrinsicContentSize.width)
        let fixedGroupWidth = searchWidth + clipboardWidth + addWidth
            + collectionControlsStackView.spacing * 3
        let maximumTabsWidth = max(0, bounds.width - fixedGroupWidth - 32)
        let targetWidth = min(contentWidth, maximumTabsWidth)
        if abs(tabsWidthConstraint.constant - targetWidth) > 0.5 {
            tabsWidthConstraint.constant = targetWidth
        }
    }

    private func setup() {
        translatesAutoresizingMaskIntoConstraints = false

        clipboardButton.title = "Clipboard"
        clipboardButton.image = NSImage(
            systemSymbolName: "clock.arrow.circlepath",
            accessibilityDescription: "Clipboard history"
        )
        clipboardButton.imagePosition = .imageLeading
        clipboardButton.font = .systemFont(ofSize: 13, weight: .medium)
        clipboardButton.translatesAutoresizingMaskIntoConstraints = false
        clipboardButton.setAccessibilityElement(false)

        clipboardTab.translatesAutoresizingMaskIntoConstraints = false
        clipboardTab.onSelect = { [weak self] in self?.onSelectCollection?(.history) }
        clipboardTab.addSubview(clipboardButton)
        clipboardTab.invalidateIntrinsicContentSize()
        clipboardTab.widthAnchor.constraint(
            equalToConstant: clipboardButton.intrinsicContentSize.width + 20
        ).isActive = true

        let tabsWidthConstraint = tabsScrollView.widthAnchor.constraint(equalToConstant: 0)
        tabsWidthConstraint.isActive = true
        self.tabsWidthConstraint = tabsWidthConstraint
        tabsScrollView.drawsBackground = false
        tabsScrollView.hasHorizontalScroller = false
        tabsScrollView.hasVerticalScroller = false
        tabsScrollView.autohidesScrollers = true
        tabsScrollView.horizontalScrollElasticity = .automatic
        tabsScrollView.documentView = tabsDocumentView
        tabsScrollView.translatesAutoresizingMaskIntoConstraints = false

        tabsDocumentView.translatesAutoresizingMaskIntoConstraints = false
        tabsDocumentView.onMovePinboard = { [weak self] id, index in
            self?.onMovePinboard?(id, index) ?? false
        }
        tabsStackView.orientation = .horizontal
        tabsStackView.alignment = .centerY
        tabsStackView.spacing = 12
        tabsStackView.translatesAutoresizingMaskIntoConstraints = false
        tabsDocumentView.addSubview(tabsStackView)

        addButton.translatesAutoresizingMaskIntoConstraints = false
        addButton.bezelStyle = .texturedRounded
        addButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "Create Pinboard")
        addButton.imagePosition = .imageOnly
        addButton.target = self
        addButton.action = #selector(createPinboard)
        addButton.setAccessibilityLabel("Create Pinboard")

        searchButton.translatesAutoresizingMaskIntoConstraints = false
        searchButton.title = ""
        searchButton.bezelStyle = .inline
        searchButton.image = NSImage(
            systemSymbolName: "magnifyingglass",
            accessibilityDescription: "Search Clipboard"
        )?.withSymbolConfiguration(.init(pointSize: 16, weight: .regular))
        searchButton.imagePosition = .imageOnly
        searchButton.target = self
        searchButton.action = #selector(beginSearchFromButton)
        searchButton.setAccessibilityLabel("Search Clipboard")
        searchButton.toolTip = "Search Clipboard (⌘F)"

        collectionControlsStackView.orientation = .horizontal
        collectionControlsStackView.alignment = .centerY
        collectionControlsStackView.spacing = 12
        collectionControlsStackView.translatesAutoresizingMaskIntoConstraints = false
        collectionControlsStackView.addArrangedSubview(searchButton)
        collectionControlsStackView.addArrangedSubview(clipboardTab)
        collectionControlsStackView.addArrangedSubview(tabsScrollView)
        collectionControlsStackView.addArrangedSubview(addButton)
        addSubview(collectionControlsStackView)

        searchBar.onRequestChange = { [weak self] request in
            self?.searchRequest = request
            self?.onSearchRequestChange?(request)
        }
        searchBar.onShowAllFilters = { [weak self] category in
            self?.showAllFilters(category)
        }
        searchBar.onFocusResults = { [weak self] in
            self?.onFocusSearchResults?()
        }
        searchBar.onCloseSearch = { [weak self] in
            self?.onEndSearch?(nil)
        }
        searchBar.onRequestDismiss = { [weak self] in
            self?.onRequestDismiss?()
        }

        compactCollectionStackView.orientation = .horizontal
        compactCollectionStackView.alignment = .centerY
        compactCollectionStackView.spacing = 5
        compactCollectionStackView.translatesAutoresizingMaskIntoConstraints = false

        searchControlsStackView.orientation = .horizontal
        searchControlsStackView.alignment = .centerY
        searchControlsStackView.spacing = 10
        searchControlsStackView.translatesAutoresizingMaskIntoConstraints = false
        searchControlsStackView.addArrangedSubview(searchBar)
        searchControlsStackView.addArrangedSubview(compactCollectionStackView)
        searchControlsStackView.isHidden = true
        addSubview(searchControlsStackView)

        let proportionalSearchWidthConstraint = searchBar.widthAnchor.constraint(
            equalTo: widthAnchor,
            multiplier: 0.48
        )
        proportionalSearchWidthConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 44),
            collectionControlsStackView.centerXAnchor.constraint(equalTo: centerXAnchor),
            collectionControlsStackView.centerYAnchor.constraint(equalTo: centerYAnchor),
            collectionControlsStackView.heightAnchor.constraint(equalToConstant: 44),
            clipboardTab.heightAnchor.constraint(equalToConstant: 28),
            clipboardButton.leadingAnchor.constraint(equalTo: clipboardTab.leadingAnchor, constant: 10),
            clipboardButton.trailingAnchor.constraint(equalTo: clipboardTab.trailingAnchor, constant: -10),
            clipboardButton.centerYAnchor.constraint(equalTo: clipboardTab.centerYAnchor),
            clipboardButton.heightAnchor.constraint(equalToConstant: 28),
            tabsScrollView.heightAnchor.constraint(equalToConstant: 44),

            tabsStackView.leadingAnchor.constraint(equalTo: tabsDocumentView.leadingAnchor),
            tabsStackView.trailingAnchor.constraint(equalTo: tabsDocumentView.trailingAnchor),
            tabsStackView.centerYAnchor.constraint(equalTo: tabsDocumentView.centerYAnchor),
            tabsDocumentView.heightAnchor.constraint(equalTo: tabsScrollView.contentView.heightAnchor),
            tabsDocumentView.widthAnchor.constraint(greaterThanOrEqualTo: tabsScrollView.contentView.widthAnchor),

            addButton.widthAnchor.constraint(equalToConstant: 28),
            addButton.heightAnchor.constraint(equalToConstant: 28),
            searchButton.widthAnchor.constraint(equalToConstant: 28),
            searchButton.heightAnchor.constraint(equalToConstant: 28),

            searchControlsStackView.centerXAnchor.constraint(equalTo: centerXAnchor),
            searchControlsStackView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            searchControlsStackView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            searchControlsStackView.centerYAnchor.constraint(equalTo: centerYAnchor),
            searchBar.widthAnchor.constraint(greaterThanOrEqualToConstant: 260),
            searchBar.widthAnchor.constraint(lessThanOrEqualToConstant: 760),
            proportionalSearchWidthConstraint,
        ])
    }


    private func rebuildCompactCollectionControls() {
        for view in compactCollectionStackView.arrangedSubviews {
            compactCollectionStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        compactPinboardIDByButton.removeAll()

        let historyButton = NSButton()
        historyButton.bezelStyle = .inline
        historyButton.image = NSImage(
            systemSymbolName: "clock.arrow.circlepath",
            accessibilityDescription: "Show in Clipboard"
        )
        historyButton.imagePosition = .imageOnly
        historyButton.target = self
        historyButton.action = #selector(exitSearchToHistory)
        historyButton.setAccessibilityLabel("Show Clipboard")
        compactCollectionStackView.addArrangedSubview(historyButton)

        for pinboard in pinboards {
            let button = NSButton()
            button.bezelStyle = .inline
            button.image = PinboardColorPalette.dotImage(colorIndex: pinboard.colorIndex, diameter: 12)
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(exitSearchToPinboard(_:))
            button.setAccessibilityLabel("Show \(pinboard.name) Pinboard")
            compactPinboardIDByButton[ObjectIdentifier(button)] = pinboard.id
            compactCollectionStackView.addArrangedSubview(button)
        }
    }

    @objc private func beginSearchFromButton() {
        onBeginSearch?()
    }

    @objc private func exitSearchToHistory() {
        onEndSearch?(.history)
    }

    @objc private func exitSearchToPinboard(_ sender: NSButton) {
        guard let pinboardID = compactPinboardIDByButton[ObjectIdentifier(sender)] else { return }
        onEndSearch?(.pinboard(pinboardID))
    }

    @objc private func createPinboard() {
        onCreatePinboard?(addButton)
    }
}

private final class PinboardBarButton: NSButton {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        contentTintColor = .labelColor
        setButtonType(.momentaryChange)
    }

    required init?(coder: NSCoder) { nil }
}

@MainActor
private final class ClipboardTabContainerView: NSView {
    var onSelect: (() -> Void)?
    var isTabSelected = false {
        didSet { refreshAppearance() }
    }

    private let horizontalContentPadding: CGFloat = 10
    private var mouseDownEvent: NSEvent?

    override var intrinsicContentSize: NSSize {
        let contentSize = subviews.first?.intrinsicContentSize ?? NSSize(width: 0, height: 28)
        return NSSize(
            width: contentSize.width + horizontalContentPadding * 2,
            height: 28
        )
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownEvent = nil
        onSelect?()
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?()
        return true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 14
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Clipboard")
        refreshAppearance()
    }

    required init?(coder: NSCoder) { nil }

    private func refreshAppearance() {
        layer?.borderWidth = isTabSelected ? 2 : 0
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        layer?.backgroundColor = isTabSelected
            ? NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
            : NSColor.clear.cgColor
        setAccessibilityValue(isTabSelected ? "Selected" : "Not selected")
    }
}

@MainActor
private final class PinboardTabView: NSView, NSDraggingSource {
    let pinboard: Pinboard
    var isTabSelected = false {
        didSet { refreshAppearance() }
    }
    var onSelect: (() -> Void)?
    var onEdit: (() -> Void)?
    var onDelete: (() -> Void)?
    var onMoveItems: (([UUID]) -> Bool)?

    private let dotView = NSView()
    private let nameLabel = NSTextField(labelWithString: "")
    private var mouseDownEvent: NSEvent?
    private var dragSession: NSDraggingSession?
    private var isItemDropTargeted = false

    init(pinboard: Pinboard) {
        self.pinboard = pinboard
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        let textWidth = nameLabel.intrinsicContentSize.width
        return NSSize(width: ceil(textWidth) + 40, height: 28)
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?()
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownEvent = nil }
        guard dragSession == nil else {
            dragSession = nil
            return
        }
        onSelect?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragSession == nil, let mouseDownEvent else { return }
        let deltaX = event.locationInWindow.x - mouseDownEvent.locationInWindow.x
        let deltaY = event.locationInWindow.y - mouseDownEvent.locationInWindow.y
        guard hypot(deltaX, deltaY) >= 6 else { return }
        let draggingItem = NSDraggingItem(pasteboardWriter: PinboardPasteboardWriter(pinboardID: pinboard.id))
        draggingItem.setDraggingFrame(bounds, contents: self)
        dragSession = beginDraggingSession(with: [draggingItem], event: mouseDownEvent, source: self)
        dragSession?.draggingFormation = .none
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let editItem = NSMenuItem(title: "Edit Pinboard…", action: #selector(editPinboard), keyEquivalent: "")
        editItem.target = self
        menu.addItem(editItem)
        let deleteItem = NSMenuItem(title: "Delete Pinboard…", action: #selector(deletePinboard), keyEquivalent: "")
        deleteItem.target = self
        menu.addItem(deleteItem)
        return menu
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard !clipboardItemIDs(from: sender.draggingPasteboard).isEmpty else { return [] }
        isItemDropTargeted = true
        refreshAppearance()
        return .move
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        isItemDropTargeted = false
        refreshAppearance()
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer {
            isItemDropTargeted = false
            refreshAppearance()
        }
        let itemIDs = clipboardItemIDs(from: sender.draggingPasteboard)
        guard !itemIDs.isEmpty else { return false }
        return onMoveItems?(itemIDs) ?? false
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor draggingContext: NSDraggingContext
    ) -> NSDragOperation {
        .move
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragSession = nil
        mouseDownEvent = nil
    }

    private func setup() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 14
        registerForDraggedTypes([.openPasteClipboardItemID])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(pinboard.name)
        setAccessibilityHelp("\(PinboardColorPalette.name(at: pinboard.colorIndex)) pinboard")

        dotView.translatesAutoresizingMaskIntoConstraints = false
        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 5
        dotView.layer?.backgroundColor = PinboardColorPalette.color(at: pinboard.colorIndex).cgColor
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: "Edit Pinboard") { [weak self] in
                guard let self else { return false }
                onEdit?()
                return true
            },
            NSAccessibilityCustomAction(name: "Delete Pinboard") { [weak self] in
                guard let self else { return false }
                onDelete?()
                return true
            },
        ])
        dotView.setAccessibilityLabel("\(PinboardColorPalette.name(at: pinboard.colorIndex)) pinboard")
        dotView.setAccessibilityElement(false)
        addSubview(dotView)

        nameLabel.stringValue = pinboard.name
        nameLabel.font = .systemFont(ofSize: 13, weight: .medium)
        nameLabel.textColor = .labelColor
        nameLabel.setAccessibilityElement(false)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            dotView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            dotView.centerYAnchor.constraint(equalTo: centerYAnchor),
            dotView.widthAnchor.constraint(equalToConstant: 10),
            dotView.heightAnchor.constraint(equalToConstant: 10),
            nameLabel.leadingAnchor.constraint(equalTo: dotView.trailingAnchor, constant: 6),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        refreshAppearance()
    }

    private func refreshAppearance() {
        let color = PinboardColorPalette.color(at: pinboard.colorIndex)
        layer?.borderWidth = isTabSelected || isItemDropTargeted ? 2 : 0
        layer?.borderColor = color.cgColor
        layer?.backgroundColor = isTabSelected || isItemDropTargeted
            ? color.withAlphaComponent(0.12).cgColor
            : NSColor.clear.cgColor
        setAccessibilityValue(isTabSelected ? "Selected" : "Not selected")
    }

    @objc private func editPinboard() {
        onEdit?()
    }

    @objc private func deletePinboard() {
        onDelete?()
    }
}

@MainActor
private final class PinboardTabsDocumentView: NSView {
    var pinboards: [Pinboard] = []
    var onMovePinboard: ((UUID, Int) -> Bool)?
    private var insertionX: CGFloat?
    private var rawInsertionIndex: Int?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.openPastePinboardID])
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
        guard let movedID = pinboardID(from: sender.draggingPasteboard),
              let rawInsertionIndex,
              let sourceIndex = pinboards.firstIndex(where: { $0.id == movedID }) else { return false }
        let destinationIndex = sourceIndex < rawInsertionIndex ? rawInsertionIndex - 1 : rawInsertionIndex
        return onMovePinboard?(movedID, destinationIndex) ?? false
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let insertionX else { return }
        NSColor.controlAccentColor.setFill()
        NSBezierPath(
            rect: NSRect(x: insertionX - 1, y: 6, width: 2, height: max(0, bounds.height - 12))
        ).fill()
    }

    private func updateInsertion(for sender: any NSDraggingInfo) -> NSDragOperation {
        guard pinboardID(from: sender.draggingPasteboard) != nil else { return [] }
        let location = convert(sender.draggingLocation, from: nil)
        let tabFrames = subviews
            .compactMap { $0 as? NSStackView }
            .first?.arrangedSubviews.map(\.frame) ?? []
        let index = tabFrames.firstIndex(where: { location.x < $0.midX }) ?? tabFrames.count
        rawInsertionIndex = index
        if index == 0 {
            insertionX = tabFrames.first?.minX ?? 0
        } else if index == tabFrames.count {
            insertionX = tabFrames.last?.maxX ?? 0
        } else {
            insertionX = (tabFrames[index - 1].maxX + tabFrames[index].minX) / 2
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

private func clipboardItemIDs(from pasteboard: NSPasteboard) -> [UUID] {
    let identifiers = pasteboard.pasteboardItems?.compactMap { item -> UUID? in
        item.string(forType: .openPasteClipboardItemID).flatMap(UUID.init(uuidString:))
    } ?? []
    var seen = Set<UUID>()
    return identifiers.filter { seen.insert($0).inserted }
}

private func pinboardID(from pasteboard: NSPasteboard) -> UUID? {
    pasteboard.pasteboardItems?
        .compactMap { $0.string(forType: .openPastePinboardID) }
        .compactMap(UUID.init(uuidString:))
        .first
}
