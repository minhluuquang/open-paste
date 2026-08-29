import AppKit

final class PanelWindowController: NSWindowController, NSWindowDelegate {
    let panelView = ClipboardPanelView(frame: .zero)
    var onPanelDidRequestDismiss: (() -> Void)?
    private static let fixedPanelHeight: CGFloat = 295
    private var panelWidthConstraint: NSLayoutConstraint?

    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: Self.fixedPanelHeight),
            styleMask: [.titled, .fullSizeContentView],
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
        panel.delegate = self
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
        window.contentView = panelBackground
        let panelWidthConstraint = panelView.widthAnchor.constraint(equalToConstant: window.frame.width)
        panelWidthConstraint.isActive = true
        self.panelWidthConstraint = panelWidthConstraint
        NSLayoutConstraint.activate([
            panelView.topAnchor.constraint(equalTo: panelBackground.topAnchor),
            panelView.leadingAnchor.constraint(equalTo: panelBackground.leadingAnchor),
            panelView.trailingAnchor.constraint(equalTo: panelBackground.trailingAnchor),
            panelView.bottomAnchor.constraint(equalTo: panelBackground.bottomAnchor),
        ])
    }

    func showPanel() {
        positionOnActiveScreen()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(panelView)
    }

    func maintainFullWidth() {
        window?.contentView?.layoutSubtreeIfNeeded()
        positionOnActiveScreen()
    }

    func dismissPanel() {
        window?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        Task { @MainActor [weak self] in
            guard let self,
                  let panel = window,
                  panel.isVisible,
                  !panelOwnsKeyWindow(panel) else {
                return
            }
            requestPanelDismissal()
        }
    }

    private func requestPanelDismissal() {
        if let onPanelDidRequestDismiss {
            onPanelDidRequestDismiss()
        } else {
            dismissPanel()
        }
    }

    private func panelOwnsKeyWindow(_ panel: NSWindow) -> Bool {
        guard let keyWindow = NSApp.keyWindow, keyWindow.isKeyWindow else { return false }
        var candidate: NSWindow? = keyWindow
        while let window = candidate {
            if window === panel {
                return true
            }
            candidate = window.parent
        }
        return false
    }

    private func positionOnActiveScreen() {
        guard let window, let screen = NSScreen.main else { return }
        let visibleFrame = screen.visibleFrame
        let height = min(Self.fixedPanelHeight, visibleFrame.height)
        let width = visibleFrame.width
        let fixedSize = NSSize(width: width, height: height)
        window.minSize = fixedSize
        window.maxSize = fixedSize
        panelWidthConstraint?.constant = width
        window.setFrame(
            NSRect(x: visibleFrame.minX, y: visibleFrame.minY, width: width, height: height),
            display: true
        )
        window.setContentSize(fixedSize)
    }
}
