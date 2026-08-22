import AppKit
import OpenPasteCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panelController: PanelWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let panel = PanelWindowController()
        panelController = panel
        setupStatusBarItem()
    }

    private func setupStatusBarItem() {
        let statusBar = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusBar.button {
            button.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "OpenPaste")
        }
    }
}
