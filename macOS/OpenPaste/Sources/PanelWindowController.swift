import AppKit

final class PanelWindowController: NSWindowController {
    let panelView = ClipboardPanelView(frame: .zero)
    var isCompact = false
    private var normalHeight: CGFloat = 250
    private var panelWidthConstraint: NSLayoutConstraint?
    private var compactHeightConstraint: NSLayoutConstraint?
    private var resizeHandle: PanelResizeHandleView?

    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 250),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.becomesKeyOnlyIfNeeded = false
        panel.level = .floating
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true

        super.init(window: panel)
        setupContent()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupContent() {
        guard let window else { return }
        let panelBackground = NSVisualEffectView()
        panelBackground.material = .hudWindow
        panelBackground.blendingMode = .behindWindow
        panelBackground.state = .active
        panelBackground.wantsLayer = true
        panelBackground.layer?.cornerRadius = 12
        panelBackground.layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        panelBackground.layer?.masksToBounds = true
        panelBackground.translatesAutoresizingMaskIntoConstraints = true
        panelBackground.autoresizingMask = [.width, .height]
        panelView.translatesAutoresizingMaskIntoConstraints = false
        panelBackground.addSubview(panelView)
        let resizeHandle = PanelResizeHandleView()
        resizeHandle.translatesAutoresizingMaskIntoConstraints = false
        panelBackground.addSubview(resizeHandle)
        window.contentView = panelBackground
        let panelWidthConstraint = panelView.widthAnchor.constraint(equalToConstant: window.frame.width)
        panelWidthConstraint.isActive = true
        self.panelWidthConstraint = panelWidthConstraint
        let compactHeight = panelView.heightAnchor.constraint(equalToConstant: 60)
        compactHeight.isActive = false
        compactHeightConstraint = compactHeight
        NSLayoutConstraint.activate([
            panelView.topAnchor.constraint(equalTo: panelBackground.topAnchor),
            panelView.leadingAnchor.constraint(equalTo: panelBackground.leadingAnchor),
            panelView.trailingAnchor.constraint(equalTo: panelBackground.trailingAnchor),
            panelView.bottomAnchor.constraint(equalTo: panelBackground.bottomAnchor),
            resizeHandle.topAnchor.constraint(equalTo: panelBackground.topAnchor),
            resizeHandle.leadingAnchor.constraint(equalTo: panelBackground.leadingAnchor),
            resizeHandle.trailingAnchor.constraint(equalTo: panelBackground.trailingAnchor),
            resizeHandle.heightAnchor.constraint(equalToConstant: 10),
        ])
        resizeHandle.onResize = { [weak self] height in self?.resize(height: height) }
        resizeHandle.onDoubleClick = { [weak self] in self?.toggleCompactMode() }
        self.resizeHandle = resizeHandle
    }

    func showPanel() {
        window?.makeKeyAndOrderFront(nil)
        positionOnActiveScreen()
        window?.makeFirstResponder(panelView)
    }

    func maintainFullWidth() {
        window?.contentView?.layoutSubtreeIfNeeded()
        positionOnActiveScreen()
    }

    func dismissPanel() {
        window?.orderOut(nil)
    }

    func toggleCompactMode() {
        isCompact.toggle()
        if isCompact {
            compactHeightConstraint?.isActive = true
            panelView.isHidden = true
        } else {
            compactHeightConstraint?.isActive = false
            panelView.isHidden = false
        }
        positionOnActiveScreen()
    }

    func resize(height: CGFloat) {
        guard let screen = window?.screen ?? NSScreen.main,
              let frame = window?.frame else { return }
        let maxHeight = screen.visibleFrame.height / 2
        let newHeight = min(max(height, 60), maxHeight)
        window?.setFrame(
            NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: newHeight),
            display: true
        )
        if !isCompact {
            normalHeight = newHeight
        }
    }
    private func positionOnActiveScreen() {
        guard let window, let screen = NSScreen.main else { return }
        let visibleFrame = screen.visibleFrame
        let height = isCompact ? 60 : min(normalHeight, visibleFrame.height / 2)
        let width = visibleFrame.width
        window.minSize = NSSize(width: width, height: 60)
        window.maxSize = NSSize(width: width, height: visibleFrame.height / 2)
        panelWidthConstraint?.constant = width
        window.setFrame(
            NSRect(x: visibleFrame.minX, y: visibleFrame.minY, width: width, height: height),
            display: true
        )
        window.setContentSize(NSSize(width: width, height: height))
    }
}

final class PanelResizeHandleView: NSView {
    var onResize: ((CGFloat) -> Void)?
    var onDoubleClick: (() -> Void)?
    private var initialMouseY: CGFloat?
    private var initialHeight: CGFloat?

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeUpDown)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        initialMouseY = NSEvent.mouseLocation.y
        initialHeight = window?.frame.height
    }

    override func mouseDragged(with event: NSEvent) {
        guard let initialMouseY, let initialHeight else { return }
        onResize?(initialHeight + NSEvent.mouseLocation.y - initialMouseY)
    }
}
