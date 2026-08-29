import AppKit
import Foundation
import OpenPasteCore
import Testing

/// Seeds the deterministic mixed-content database used by panel performance traces.
struct PanelPerformanceFixture {
    static let historyItemCount = 200
    static let pinboardCount = 8
    static let itemsPerPinboard = 25

    static func seedDatabase(at path: String) throws {
        let storage = try SQLiteStorage(path: path)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        var historyItemIDs: [UUID] = []
        historyItemIDs.reserveCapacity(historyItemCount)

        for index in 0..<historyItemCount {
            let item = ClipboardItem(
                contentType: .text,
                contentData: Data("Performance fixture text item \(index)".utf8),
                searchText: "Performance fixture text item \(index)",
                sourceAppBundleID: index.isMultiple(of: 2) ? "com.apple.TextEdit" : "com.apple.Notes",
                sourceAppName: index.isMultiple(of: 2) ? "TextEdit" : "Notes",
                createdAt: baseDate.addingTimeInterval(TimeInterval(index)),
                deviceID: "performance-fixture"
            )
            try storage.insert(item)
            historyItemIDs.append(item.id)
        }

        for pinboardIndex in 0..<pinboardCount {
            let lowerBound = pinboardIndex * itemsPerPinboard
            let upperBound = lowerBound + itemsPerPinboard
            _ = try storage.createPinboard(
                name: "Performance Board \(pinboardIndex + 1)",
                colorIndex: pinboardIndex,
                containing: Array(historyItemIDs[lowerBound..<upperBound])
            )
        }

        for item in try mixedContentItems(baseDate: baseDate) {
            try storage.insert(item)
        }
    }

    private static func mixedContentItems(baseDate: Date) throws -> [ClipboardItem] {
        guard let pngData = Data(
            base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ) else {
            throw FixtureError.invalidPNG
        }
        let attributedText = NSAttributedString(
            string: "Rich text performance fixture",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 15)]
        )
        let richTextData = try attributedText.data(
            from: NSRange(location: 0, length: attributedText.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        let colorData = try NSKeyedArchiver.archivedData(
            withRootObject: NSColor(deviceRed: 0.2, green: 0.4, blue: 0.8, alpha: 1),
            requiringSecureCoding: true
        )
        let fixtures: [(ContentType, Data, String)] = [
            (.image, pngData, "Blue pixel image"),
            (.richText, richTextData, "Rich text performance fixture"),
            (.url, Data("https://example.com/openpaste-performance".utf8), "OpenPaste performance URL"),
            (.file, Data("/tmp/OpenPaste Performance Fixture.txt".utf8), "OpenPaste Performance Fixture.txt"),
            (.color, colorData, "Blue color swatch"),
            (.text, Data("Mixed fixture plain text".utf8), "Mixed fixture plain text"),
        ]
        return fixtures.enumerated().map { index, fixture in
            ClipboardItem(
                contentType: fixture.0,
                contentData: fixture.1,
                searchText: fixture.2,
                sourceAppBundleID: "com.openpaste.performance-fixture",
                sourceAppName: "Performance Fixture",
                createdAt: baseDate.addingTimeInterval(TimeInterval(historyItemCount + index)),
                deviceID: "performance-fixture"
            )
        }
    }

    private enum FixtureError: Error {
        case invalidPNG
    }
}

struct PanelPerformanceFixtureTests {
    @Test func seedsExpectedHistoryBoardsAndMixedContent() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("openpaste-panel-performance-\(UUID().uuidString)", isDirectory: true)
        let databasePath = directory.appendingPathComponent("history.sqlite").path
        try PanelPerformanceFixture.seedDatabase(at: databasePath)
        let storage = try SQLiteStorage(path: databasePath)

        #expect(try storage.fetchHistoryItems().count == PanelPerformanceFixture.historyItemCount + 6)
        let pinboards = try storage.fetchPinboards()
        #expect(pinboards.count == PanelPerformanceFixture.pinboardCount)
        for pinboard in pinboards {
            #expect(try storage.fetchPinboardItems(pinboardID: pinboard.id).count == PanelPerformanceFixture.itemsPerPinboard)
        }
        #expect(Set(try storage.fetchHistoryItems().map(\.contentType)) == Set(ContentType.allCasesForPerformanceFixture))
    }

    @Test func seedsDatabaseAtEnvironmentPathWhenRequested() throws {
        guard let databasePath = ProcessInfo.processInfo.environment["OPENPASTE_DATABASE_PATH"],
              !databasePath.isEmpty else { return }
        try PanelPerformanceFixture.seedDatabase(at: databasePath)
        #expect(try SQLiteStorage(path: databasePath).count() == PanelPerformanceFixture.historyItemCount + 6)
    }
}

private extension ContentType {
    static let allCasesForPerformanceFixture: [ContentType] = [
        .text,
        .richText,
        .image,
        .url,
        .color,
        .file,
    ]
}
