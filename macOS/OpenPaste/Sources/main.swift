import AppKit

import OpenPasteCore

let app = NSApplication.shared
do {
    let applicationSupport = try FileManager.default.url(
        for: .applicationSupportDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
    )
    let databasePath = applicationSupport.appendingPathComponent("OpenPaste/history.sqlite").path
    let delegate = AppDelegate(storage: try SQLiteStorage(path: databasePath))
    app.delegate = delegate
} catch {
    NSLog("OpenPaste failed to initialize SQLite storage: \(error.localizedDescription)")
    exit(1)
}
app.run()
