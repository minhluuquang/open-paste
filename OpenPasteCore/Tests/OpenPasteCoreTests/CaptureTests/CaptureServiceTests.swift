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
        dataByType = [:]
    }

    func set(richTextData: Data) {
        changeCountValue += 1
        stringValues = []
        dataByType = [UTType.rtf.identifier: richTextData]
    }

    func set(imageData: Data) {
        changeCountValue += 1
        stringValues = []
        dataByType = [UTType.tiff.identifier: imageData]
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
    @Test func capturesChangedPlainTextExactly() throws {
        let pasteboard = MockPasteboard()
        let service = SystemCaptureService(pasteboard: pasteboard, deviceID: "test-device")
        pasteboard.set(text: "hello world")

        let item = try #require(service.captureItem())

        #expect(item.contentType == .text)
        #expect(item.contentData == Data("hello world".utf8))
        #expect(item.searchText == "hello world")
        #expect(item.deviceID == "test-device")
    }

    @Test func capturesRichTextAndExtractsSearchText() throws {
        let source = NSAttributedString(
            string: "Quarterly roadmap",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 14)]
        )
        let rtfData = try source.data(
            from: NSRange(location: 0, length: source.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        let pasteboard = MockPasteboard()
        let service = SystemCaptureService(pasteboard: pasteboard, deviceID: "test-device")
        pasteboard.set(richTextData: rtfData)

        let item = try #require(service.captureItem())

        #expect(item.contentType == .richText)
        #expect(item.contentData == rtfData)
        #expect(item.searchText == "Quarterly roadmap")
        #expect(item.deviceID == "test-device")
    }

    @Test func capturesImageBytesExactly() throws {
        let image = NSImage(size: NSSize(width: 4, height: 4))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 4, height: 4).fill()
        image.unlockFocus()
        let tiffData = try #require(image.tiffRepresentation)
        let pasteboard = MockPasteboard()
        let service = SystemCaptureService(pasteboard: pasteboard, deviceID: "test-device")
        pasteboard.set(imageData: tiffData)

        let item = try #require(service.captureItem())

        #expect(item.contentType == .image)
        #expect(item.contentData == tiffData)
        #expect(item.searchText == nil)
        #expect(item.deviceID == "test-device")
    }

    @Test func doesNotCaptureClipboardContentPresentAtStartup() {
        let pasteboard = MockPasteboard()
        pasteboard.set(text: "stable")
        let service = SystemCaptureService(pasteboard: pasteboard, deviceID: "test-device")

        #expect(service.captureItem() == nil)
    }
}
#endif
