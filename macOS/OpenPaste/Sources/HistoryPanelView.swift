import AppKit
import Quartz
import OpenPasteCore

protocol HistoryPanelViewDelegate: AnyObject {
    func historyPanelView(_ view: HistoryPanelView, didSelect item: ClipboardItem)
    func historyPanelView(_ view: HistoryPanelView, didActivate item: ClipboardItem)
    func historyPanelView(_ view: HistoryPanelView, didRequestPlainTextFor item: ClipboardItem)
    func historyPanelView(_ view: HistoryPanelView, didDelete item: ClipboardItem)
    func historyPanelView(_ view: HistoryPanelView, didQuickSelectIndex index: Int)
    func historyPanelView(_ view: HistoryPanelView, didCommitEdited item: ClipboardItem)
    func historyPanelViewDidRequestDismiss(_ view: HistoryPanelView)
}

final class HistoryPanelView: NSView {
    weak var delegate: (any HistoryPanelViewDelegate)?
    private(set) var items: [ClipboardItem] = []
    private(set) var selectedIndex: Int?
    private let stackView = NSStackView()
    private var cardViews: [UUID: ClipboardCardView] = [:]
    private let documentView = ShelfDocumentView()
    private let scrollView = NSScrollView()
    private var editor: TextCardEditor?
    private let cardWidth: CGFloat = 240
    private let cardHeight: CGFloat = 180
    private let horizontalPadding: CGFloat = 16
    private let verticalPadding: CGFloat = 10

    var selectedItem: ClipboardItem? {
        selectedIndex.map { items[$0] }
    }

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = false
        scrollView.drawsBackground = false
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

        stackView.orientation = .horizontal
        stackView.distribution = .fill
        stackView.spacing = 12
        stackView.alignment = .centerY
        stackView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stackView)
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: documentView.topAnchor, constant: verticalPadding),
            stackView.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: horizontalPadding),
            stackView.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -horizontalPadding),
            stackView.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -verticalPadding),
        ])
        scrollView.documentView = documentView
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    func update(items: [ClipboardItem]) {
        let previousSelectionID = selectedItem?.id
        self.items = items
        for view in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        cardViews.removeAll()

        for item in items {
            let card = ClipboardCardView(item: item)
            card.delegate = self
            card.frame = NSRect(x: 0, y: 0, width: cardWidth, height: cardHeight)
            stackView.addArrangedSubview(card)
            cardViews[item.id] = card
        }

        selectedIndex = previousSelectionID.flatMap { id in items.firstIndex(where: { $0.id == id }) }
            ?? (items.isEmpty ? nil : 0)
        refreshSelection(scrollToLeading: true)
    }

    override func layout() {
        super.layout()
        updateDocumentWidth()
    }

    private func updateDocumentWidth() {
        let cardCount = stackView.arrangedSubviews.count
        let cardsWidth = CGFloat(cardCount) * cardWidth
            + CGFloat(max(0, cardCount - 1)) * stackView.spacing
        let targetWidth = max(
            scrollView.contentView.bounds.width,
            cardsWidth + horizontalPadding * 2
        )
        let targetHeight = max(
            scrollView.contentView.bounds.height,
            cardHeight + verticalPadding * 2
        )
        let targetSize = NSSize(width: targetWidth, height: targetHeight)
        if documentView.frame.size != targetSize {
            documentView.setFrameSize(targetSize)
            documentView.layoutSubtreeIfNeeded()
            stackView.layoutSubtreeIfNeeded()
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53:
            delegate?.historyPanelViewDidRequestDismiss(self)
        case 123: moveSelection(-1)
        case 124: moveSelection(1)
        case 49:
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if modifiers.subtracting([.numericPad, .function]).isEmpty {
                requestQuickLook()
            } else {
                super.keyDown(with: event)
            }
        case 51:
            if let selectedItem {
                delegate?.historyPanelView(self, didDelete: selectedItem)
            }
        case 36:
            if event.modifierFlags.contains(.shift) {
                requestPlainText()
            } else {
                activateSelected()
            }
        case 14 where event.modifierFlags.contains(.command):
            beginEditing()
        default:
            if event.modifierFlags.contains(.command),
               let character = event.charactersIgnoringModifiers,
               let number = Int(character), (1...9).contains(number) {
                delegate?.historyPanelView(self, didQuickSelectIndex: number - 1)
                return
            }
            super.keyDown(with: event)
        }
    }

    func beginEditing() {
        guard let selectedItem,
              selectedItem.contentType == .text || selectedItem.contentType == .richText else { return }
        editor?.removeFromSuperview()
        let frame = cardViews[selectedItem.id]?.frame ?? NSRect(x: 16, y: 16, width: 220, height: 130)
        let textEditor = TextCardEditor(
            frame: frame.insetBy(dx: -4, dy: -4),
            text: CardContentPresenter().displayTitle(for: selectedItem)
        )
        textEditor.onCancel = { [weak self] in
            guard let self else { return }
            self.editor = nil
            self.delegate?.historyPanelViewDidRequestDismiss(self)
        }
        textEditor.onCommit = { [weak self] newText in
            guard let self, var updated = self.selectedItem else { return }
            updated = ClipboardItem(
                id: updated.id,
                contentType: .text,
                contentData: Data(newText.utf8),
                searchText: newText,
                sourceAppBundleID: updated.sourceAppBundleID,
                sourceAppName: updated.sourceAppName,
                createdAt: updated.createdAt,
                deviceID: updated.deviceID,
                pinnedPinboardID: updated.pinnedPinboardID,
                metadata: updated.metadata
            )
            self.editor?.removeFromSuperview()
            self.editor = nil
            self.delegate?.historyPanelView(self, didCommitEdited: updated)
        }
        addSubview(textEditor)
        editor = textEditor
        window?.makeFirstResponder(textEditor)
    }

    func moveSelection(_ offset: Int) {
        guard !items.isEmpty else { return }
        guard let selectedIndex else {
            self.selectedIndex = offset < 0 ? items.count - 1 : 0
            refreshSelection(scrollToLeading: false)
            return
        }
        let nextIndex = selectedIndex + offset
        self.selectedIndex = ((nextIndex % items.count) + items.count) % items.count
        refreshSelection(scrollToLeading: false)
    }

    func select(itemID: UUID) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        selectedIndex = index
        refreshSelection(scrollToLeading: false)
    }

    private func refreshSelection(scrollToLeading: Bool) {
        for (index, item) in items.enumerated() {
            cardViews[item.id]?.isSelected = index == selectedIndex
        }
        for (index, item) in items.enumerated() {
            cardViews[item.id]?.isNeighbor = abs(index - (selectedIndex ?? 0)) == 1
        }
        updateDocumentWidth()
        documentView.layoutSubtreeIfNeeded()
        if scrollToLeading {
            scrollToOrigin()
        } else {
            scrollSelectedCardIntoView()
        }
        if let selectedItem {
            delegate?.historyPanelView(self, didSelect: selectedItem)
        }
    }

    private func scrollToOrigin() {
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 0))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func scrollSelectedCardIntoView() {
        guard let selectedIndex,
              let card = cardViews[items[selectedIndex].id] else { return }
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


    private func activateSelected() {
        guard let selectedItem else { return }
        delegate?.historyPanelView(self, didActivate: selectedItem)
    }

    private func requestPlainText() {
        guard let selectedItem else { return }
        delegate?.historyPanelView(self, didRequestPlainTextFor: selectedItem)
    }

    private func requestQuickLook() {
        guard let selectedItem,
              let url = Self.fileURL(for: selectedItem),
              let previewItem = url as QLPreviewItem? else { return }
        let panel = QLPreviewPanel.shared()
        panel?.dataSource = Self.quickLookDataSource(previewItem)
        panel?.makeKeyAndOrderFront(nil)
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

extension HistoryPanelView: @MainActor ClipboardCardViewDelegate {
    func clipboardCardViewDidTap(_ card: ClipboardCardView) {
        guard let item = card.item else { return }
        select(itemID: item.id)
        delegate?.historyPanelView(self, didActivate: item)
    }
}

private final class ShelfDocumentView: NSView {}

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
        textView.frame = bounds.insetBy(dx: 6, dy: 6)
        textView.autoresizingMask = [.width, .height]
        textView.string = text
        textView.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        addSubview(textView)
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 {
            onCommit?(textView.string)
        } else if event.keyCode == 53 {
            removeFromSuperview()
            onCancel?()
        } else {
            super.keyDown(with: event)
        }
    }
}
