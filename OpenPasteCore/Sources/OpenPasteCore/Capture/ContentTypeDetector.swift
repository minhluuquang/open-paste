#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#endif
import Foundation

public enum DetectedPasteboardContent: Sendable {
    case text(String)
    case richText(Data)
    case image(Data)
    case url(URL)
    case file(URL)
#if os(macOS)
    case color(NSColor)
#endif
}

public struct ContentTypeDetector: Sendable {
    public init() {}

    public func detect(
        changeCount: Int,
        lastChangeCount: Int,
        pasteboard: any PasteboardReading
    ) -> DetectedPasteboardContent? {
        guard changeCount != lastChangeCount else { return nil }
#if os(macOS)
        if let urlData = pasteboard.data(forType: UTType.url.identifier),
           let url = URL(dataRepresentation: urlData, relativeTo: nil) {
            return .url(url)
        }
        if let fileData = pasteboard.data(forType: UTType.fileURL.identifier),
           let url = URL(dataRepresentation: fileData, relativeTo: nil) {
            return .file(url)
        }
        if let tiffData = pasteboard.data(forType: UTType.tiff.identifier),
           NSImage(data: tiffData) != nil {
            return .image(tiffData)
        }
        if let pngData = pasteboard.data(forType: UTType.png.identifier),
           NSImage(data: pngData) != nil {
            return .image(pngData)
        }
        if let rtfData = pasteboard.data(forType: UTType.rtf.identifier),
           NSAttributedString(rtf: rtfData, documentAttributes: nil) != nil {
            return .richText(rtfData)
        }
        if let string = pasteboard.strings().first, !string.isEmpty {
            return .text(string)
        }
        return nil
#else
        _ = pasteboard
        return nil
#endif
    }
}
