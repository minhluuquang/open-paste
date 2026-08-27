import AppKit
import Foundation
import OpenPasteCore
import Testing
@testable import OpenPaste

struct MilestoneTwoTests {
    @Test func plainTextCoercesRichTextToString() throws {
        let attributed = NSAttributedString(string: "rich text")
        let rtf = NSAttributedString(
            string: "rich text",
            attributes: [:]
        ).rtf(from: NSRange(location: 0, length: attributed.length), documentAttributes: [:]) ?? Data()
        let item = ClipboardItem(contentType: .richText, contentData: rtf, deviceID: "test")
        #expect(PasteService.plainText(for: item) == "rich text")
    }

    @Test func writesDecodableImageRepresentations() throws {
        let pngData = Data(
            base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        )
        #expect(pngData != nil)
        guard let pngData else { return }

        let pasteboard = NSPasteboard(name: .init("OpenPasteTests-\(UUID().uuidString)"))
        pasteboard.clearContents()
        let item = ClipboardItem(contentType: .image, contentData: pngData, deviceID: "test")

        try PasteService.write(item, to: pasteboard)

        #expect(pasteboard.data(forType: .tiff).flatMap { NSImage(data: $0) } != nil)
        #expect(pasteboard.data(forType: .png) != nil)
    }

    @Test func presenterFormatsColorHex() {
        #expect(PasteService.hex(red: 1, green: 0.5, blue: 0) == "#FF8000")
    }

    @Test func presenterTruncatesAndDetectsCode() {
        let presenter = CardContentPresenter()
        let code = ClipboardItem(contentType: .text, contentData: Data("let value = 12".utf8), deviceID: "test")
        #expect(presenter.usesMonospacedFont(for: code))
        #expect(presenter.truncatedText(for: ClipboardItem(contentType: .text, contentData: Data(repeating: 97, count: 300), deviceID: "test")).count == 240)
    }

    @Test func dragWriterProvidesPlainTextFallback() {
        let item = ClipboardItem(contentType: .url, contentData: Data("https://openpaste.example".utf8), deviceID: "test")
        let writer = ClipboardPasteboardWriter(item: item)
        let types: [NSPasteboard.PasteboardType] = writer.writableTypes(for: NSPasteboard(name: .drag))
        #expect(types.contains(NSPasteboard.PasteboardType.string))
        #expect(writer.pasteboardPropertyList(forType: .string) as? String == "https://openpaste.example")
    }
}
