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

    private let clipboardTab = ClipboardTabContainerView()
    private let clipboardButton = PinboardBarButton()
    private let tabsScrollView = NSScrollView()
    private let tabsDocumentView = PinboardTabsDocumentView()
    private let tabsStackView = NSStackView()
    private let addButton = NSButton()
    private let collectionControlsStackView = NSStackView()
    private var pinboards: [Pinboard] = []
    private var selection = ClipboardCollectionSelection.history
    private var tabsWidthConstraint: NSLayoutConstraint?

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
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let clipboardPoint = clipboardTab.convert(point, from: self)
        if clipboardTab.bounds.contains(clipboardPoint) {
            return clipboardTab
        }
        let addPoint = addButton.convert(point, from: self)
        if addButton.bounds.contains(addPoint) {
            return addButton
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
        let fixedGroupWidth = clipboardWidth + addWidth + collectionControlsStackView.spacing * 2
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

        collectionControlsStackView.orientation = .horizontal
        collectionControlsStackView.alignment = .centerY
        collectionControlsStackView.spacing = 12
        collectionControlsStackView.translatesAutoresizingMaskIntoConstraints = false
        collectionControlsStackView.addArrangedSubview(clipboardTab)
        collectionControlsStackView.addArrangedSubview(tabsScrollView)
        collectionControlsStackView.addArrangedSubview(addButton)
        addSubview(collectionControlsStackView)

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
        ])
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
