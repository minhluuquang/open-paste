import AppKit
import OpenPasteCore

@MainActor
protocol ClipboardCardViewDelegate: AnyObject {
    func clipboardCardView(_ card: ClipboardCardView, didClickWith event: NSEvent)
    func clipboardCardViewDragItems(_ card: ClipboardCardView) -> [ClipboardItem]
    func clipboardCardViewMenu(_ card: ClipboardCardView) -> NSMenu?
}

final class ClipboardCardView: NSView {
    weak var delegate: (any ClipboardCardViewDelegate)?
    let item: ClipboardItem?
    var isSelected = false {
        didSet { refreshAppearance() }
    }
    var isNeighbor = false {
        didSet { refreshAppearance() }
    }

    private var pendingDragEvent: NSEvent?
    private let presenter = CardContentPresenter()
    private let headerView = NSView()
    private let typeLabel = NSTextField(labelWithString: "")
    private let timestampLabel = NSTextField(labelWithString: "")
    private let sourceIconView = NSImageView()
    private let previewContainer = NSView()
    private let footerLabel = NSTextField(labelWithString: "")
    private var dragSession: NSDraggingSession?
    init(item: ClipboardItem?) {
        self.item = item
        super.init(frame: NSRect(x: 0, y: 0, width: 240, height: 180))
        setup()
    }

    required init?(coder: NSCoder) {
        self.item = nil
        super.init(coder: coder)
        setup()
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
        setAccessibilityLabel(accessibilityText())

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
            widthAnchor.constraint(equalToConstant: 240),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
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
        renderPreview()
        refreshAppearance()
    }

    private func renderPreview() {
        guard let item else { return }

        let headerColor = sourceAppColor(for: item)
        headerView.layer?.backgroundColor = headerColor.cgColor
        let headerTextColor = contrastingTextColor(for: headerColor)
        typeLabel.textColor = headerTextColor
        timestampLabel.textColor = headerTextColor.withAlphaComponent(0.86)
        typeLabel.stringValue = typeName(for: item)
        timestampLabel.stringValue = presenter.relativeTimestamp(for: item.createdAt)
        sourceIconView.image = sourceAppIcon(for: item)
        sourceIconView.toolTip = item.sourceAppName ?? item.sourceAppBundleID ?? "Source application"
        sourceIconView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.9).cgColor
        previewContainer.layer?.backgroundColor = NSColor.white.cgColor

        let title = NSTextField(labelWithString: presenter.displayTitle(for: item))
        title.textColor = NSColor.black
        title.font = presenter.usesMonospacedFont(for: item)
            ? .monospacedSystemFont(ofSize: 13, weight: .regular)
            : .systemFont(ofSize: 16, weight: .regular)
        title.lineBreakMode = .byWordWrapping
        title.maximumNumberOfLines = 5

        switch item.contentType {
        case .image:
            let imageView = NSImageView(image: NSImage(data: item.contentData) ?? NSImage())
            imageView.imageScaling = .scaleProportionallyUpOrDown
            installPreview(imageView, fillsContent: true)
        case .color:
            let swatch = NSView()
            swatch.wantsLayer = true
            swatch.layer?.backgroundColor = swatchColor(for: item)?.cgColor ?? NSColor.controlAccentColor.cgColor
            installPreview(swatch, fillsContent: true)
        case .file:
            let icon = NSImageView(image: workspaceIcon(for: item))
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
            let detailText = presenter.detailText(for: item)
            if !detailText.isEmpty {
                let detail = NSTextField(labelWithString: detailText)
                detail.font = .systemFont(ofSize: 12, weight: .regular)
                detail.textColor = NSColor.darkGray
                detail.lineBreakMode = .byTruncatingMiddle
                installPreview(NSStackView(views: [title, detail]))
            } else {
                installPreview(title)
            }
        }

        footerLabel.stringValue = footerText(for: item)
    }

    private func swatchColor(for item: ClipboardItem) -> NSColor? {
        guard let data = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: item.contentData) else {
            return nil
        }
        return data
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

    private func footerText(for item: ClipboardItem) -> String {
        switch item.contentType {
        case .text, .richText:
            return "\(presenter.characterCount(for: item)) characters"
        case .image:
            guard let image = NSImage(data: item.contentData),
                  let representation = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first else {
                return "Image"
            }
            return "\(representation.pixelsWide) × \(representation.pixelsHigh)"
        case .url:
            return presenter.detailText(for: item)
        case .file:
            return URL(fileURLWithPath: String(data: item.contentData, encoding: .utf8) ?? "").lastPathComponent
        case .color:
            return PasteService.colorHex(from: item.contentData) ?? "Color"
        }
    }

    private func accessibilityText() -> String {
        guard let item else { return "Clipboard card" }
        let source = item.sourceAppName ?? "Unknown application"
        return "\(typeName(for: item)) clipboard item from \(source), \(presenter.relativeTimestamp(for: item.createdAt)): \(presenter.displayTitle(for: item))"
    }

    private func typeName(for item: ClipboardItem) -> String {
        switch item.contentType {
        case .text: return "Text"
        case .richText: return "Rich Text"
        case .image: return "Image"
        case .url: return "URL"
        case .color: return "Color"
        case .file: return "File"
        }
    }

    private func sourceAppIcon(for item: ClipboardItem) -> NSImage {
        guard let bundleIdentifier = item.sourceAppBundleID,
              let applicationURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return NSImage(named: NSImage.applicationIconName) ?? NSImage(size: NSSize(width: 32, height: 32))
        }
        return NSWorkspace.shared.icon(forFile: applicationURL.path)
    }

    private func sourceAppColor(for item: ClipboardItem) -> NSColor {
        let icon = sourceAppIcon(for: item)
        guard let cgImage = icon.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return .controlAccentColor
        }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        let xStep = max(1, bitmap.pixelsWide / 24)
        let yStep = max(1, bitmap.pixelsHigh / 24)
        var redTotal: CGFloat = 0
        var greenTotal: CGFloat = 0
        var blueTotal: CGFloat = 0
        var totalWeight: CGFloat = 0

        for y in stride(from: 0, to: bitmap.pixelsHigh, by: yStep) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: xStep) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let red = color.redComponent
                let green = color.greenComponent
                let blue = color.blueComponent
                let maximum = max(red, green, blue)
                let minimum = min(red, green, blue)
                let saturation = maximum - minimum
                let weight = saturation * color.alphaComponent
                guard weight > 0.08, maximum > 0.12 else { continue }
                redTotal += red * weight
                greenTotal += green * weight
                blueTotal += blue * weight
                totalWeight += weight
            }
        }

        guard totalWeight > 0 else { return .controlAccentColor }
        let average = NSColor(
            calibratedRed: redTotal / totalWeight,
            green: greenTotal / totalWeight,
            blue: blueTotal / totalWeight,
            alpha: 1
        )
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return NSColor(
            calibratedHue: hue,
            saturation: min(0.9, max(0.45, saturation * 1.3)),
            brightness: min(0.88, max(0.55, brightness * 0.9)),
            alpha: 1
        )
    }

    private func contrastingTextColor(for color: NSColor) -> NSColor {
        guard let color = color.usingColorSpace(.sRGB) else { return .white }
        let luminance = 0.2126 * color.redComponent
            + 0.7152 * color.greenComponent
            + 0.0722 * color.blueComponent
        return luminance > 0.72 ? .black : .white
    }
    private func workspaceIcon(for item: ClipboardItem) -> NSImage {
        let path = String(data: item.contentData, encoding: .utf8) ?? ""
        return NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: path).path)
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

    func scrollToVisible() {
        guard let superview else { return }
        _ = superview.scrollToVisible(convert(bounds, to: superview))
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
            let draggingItem = NSDraggingItem(pasteboardWriter: ClipboardPasteboardWriter(item: draggedItem))
            let inset = CGFloat(min(offset, 3)) * 3
            draggingItem.setDraggingFrame(bounds.offsetBy(dx: inset, dy: -inset), contents: self)
            return draggingItem
        }
        guard !draggingItems.isEmpty else { return }
        dragSession = beginDraggingSession(with: draggingItems, event: pendingDragEvent, source: DragSource.shared)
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
