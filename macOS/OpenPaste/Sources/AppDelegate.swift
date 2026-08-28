import AppKit
import OpenPasteCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panelController: PanelWindowController?
    private var statusBarItem: NSStatusItem?
    private var pipeline: CapturePipeline?
    private var observer: PasteboardObserving?
    private var clipboardLibrary: ClipboardLibraryService?
    private var collectionSelection = ClipboardCollectionSelection.history
    private var pasteTargetApplication: NSRunningApplication?
    private let pasteService = PasteService()

    init(storage: StorageServicing) {
        super.init()
        clipboardLibrary = ClipboardLibraryService(storage: storage)
        var exclusions = AppExclusionList()
        exclusions.add("com.apple.Passwords")
        pipeline = CapturePipeline(
            captureService: SystemCaptureServiceAdapter.makeService(
                deviceID: Host.current().localizedName ?? "unknown"
            ),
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
        let togglePanel = NSMenuItem(
            title: "Show Clipboard Panel",
            action: #selector(togglePanel(_:)),
            keyEquivalent: "v"
        )
        togglePanel.keyEquivalentModifierMask = [.command, .shift]
        togglePanel.target = self
        menu.addItem(togglePanel)

        let togglePause = NSMenuItem(
            title: "Resume Capture",
            action: #selector(toggleCapture(_:)),
            keyEquivalent: "p"
        )
        togglePause.keyEquivalentModifierMask = [.command, .shift]
        togglePause.target = self
        menu.addItem(togglePause)

        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(
                title: "Quit OpenPaste",
                action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"
            )
        )
        return menu
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let applicationMenu = NSMenu(title: "OpenPaste")
        let hidePanel = NSMenuItem(
            title: "Toggle Clipboard Panel",
            action: #selector(togglePanel(_:)),
            keyEquivalent: "v"
        )
        hidePanel.keyEquivalentModifierMask = [.command, .shift]
        hidePanel.target = self
        applicationMenu.addItem(hidePanel)

        let pause = NSMenuItem(
            title: "Toggle Capture",
            action: #selector(toggleCapture(_:)),
            keyEquivalent: "p"
        )
        pause.keyEquivalentModifierMask = [.command, .shift]
        pause.target = self
        applicationMenu.addItem(pause)

        applicationMenu.addItem(.separator())
        applicationMenu.addItem(
            NSMenuItem(
                title: "Quit OpenPaste",
                action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"
            )
        )
        let applicationItem = NSMenuItem()
        applicationItem.submenu = applicationMenu
        mainMenu.addItem(applicationItem)
        NSApp.mainMenu = mainMenu
    }

    private func registerHotKeys() {
        HotKeyCenter.shared.register(
            keyCode: 35,
            modifiers: NSEvent.ModifierFlags([.command, .shift])
        ) { [weak self] in
            Task { @MainActor in self?.toggleCapture(nil) }
        }
        HotKeyCenter.shared.register(
            keyCode: 9,
            modifiers: NSEvent.ModifierFlags([.command, .shift])
        ) { [weak self] in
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

    private func refreshPanelItems(reloadLibrary: Bool = true) {
        guard let clipboardLibrary else { return }
        if reloadLibrary {
            clipboardLibrary.reload()
        }
        if case .pinboard(let pinboardID) = collectionSelection,
           !clipboardLibrary.pinboards.contains(where: { $0.id == pinboardID }) {
            collectionSelection = .history
        }
        do {
            try clipboardLibrary.loadItems(for: collectionSelection)
        } catch {
            NSLog("OpenPaste clipboard collection load failed: \(error.localizedDescription)")
            collectionSelection = .history
        }
        panelController?.panelView.update(
            historyItems: clipboardLibrary.historyItems,
            pinboards: clipboardLibrary.pinboards,
            selection: collectionSelection,
            displayedItems: clipboardLibrary.items(for: collectionSelection)
        )
        panelController?.maintainFullWidth()
    }

    private func selectCollection(_ selection: ClipboardCollectionSelection) {
        collectionSelection = selection
        refreshPanelItems(reloadLibrary: false)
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
            await pipeline?.suppressNextCapture()
            do {
                try pasteService.stage(item, asPlainText: asPlainText)
                try clipboardLibrary?.touch(item)
                refreshPanelItems(reloadLibrary: false)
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

extension AppDelegate: ClipboardPanelViewDelegate {
    func clipboardPanelView(_ view: ClipboardPanelView, didFocus item: ClipboardItem) {}

    func clipboardPanelViewDidRequestDismiss(_ view: ClipboardPanelView) {
        panelController?.dismissPanel()
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didActivate item: ClipboardItem) {
        activate(item: item, asPlainText: false)
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didRequestPlainTextFor item: ClipboardItem) {
        activate(item: item, asPlainText: true)
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didDeleteItems itemIDs: [UUID]) throws {
        try clipboardLibrary?.deleteItems(itemIDs)
        refreshPanelItems(reloadLibrary: false)
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didQuickSelect item: ClipboardItem) {
        activate(item: item, asPlainText: false)
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didCommitEdited item: ClipboardItem) throws {
        try clipboardLibrary?.update(item)
        refreshPanelItems(reloadLibrary: false)
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didSelect collection: ClipboardCollectionSelection) {
        selectCollection(collection)
    }

    func clipboardPanelView(_ view: ClipboardPanelView, didRequestCollectionCycle offset: Int) {
        let collections: [ClipboardCollectionSelection] = [.history]
            + (clipboardLibrary?.pinboards.map { .pinboard($0.id) } ?? [])
        guard !collections.isEmpty else { return }
        let currentIndex = collections.firstIndex(of: collectionSelection) ?? 0
        let nextIndex = ((currentIndex + offset) % collections.count + collections.count) % collections.count
        selectCollection(collections[nextIndex])
    }

    func clipboardPanelView(
        _ view: ClipboardPanelView,
        perform action: ClipboardPanelPinboardAction
    ) throws -> Pinboard? {
        guard let clipboardLibrary else { return nil }
        let result: Pinboard?
        switch action {
        case .create(let name, let colorIndex, let itemIDs):
            let pinboard = try clipboardLibrary.createPinboard(
                name: name,
                colorIndex: colorIndex,
                containing: itemIDs
            )
            collectionSelection = .pinboard(pinboard.id)
            try clipboardLibrary.loadItems(for: collectionSelection)
            result = pinboard
        case .update(let id, let name, let colorIndex):
            try clipboardLibrary.updatePinboard(id: id, name: name, colorIndex: colorIndex)
            result = nil
        case .deletePinboard(let id):
            try clipboardLibrary.deletePinboardAndItems(id: id)
            collectionSelection = .history
            result = nil
        case .movePinboard(let id, let index):
            try clipboardLibrary.movePinboard(id: id, to: index)
            result = nil
        case .moveItems(let itemIDs, let pinboardID, let index):
            try clipboardLibrary.moveItems(itemIDs, toPinboard: pinboardID, at: index)
            result = nil
        case .unpinItems(let itemIDs):
            try clipboardLibrary.unpinItems(itemIDs)
            result = nil
        }
        refreshPanelItems(reloadLibrary: false)
        return result
    }
}
