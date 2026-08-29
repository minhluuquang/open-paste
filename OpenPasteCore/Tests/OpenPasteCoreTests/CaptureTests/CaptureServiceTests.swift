import Foundation
import Testing
#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#endif
@testable import OpenPasteCore

#if os(macOS)
final class MockPasteboard: PasteboardReading, @unchecked Sendable {
    var changeCountValue = 0
    var dataByType: [String: Data] = [:]
    var stringValues: [String] = []

    func set(text: String) {
        changeCountValue += 1
        stringValues = [text]
        dataByType[UTType.plainText.identifier] = Data(text.utf8)
    }

    func set(url: URL) {
        changeCountValue += 1
        dataByType[UTType.url.identifier] = try? url.bookmarkData()
        stringValues = [url.absoluteString]
    }

    func set(imageData: Data) {
        changeCountValue += 1
        dataByType[UTType.tiff.identifier] = imageData
    }

    var changeCount: Int { changeCountValue }

    func data(forType type: String) -> Data? { dataByType[type] }
    func strings() -> [String] { stringValues }
    func color() -> NSColor? { nil }
    func image() -> NSImage? {
        guard let tiffData = data(forType: UTType.tiff.identifier) else { return nil }
        return NSImage(data: tiffData)
    }
}

struct CaptureServiceTests {
    @Test func capturesPlainTextWithMetadata() {
        let pasteboard = MockPasteboard()
        pasteboard.set(text: "hello world")
        let service = SystemCaptureService(pasteboard: pasteboard, deviceID: "test")
        _ = service.captureItem()
        pasteboard.set(text: "second copy")

        let item = service.captureItem()
        #expect(item != nil)
        #expect(item?.contentType == .text)
        #expect(item?.searchText == "second copy")
        #expect(item?.deviceID == "test")
        #expect(item?.metadata["byteSize"] != nil)
    }

    @Test func sameChangeCountReturnsNil() {
        let pasteboard = MockPasteboard()
        pasteboard.set(text: "stable")
        let service = SystemCaptureService(pasteboard: pasteboard, deviceID: "test")
        _ = service.captureItem()
        #expect(service.captureItem() == nil)
    }

    @Test func repeatedContentWithNewChangeCountCreatesSingleHistoryEntry() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("openpaste-dedupe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storage = try SQLiteStorage(path: directory.appendingPathComponent("history.sqlite").path)
        try storage.insert(ClipboardItem(contentType: .text, contentData: Data("same".utf8), deviceID: "test"))
        try storage.insert(ClipboardItem(contentType: .text, contentData: Data("other".utf8), deviceID: "test"))
        try storage.insert(ClipboardItem(contentType: .text, contentData: Data("same".utf8), deviceID: "test"))

        #expect(try storage.count() == 2)
    }

    @Test func extractsPlainSearchTextFromRichTextPayload() throws {
        let source = NSAttributedString(
            string: "Quarterly roadmap",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 14)]
        )
        let rtfData = try source.data(
            from: NSRange(location: 0, length: source.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )

        let item = SystemCaptureService.makeItem(
            from: .richText(rtfData),
            deviceID: "test"
        )

        #expect(item?.contentType == .richText)
        #expect(item?.contentData == rtfData)
        #expect(item?.searchText == "Quarterly roadmap")
    }

    @Test func capturesImageContent() {
        let image = NSImage(size: NSSize(width: 4, height: 4))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 4, height: 4).fill()
        image.unlockFocus()
        guard let tiffData = image.tiffRepresentation else {
            Issue.record("Failed to create TIFF test data")
            return
        }

        let pasteboard = MockPasteboard()
        pasteboard.set(imageData: tiffData)
        let detector = ContentTypeDetector()
        let detected = detector.detect(
            changeCount: pasteboard.changeCount,
            lastChangeCount: pasteboard.changeCount - 1,
            pasteboard: pasteboard
        )
        guard case .image(let data)? = detected else {
            Issue.record("Expected image detection")
            return
        }
        #expect(!data.isEmpty)
    }
}
#endif
