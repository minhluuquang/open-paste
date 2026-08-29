import AppKit

import OpenPasteCore

let app = NSApplication.shared
let appDelegate: AppDelegate
do {
    let databasePath: String
    if let isolatedDatabasePath = ProcessInfo.processInfo.environment["OPENPASTE_DATABASE_PATH"],
       !isolatedDatabasePath.isEmpty {
        databasePath = isolatedDatabasePath
    } else {
        let applicationSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        databasePath = applicationSupport.appendingPathComponent("OpenPaste/history.sqlite").path
    }
    appDelegate = AppDelegate(storage: try SQLiteStorage(path: databasePath))
    app.delegate = appDelegate
} catch {
    NSLog("OpenPaste failed to initialize SQLite storage: \(error.localizedDescription)")
    exit(1)
}
app.run()
