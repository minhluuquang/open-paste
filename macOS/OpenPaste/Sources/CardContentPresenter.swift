import AppKit
import ImageIO
import OpenPasteCore

/// Precomputed strings and font choices used to configure one reusable clipboard card.
struct ClipboardCardPresentation: Sendable {
    let typeName: String
    let relativeTimestamp: String
    let title: String
    let detail: String
    let usesMonospacedFont: Bool
    let footer: String
    let accessibilityLabel: String
}

struct CardContentPresenter {
    private static let relativeTimeFormatter = SharedRelativeTimeFormatter()

    let now: Date

    init(now: Date = Date()) {
        self.now = now
    }

    func presentation(for item: ClipboardItem) -> ClipboardCardPresentation {
        let stringValue = decodedStringValue(item)
        let typeName = typeName(for: item.contentType)
        let title: String
        let detail: String
        let usesMonospacedFont: Bool
        switch item.contentType {
        case .text, .richText:
            title = String(stringValue.prefix(240))
            detail = ""
            usesMonospacedFont = textUsesMonospacedFont(stringValue)
        case .image:
            title = "Image"
            detail = ByteCountFormatter.string(
                fromByteCount: Int64(item.contentData.count),
                countStyle: .file
            )
            usesMonospacedFont = false
        case .url:
            title = URL(string: stringValue)?.host() ?? "Link"
            detail = stringValue
            usesMonospacedFont = false
        case .color:
            title = PasteService.colorHex(from: item.contentData) ?? "Color"
            detail = item.sourceAppName ?? ""
            usesMonospacedFont = false
        case .file:
            let fileURL = URL(fileURLWithPath: stringValue)
            title = fileURL.lastPathComponent
            detail = fileURL.deletingLastPathComponent().path
            usesMonospacedFont = false
        }
        let relativeTimestamp = Self.relativeTimeFormatter.string(
            for: item.createdAt,
            relativeTo: now
        )
        let source = item.sourceAppName ?? "Unknown application"
        return ClipboardCardPresentation(
            typeName: typeName,
            relativeTimestamp: relativeTimestamp,
            title: title,
            detail: detail,
            usesMonospacedFont: usesMonospacedFont,
            footer: footerText(for: item, decodedStringValue: stringValue),
            accessibilityLabel: "\(typeName) clipboard item from \(source), \(relativeTimestamp): \(title)"
        )
    }

    func relativeTimestamp(for date: Date) -> String {
        Self.relativeTimeFormatter.string(for: date, relativeTo: now)
    }

    func displayTitle(for item: ClipboardItem) -> String {
        presentation(for: item).title
    }

    func detailText(for item: ClipboardItem) -> String {
        presentation(for: item).detail
    }

    func usesMonospacedFont(for item: ClipboardItem) -> Bool {
        textUsesMonospacedFont(decodedStringValue(item))
    }

    func truncatedText(for item: ClipboardItem, maximumCharacters: Int = 240) -> String {
        String(decodedStringValue(item).prefix(maximumCharacters))
    }

    func characterCount(for item: ClipboardItem) -> Int {
        decodedStringValue(item).count
    }

    private func footerText(
        for item: ClipboardItem,
        decodedStringValue: String
    ) -> String {
        switch item.contentType {
        case .text, .richText:
            return "\(decodedStringValue.count) characters"
        case .image:
            guard let source = CGImageSourceCreateWithData(item.contentData as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                    as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                  let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
                return "Image"
            }
            return "\(width.intValue) × \(height.intValue)"
        case .url:
            return decodedStringValue
        case .file:
            return URL(fileURLWithPath: decodedStringValue).lastPathComponent
        case .color:
            return PasteService.colorHex(from: item.contentData) ?? "Color"
        }
    }

    private func decodedStringValue(_ item: ClipboardItem) -> String {
        if item.contentType == .richText,
           let attributed = NSAttributedString(rtf: item.contentData, documentAttributes: nil) {
            return attributed.string
        }
        return String(data: item.contentData, encoding: .utf8) ?? ""
    }

    private func textUsesMonospacedFont(_ text: String) -> Bool {
        let markers = ["{", "}", ";", "->", "func ", "class ", "struct ", "let ", "var ", "#include"]
        return markers.contains { text.contains($0) }
    }

    private func typeName(for contentType: ContentType) -> String {
        switch contentType {
        case .text: return "Text"
        case .richText: return "Rich Text"
        case .image: return "Image"
        case .url: return "URL"
        case .color: return "Color"
        case .file: return "File"
        }
    }
}

private final class SharedRelativeTimeFormatter: @unchecked Sendable {
    private let lock = NSLock()
    private let formatter: RelativeDateTimeFormatter

    init() {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        self.formatter = formatter
    }

    func string(for date: Date, relativeTo referenceDate: Date) -> String {
        lock.withLock {
            formatter.localizedString(for: date, relativeTo: referenceDate)
        }
    }
}
