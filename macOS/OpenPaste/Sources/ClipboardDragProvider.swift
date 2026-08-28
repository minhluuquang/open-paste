import AppKit
import OpenPasteCore

extension NSPasteboard.PasteboardType {
    static let openPasteClipboardItemID = NSPasteboard.PasteboardType("io.openpaste.clipboard-item-id")
    static let openPastePinboardID = NSPasteboard.PasteboardType("io.openpaste.pinboard-id")
}

enum ClipboardDragProvider {
    static func makePasteboard(for item: ClipboardItem) -> NSPasteboard {
        let pasteboard = NSPasteboard(name: .drag)
        pasteboard.clearContents()
        if let text = PasteService.plainText(for: item) {
            pasteboard.setString(text, forType: .string)
        }
        if case .file = item.contentType,
           let raw = String(data: item.contentData, encoding: .utf8),
           let url = URL(string: raw) {
            pasteboard.clearContents()
            pasteboard.writeObjects([url as NSURL])
        }
        return pasteboard
    }
}

final class ClipboardPasteboardWriter: NSObject, NSPasteboardWriting {
    private let item: ClipboardItem

    init(item: ClipboardItem) {
        self.item = item
    }

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        var types: [NSPasteboard.PasteboardType] = [.openPasteClipboardItemID, .string]
        switch item.contentType {
        case .richText: types.append(.rtf)
        case .image: types.append(.tiff)
        case .file: types = [.openPasteClipboardItemID, .fileURL]
        default: break
        }
        return types
    }

    func pasteboardPropertyList(
        forType type: NSPasteboard.PasteboardType
    ) -> Any? {
        switch type {
        case .openPasteClipboardItemID:
            return item.id.uuidString
        case .string:
            return PasteService.plainText(for: item)
        case .rtf:
            return item.contentType == .richText ? item.contentData : nil
        case .tiff:
            return item.contentType == .image ? item.contentData : nil
        case .fileURL:
            guard case .file = item.contentType,
                  let raw = String(data: item.contentData, encoding: .utf8),
                  let url = URL(string: raw) else { return nil }
            return url.absoluteString
        default:
            return nil
        }
    }
}

final class PinboardPasteboardWriter: NSObject, NSPasteboardWriting {
    private let pinboardID: UUID

    init(pinboardID: UUID) {
        self.pinboardID = pinboardID
    }

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        [.openPastePinboardID]
    }

    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == .openPastePinboardID ? pinboardID.uuidString : nil
    }
}
