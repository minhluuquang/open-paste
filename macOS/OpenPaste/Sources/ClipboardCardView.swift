import AppKit
import OpenPasteCore
@preconcurrency import VisionKit

@MainActor
protocol ClipboardCardViewDelegate: AnyObject {
    func clipboardCardView(_ card: ClipboardCardView, didClickWith event: NSEvent)
    func clipboardCardViewDragItems(_ card: ClipboardCardView) -> [ClipboardItem]
    func clipboardCardViewMenu(_ card: ClipboardCardView) -> NSMenu?
}

/// Reusable 240 × 180 clipboard card guarded against stale asynchronous completions.
@MainActor
final class ClipboardCardView: NSView {
    weak var delegate: (any ClipboardCardViewDelegate)?
    private(set) var item: ClipboardItem?
    private(set) var configurationGeneration: UInt64 = 0
    var isSelected = false {
        didSet { refreshAppearance() }
    }
    var isNeighbor = false {
        didSet { refreshAppearance() }
    }
    var previewImageForTesting: NSImage? {
        imagePreviewView?.image
    }

    private var pendingDragEvent: NSEvent?
    private let headerView = NSView()
    private let typeLabel = NSTextField(labelWithString: "")
    private let thumbnailCache: ClipboardImageThumbnailCache
    private let timestampLabel = NSTextField(labelWithString: "")
    private let sourceIconView = NSImageView()
    private let previewContainer = NSView()
    private let footerLabel = NSTextField(labelWithString: "")
    private var dragSession: NSDraggingSession?
    private weak var imagePreviewView: NSImageView?
    private var thumbnailTask: Task<Void, Never>?
    private var imageAnalysisOverlayView: ImageAnalysisOverlayView?
    private var searchHighlightTask: Task<Void, Never>?
    private var searchHighlightGeneration = 0
    init(
        frame frameRect: NSRect,
        thumbnailCache: ClipboardImageThumbnailCache = .shared
    ) {
        self.thumbnailCache = thumbnailCache
        super.init(frame: frameRect)
        setup()
    }

    convenience init(item: ClipboardItem?) {
        self.init(frame: NSRect(x: 0, y: 0, width: 240, height: 180))
        guard let item else { return }
        configure(
            item: item,
            presentation: CardContentPresenter().presentation(for: item),
            generation: 0
        )
    }

    required init?(coder: NSCoder) {
        thumbnailCache = .shared
        super.init(coder: coder)
        setup()
    }

    func configure(
        item: ClipboardItem,
        presentation: ClipboardCardPresentation,
        generation: UInt64
    ) {
        prepareForReuse()
        self.item = item
        configurationGeneration = generation
        setAccessibilityLabel(presentation.accessibilityLabel)

        let sourceAppearance = ClipboardCardAppearanceCache.shared.sourceAppearance(for: item)
        let headerColor = sourceAppearance.headerColor
        headerView.layer?.backgroundColor = headerColor.cgColor
        let headerTextColor = contrastingTextColor(for: headerColor)
        typeLabel.textColor = headerTextColor
        timestampLabel.textColor = headerTextColor.withAlphaComponent(0.86)
        typeLabel.stringValue = presentation.typeName
        timestampLabel.stringValue = presentation.relativeTimestamp
        sourceIconView.image = sourceAppearance.icon
        sourceIconView.toolTip = item.sourceAppName ?? item.sourceAppBundleID ?? "Source application"
        sourceIconView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.9).cgColor
        previewContainer.layer?.backgroundColor = NSColor.white.cgColor
        footerLabel.stringValue = presentation.footer

        let title = NSTextField(labelWithString: presentation.title)
        title.textColor = NSColor.black
        title.font = presentation.usesMonospacedFont
            ? .monospacedSystemFont(ofSize: 13, weight: .regular)
            : .systemFont(ofSize: 16, weight: .regular)
        title.lineBreakMode = .byWordWrapping
        title.maximumNumberOfLines = 5

        switch item.contentType {
        case .image:
            let imageView = NSImageView()
            imageView.imageScaling = .scaleProportionallyUpOrDown
            imagePreviewView = imageView
            installPreview(imageView, fillsContent: true)
            let itemID = item.id
            thumbnailTask = Task { [weak self, weak imageView, thumbnailCache] in
                let thumbnail = await thumbnailCache.thumbnail(for: item)
                guard let self,
                      let imageView,
                      !Task.isCancelled,
                      self.item?.id == itemID,
                      self.configurationGeneration == generation else { return }
                imageView.image = thumbnail?.image
            }
        case .color:
            let swatch = NSView()
            swatch.wantsLayer = true
            swatch.layer?.backgroundColor = ClipboardCardAppearanceCache.shared
                .swatchColor(for: item)?.cgColor ?? NSColor.controlAccentColor.cgColor
            installPreview(swatch, fillsContent: true)
        case .file:
            let icon = NSImageView(
                image: ClipboardCardAppearanceCache.shared.fileIcon(for: item)
            )
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.widthAnchor.constraint(equalToConstant: 52).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 52).isActive = true
            let fileStack = NSStackView(views: [icon, title])
            fileStack.orientation = .vertical
            fileStack.alignment = .centerX
            fileStack.spacing = 8
            installPreview(fileStack)
        default:
            if !presentation.detail.isEmpty {
                let detail = NSTextField(labelWithString: presentation.detail)
                detail.font = .systemFont(ofSize: 12, weight: .regular)
                detail.textColor = NSColor.darkGray
                detail.lineBreakMode = .byTruncatingMiddle
                installPreview(NSStackView(views: [title, detail]))
            } else {
                installPreview(title)
            }
        }
        refreshAppearance()
    }

    /// Refreshes nonvisual state without tearing down the represented card hierarchy.
    func updateRepresentedItem(_ item: ClipboardItem) {
        guard self.item?.id == item.id else { return }
        self.item = item
    }

    override func prepareForReuse() {
        thumbnailTask?.cancel()
        thumbnailTask = nil
        clearImageSearchHighlight()
        pendingDragEvent = nil
        dragSession = nil
        previewContainer.subviews.forEach { $0.removeFromSuperview() }
        imagePreviewView = nil
        sourceIconView.image = nil
        typeLabel.stringValue = ""
        timestampLabel.stringValue = ""
        footerLabel.stringValue = ""
        setAccessibilityCustomActions([])
        setAccessibilityLabel("Clipboard card")
        toolTip = "Click to paste"
        item = nil
        isSelected = false
        isNeighbor = false
    }

    func configureImageSearchHighlight(
        query: ImageSearchHighlightRanges.Query,
        cache: ImageSearchHighlightCache,
        generation: Int
    ) {
        clearImageSearchHighlight()
        guard let item,
              item.contentType == .image,
              !query.isEmpty,
              let imagePreviewView else { return }

        searchHighlightGeneration = generation
        let overlay = ImageAnalysisOverlayView(frame: imagePreviewView.bounds)
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.trackingImageView = imagePreviewView
        overlay.preferredInteractionTypes = [.textSelection]
        overlay.isSupplementaryInterfaceHidden = true
        imagePreviewView.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: imagePreviewView.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: imagePreviewView.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: imagePreviewView.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: imagePreviewView.bottomAnchor),
        ])
        imageAnalysisOverlayView = overlay

        let itemID = item.id
        let imageData = item.contentData
        let cardGeneration = configurationGeneration
        searchHighlightTask = Task { [weak self, weak overlay] in
            guard let analysis = await cache.analysis(for: itemID, imageData: imageData),
                  !Task.isCancelled,
                  let self,
                  let overlay,
                  self.item?.id == itemID,
                  self.configurationGeneration == cardGeneration,
                  self.searchHighlightGeneration == generation,
                  self.imageAnalysisOverlayView === overlay else { return }
            let transcript = analysis.transcript
            overlay.analysis = analysis
            overlay.selectedRanges = ImageSearchHighlightRanges.matchingRanges(
                query: query,
                transcript: transcript
            )
            overlay.setContentsRectNeedsUpdate()
        }
    }

    func clearImageSearchHighlight() {
        searchHighlightGeneration += 1
        searchHighlightTask?.cancel()
        searchHighlightTask = nil
        imageAnalysisOverlayView?.removeFromSuperview()
        imageAnalysisOverlayView = nil
    }

    private func setup() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.backgroundColor = NSColor.white.cgColor
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        toolTip = "Click to paste"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Clipboard card")

        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.wantsLayer = true
        typeLabel.translatesAutoresizingMaskIntoConstraints = false
        typeLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        timestampLabel.translatesAutoresizingMaskIntoConstraints = false
        timestampLabel.font = .systemFont(ofSize: 12, weight: .regular)
        sourceIconView.translatesAutoresizingMaskIntoConstraints = false
        sourceIconView.imageScaling = .scaleProportionallyUpOrDown
        sourceIconView.wantsLayer = true
        sourceIconView.layer?.cornerRadius = 8
        sourceIconView.layer?.masksToBounds = true
        previewContainer.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.wantsLayer = true
        footerLabel.font = .systemFont(ofSize: 12, weight: .regular)
        footerLabel.textColor = NSColor.darkGray
        footerLabel.alignment = .right
        footerLabel.lineBreakMode = .byTruncatingTail
        footerLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(headerView)
        headerView.addSubview(typeLabel)
        headerView.addSubview(timestampLabel)
        headerView.addSubview(sourceIconView)
        addSubview(previewContainer)
        addSubview(footerLabel)
        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: topAnchor),
            headerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 58),
            typeLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 14),
            typeLabel.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 9),
            typeLabel.trailingAnchor.constraint(lessThanOrEqualTo: sourceIconView.leadingAnchor, constant: -8),
            timestampLabel.leadingAnchor.constraint(equalTo: typeLabel.leadingAnchor),
            timestampLabel.topAnchor.constraint(equalTo: typeLabel.bottomAnchor, constant: 2),
            timestampLabel.trailingAnchor.constraint(lessThanOrEqualTo: sourceIconView.leadingAnchor, constant: -8),
            sourceIconView.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -12),
            sourceIconView.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            sourceIconView.widthAnchor.constraint(equalToConstant: 42),
            sourceIconView.heightAnchor.constraint(equalToConstant: 42),
            previewContainer.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            previewContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            previewContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            previewContainer.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -4),
            footerLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            footerLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            footerLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
        ])
        refreshAppearance()
    }

    private func installPreview(_ preview: NSView, fillsContent: Bool = false) {
        previewContainer.subviews.forEach { $0.removeFromSuperview() }
        preview.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.addSubview(preview)
        if fillsContent {
            NSLayoutConstraint.activate([
                preview.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
                preview.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
                preview.topAnchor.constraint(equalTo: previewContainer.topAnchor),
                preview.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),
            ])
        } else {
            NSLayoutConstraint.activate([
                preview.centerXAnchor.constraint(equalTo: previewContainer.centerXAnchor),
                preview.centerYAnchor.constraint(equalTo: previewContainer.centerYAnchor),
                preview.leadingAnchor.constraint(greaterThanOrEqualTo: previewContainer.leadingAnchor, constant: 14),
                preview.trailingAnchor.constraint(lessThanOrEqualTo: previewContainer.trailingAnchor, constant: -14),
                preview.topAnchor.constraint(greaterThanOrEqualTo: previewContainer.topAnchor, constant: 10),
                preview.bottomAnchor.constraint(lessThanOrEqualTo: previewContainer.bottomAnchor, constant: -10),
            ])
        }
    }

    private func contrastingTextColor(for color: NSColor) -> NSColor {
        guard let color = color.usingColorSpace(.sRGB) else { return .white }
        let luminance = 0.2126 * color.redComponent
            + 0.7152 * color.greenComponent
            + 0.0722 * color.blueComponent
        return luminance > 0.72 ? .black : .white
    }

    private func refreshAppearance() {
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        layer?.borderWidth = isSelected ? 2 : 0
        layer?.shadowOpacity = 0
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let scale: CGFloat = isSelected && !reduceMotion ? 1.03 : 1
        alphaValue = isSelected ? 1 : (isNeighbor ? 0.96 : 0.9)
        layer?.transform = CATransform3DMakeScale(scale, scale, 1)
    }

    override func mouseDown(with event: NSEvent) {
        pendingDragEvent = event
    }

    override func mouseUp(with event: NSEvent) {
        pendingDragEvent = nil
        delegate?.clipboardCardView(self, didClickWith: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let item, let pendingDragEvent else { return }
        let deltaX = event.locationInWindow.x - pendingDragEvent.locationInWindow.x
        let deltaY = event.locationInWindow.y - pendingDragEvent.locationInWindow.y
        guard hypot(deltaX, deltaY) >= 6 else { return }
        let items = delegate?.clipboardCardViewDragItems(self) ?? [item]
        let draggingItems = items.enumerated().map { offset, draggedItem in
            let draggingItem = NSDraggingItem(
                pasteboardWriter: ClipboardPasteboardWriter(item: draggedItem)
            )
            let inset = CGFloat(min(offset, 3)) * 3
            draggingItem.setDraggingFrame(
                bounds.offsetBy(dx: inset, dy: -inset),
                contents: self
            )
            return draggingItem
        }
        guard !draggingItems.isEmpty else { return }
        dragSession = beginDraggingSession(
            with: draggingItems,
            event: pendingDragEvent,
            source: DragSource.shared
        )
        dragSession?.draggingFormation = .pile
        self.pendingDragEvent = nil
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        delegate?.clipboardCardViewMenu(self)
    }

    @MainActor
    final class DragSource: NSObject, NSDraggingSource {
        static let shared = DragSource()

        func draggingSession(
            _ session: NSDraggingSession,
            sourceOperationMaskFor draggingContext: NSDraggingContext
        ) -> NSDragOperation {
            draggingContext == .withinApplication ? .move : .copy
        }
    }
}
