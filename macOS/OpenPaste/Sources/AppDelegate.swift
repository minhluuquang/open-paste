import AppKit
import OpenPasteCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panelController: PanelWindowController?
    private var statusBarItem: NSStatusItem?
    private var pipeline: CapturePipeline?
    private var observer: PasteboardObserving?
    private var historyService: HistoryService?
    private var pasteTargetApplication: NSRunningApplication?
    private let pasteService = PasteService()

    init(storage: StorageServicing) {
        super.init()
        historyService = HistoryService(storage: storage)
        var exclusions = AppExclusionList()
        exclusions.add("com.apple.Passwords")
        pipeline = CapturePipeline(
            captureService: SystemCaptureServiceAdapter.makeService(deviceID: Host.current().localizedName ?? "unknown"),
            exclusions: exclusions,
            storage: storage
        )
        let pipeline = self.pipeline
        Task { [weak self] in
            await pipeline?.setInsertHandler {
                Task { @MainActor in self?.refreshPanelItems() }
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let panel = PanelWindowController()
        panel.panelView.delegate = self
        panelController = panel
        refreshPanelItems()
        setupStatusBarItem()
        setupMainMenu()
        registerHotKeys()
        startCaptureObserver()
        showPanel(nil)
    }

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.activeStatusIcon
        item.menu = buildStatusBarMenu()
        statusBarItem = item
    }

    private func buildStatusBarMenu() -> NSMenu {
        let menu = NSMenu()

        let togglePanel = NSMenuItem(title: "Show History Panel", action: #selector(togglePanel(_:)), keyEquivalent: "v")
        togglePanel.keyEquivalentModifierMask = [.command, .shift]
        togglePanel.target = self
        menu.addItem(togglePanel)

        let togglePause = NSMenuItem(title: "Resume Capture", action: #selector(toggleCapture(_:)), keyEquivalent: "p")
        togglePause.keyEquivalentModifierMask = [.command, .shift]
        togglePause.target = self
        menu.addItem(togglePause)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit OpenPaste", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        return menu
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let applicationMenu = NSMenu(title: "OpenPaste")
        let hidePanel = NSMenuItem(title: "Toggle History Panel", action: #selector(togglePanel(_:)), keyEquivalent: "v")
        hidePanel.keyEquivalentModifierMask = [.command, .shift]
        hidePanel.target = self
        applicationMenu.addItem(hidePanel)

        let pause = NSMenuItem(title: "Toggle Capture", action: #selector(toggleCapture(_:)), keyEquivalent: "p")
        pause.keyEquivalentModifierMask = [.command, .shift]
        pause.target = self
        applicationMenu.addItem(pause)

        applicationMenu.addItem(.separator())
        applicationMenu.addItem(NSMenuItem(title: "Quit OpenPaste", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        let applicationItem = NSMenuItem()
        applicationItem.submenu = applicationMenu
        mainMenu.addItem(applicationItem)
        NSApp.mainMenu = mainMenu
    }

    private func registerHotKeys() {
        HotKeyCenter.shared.register(keyCode: 35, modifiers: NSEvent.ModifierFlags([.command, .shift])) { [weak self] in
            Task { @MainActor in self?.toggleCapture(nil) }
        }
        HotKeyCenter.shared.register(keyCode: 9, modifiers: NSEvent.ModifierFlags([.command, .shift])) { [weak self] in
            Task { @MainActor in self?.togglePanel(nil) }
        }
    }

    private func startCaptureObserver() {
        guard let pipeline else { return }
        let observer = PasteboardObserver(interval: 0.5) { [weak pipeline] in
            guard let pipeline else { return }
            Task { await pipeline.processPasteboardChange() }
        }
        observer.start()
        self.observer = observer
    }

    @objc private func toggleCapture(_ sender: Any?) {
        guard let pipeline else { return }
        Task { @MainActor in
            let paused = await pipeline.togglePaused()
            refreshStatus(forPaused: paused)
        }
    }

    @objc private func togglePanel(_ sender: Any?) {
        if panelController?.window?.isVisible == true {
            panelController?.dismissPanel()
        } else {
            showPanel(nil)
        }
    }

    private func showPanel(_ sender: Any?) {
        if let frontmostApplication = NSWorkspace.shared.frontmostApplication,
           frontmostApplication.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            pasteTargetApplication = frontmostApplication
        }
        panelController?.showPanel()
        refreshPanelItems()
    }

    private func refreshPanelItems() {
        historyService?.reload()
        panelController?.panelView.update(items: historyService?.items ?? [])
    }

    private func activate(item: ClipboardItem, asPlainText: Bool) {
        guard pasteService.requestAccessibilityPermission() else { return }
        let targetApplication = pasteTargetApplication
        let targetProcessID: pid_t?
        if let targetApplication, !targetApplication.isTerminated {
            targetProcessID = targetApplication.processIdentifier
        } else {
            targetProcessID = nil
        }

        Task {
            // Register suppression strictly before staging: the actor hop
            // guarantees the token exists before changeCount can advance.
            await pipeline?.suppressNextCapture()
            do {
                try pasteService.stage(item, asPlainText: asPlainText)
                historyService?.touch(item.id)
                refreshPanelItems()
                NSApp.hide(nil)
                if let targetApplication, targetProcessID != nil {
                    _ = targetApplication.activate()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [pasteService] in
                    pasteService.sendCommandV(toProcessID: targetProcessID)
                }
            } catch {
                await pipeline?.cancelSuppressedCapture()
                NSLog("OpenPaste paste failed: \(error.localizedDescription)")
            }
        }
    }

    private func refreshStatus(forPaused paused: Bool) {
        statusBarItem?.button?.image = paused ? Self.pausedStatusIcon : Self.activeStatusIcon
        if let menu = statusBarItem?.menu,
           let pauseItem = menu.items.first(where: { $0.action == #selector(toggleCapture(_:)) }) {
            pauseItem.title = paused ? "Resume Capture" : "Pause Capture"
        }
    }

    private static var activeStatusIcon: NSImage? {
        NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "OpenPaste capturing")
    }

    private static var pausedStatusIcon: NSImage? {
        NSImage(systemSymbolName: "pause.circle", accessibilityDescription: "OpenPaste paused")
    }
}

extension AppDelegate: @MainActor HistoryPanelViewDelegate {
    func historyPanelView(_ view: HistoryPanelView, didSelect item: ClipboardItem) {}

    func historyPanelViewDidRequestDismiss(_ view: HistoryPanelView) {
        panelController?.dismissPanel()
    }

    func historyPanelView(_ view: HistoryPanelView, didActivate item: ClipboardItem) {
        activate(item: item, asPlainText: false)
    }

    func historyPanelView(_ view: HistoryPanelView, didRequestPlainTextFor item: ClipboardItem) {
        activate(item: item, asPlainText: true)
    }

    func historyPanelView(_ view: HistoryPanelView, didDelete item: ClipboardItem) {
        historyService?.delete(item)
        refreshPanelItems()
    }

    func historyPanelView(_ view: HistoryPanelView, didQuickSelectIndex index: Int) {
        guard historyService?.items.indices.contains(index) == true,
              let item = historyService?.items[index] else { return }
        activate(item: item, asPlainText: false)
    }

    func historyPanelView(_ view: HistoryPanelView, didCommitEdited item: ClipboardItem) {
        historyService?.update(item)
        refreshPanelItems()
    }
}
