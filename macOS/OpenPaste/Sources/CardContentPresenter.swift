import AppKit
import OpenPasteCore

struct CardContentPresenter {
    let now: Date

    init(now: Date = Date()) {
        self.now = now
    }

    func relativeTimestamp(for date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }

    func displayTitle(for item: ClipboardItem) -> String {
        switch item.contentType {
        case .text, .richText:
            return truncatedText(for: item)
        case .image:
            return "Image"
        case .url:
            return URL(string: stringValue(item))?.host() ?? "Link"
        case .color:
            return PasteService.colorHex(from: item.contentData) ?? "Color"
        case .file:
            return URL(fileURLWithPath: stringValue(item)).lastPathComponent
        }
    }

    func detailText(for item: ClipboardItem) -> String {
        switch item.contentType {
        case .text, .richText:
            return ""
        case .url:
            return stringValue(item)
        case .image:
            return ByteCountFormatter.string(fromByteCount: Int64(item.contentData.count), countStyle: .file)
        case .color:
            return item.sourceAppName ?? ""
        case .file:
            return URL(fileURLWithPath: stringValue(item)).deletingLastPathComponent().path
        }
    }

    func usesMonospacedFont(for item: ClipboardItem) -> Bool {
        guard item.contentType == .text || item.contentType == .richText else { return false }
        let text = stringValue(item)
        let markers = ["{", "}", ";", "->", "func ", "class ", "struct ", "let ", "var ", "#include"]
        return markers.contains { text.contains($0) }
    }

    func truncatedText(for item: ClipboardItem, maximumCharacters: Int = 240) -> String {
        String(stringValue(item).prefix(maximumCharacters))
    }

    func characterCount(for item: ClipboardItem) -> Int {
        stringValue(item).count
    }

    private func stringValue(_ item: ClipboardItem) -> String {
        if item.contentType == .richText,
           let attributed = NSAttributedString(rtf: item.contentData, documentAttributes: nil) {
            return attributed.string
        }
        return String(data: item.contentData, encoding: .utf8) ?? ""
    }
}
