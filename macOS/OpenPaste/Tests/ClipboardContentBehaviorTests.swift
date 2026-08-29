import AppKit
import Foundation
import OpenPasteCore
import Testing
@testable import OpenPaste

struct ClipboardContentBehaviorTests {
    @Test func plainTextCoercesRichTextToString() throws {
        let attributed = NSAttributedString(
            string: "rich text",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 14)]
        )
        let rtf = try attributed.data(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        let item = ClipboardItem(contentType: .richText, contentData: rtf, deviceID: "test")

        #expect(PasteService.plainText(for: item) == "rich text")
    }

    @Test func writesDecodableImageRepresentations() throws {
        let pngData = try #require(
            Data(
                base64Encoded:
                    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
            )
        )
        let pasteboard = NSPasteboard(name: .init("OpenPasteTests-\(UUID().uuidString)"))
        pasteboard.clearContents()
        let item = ClipboardItem(contentType: .image, contentData: pngData, deviceID: "test")

        try PasteService.write(item, to: pasteboard)

        let tiffRepresentation = try #require(pasteboard.data(forType: .tiff))
        let pngRepresentation = try #require(pasteboard.data(forType: .png))
        #expect(NSImage(data: tiffRepresentation) != nil)
        #expect(NSImage(data: pngRepresentation) != nil)
    }

    @Test func presenterFormatsColorHex() throws {
        let color = NSColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1)
        let colorData = try NSKeyedArchiver.archivedData(
            withRootObject: color,
            requiringSecureCoding: true
        )
        let item = ClipboardItem(contentType: .color, contentData: colorData, deviceID: "test")

        #expect(CardContentPresenter().presentation(for: item).title == "#FF8000")
    }

    @Test func presenterTruncatesAndDetectsCode() {
        let code = "let value = 12;\n" + String(repeating: "print(value)\n", count: 30)
        let item = ClipboardItem(
            contentType: .text,
            contentData: Data(code.utf8),
            deviceID: "test"
        )

        let presentation = CardContentPresenter().presentation(for: item)

        #expect(presentation.title == String(code.prefix(240)))
        #expect(presentation.usesMonospacedFont)
    }

    @Test func dragWriterProvidesPlainTextFallback() {
        let fallback = "https://openpaste.example"
        let item = ClipboardItem(
            contentType: .url,
            contentData: Data(fallback.utf8),
            deviceID: "test"
        )
        let writer = ClipboardPasteboardWriter(item: item)
        let types = writer.writableTypes(for: NSPasteboard(name: .drag))

        #expect(types.contains(.string))
        #expect(writer.pasteboardPropertyList(forType: .string) as? String == fallback)
    }
}
