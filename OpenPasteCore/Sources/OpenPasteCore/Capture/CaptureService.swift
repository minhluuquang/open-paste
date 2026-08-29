#if os(macOS)
import AppKit
#endif
import Foundation

public protocol ClipboardCapturing: Sendable {
    func captureItem() -> ClipboardItem?
}

public struct SystemCaptureService: ClipboardCapturing, Sendable {
    private let pasteboard: any PasteboardReading
    private let detector: ContentTypeDetector
    private let state = CaptureState()
    private let deviceID: String

    public init(
        pasteboard: any PasteboardReading = SystemPasteboardReader(),
        detector: ContentTypeDetector = ContentTypeDetector(),
        deviceID: String
    ) {
        self.pasteboard = pasteboard
        self.detector = detector
        self.deviceID = deviceID
        state.lastChangeCount = pasteboard.changeCount
    }

    public func captureItem() -> ClipboardItem? {
        let currentCount = pasteboard.changeCount
        guard currentCount != state.lastChangeCount,
              let detected = detector.detect(
                changeCount: currentCount,
                lastChangeCount: state.lastChangeCount,
                pasteboard: pasteboard
              ) else { return nil }

        state.lastChangeCount = currentCount
        return Self.makeItem(from: detected, deviceID: deviceID)
    }

    static func makeItem(from detected: DetectedPasteboardContent, deviceID: String) -> ClipboardItem? {
        let contentType: ContentType
        let contentData: Data
        var searchText: String?

        switch detected {
        case .text(let string):
            contentType = .text
            contentData = Data(string.utf8)
            searchText = string
        case .richText(let data):
            contentType = .richText
            contentData = data
            searchText = richTextSearchText(from: data)
        case .image(let data):
            contentType = .image
            contentData = data
        case .url(let url):
            contentType = .url
            contentData = Data(url.absoluteString.utf8)
            searchText = url.absoluteString
        case .file(let url):
            contentType = .file
            contentData = Data(url.absoluteString.utf8)
            searchText = url.lastPathComponent
#if os(macOS)
        case .color(let color):
            contentType = .color
            guard let data = try? NSKeyedArchiver.archivedData(withRootObject: color, requiringSecureCoding: true),
                  !data.isEmpty else { return nil }
            contentData = data
#endif
        }

        guard !contentData.isEmpty else { return nil }
        return ClipboardItem(
            contentType: contentType,
            contentData: contentData,
            searchText: searchText,
            sourceAppBundleID: sourceAppBundleID(),
            sourceAppName: sourceAppName(),
            deviceID: deviceID,
            metadata: ["byteSize": String(contentData.count)]
        )
    }

    private static func richTextSearchText(from data: Data) -> String? {
        guard let attributedString = try? NSAttributedString(
            data: data,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
        ) else {
            return nil
        }
        return attributedString.string
    }

    #if os(macOS)
    static func sourceAppBundleID() -> String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    static func sourceAppName() -> String? {
        NSWorkspace.shared.frontmostApplication?.localizedName
    }
    #else
    static func sourceAppBundleID() -> String? { nil }
    static func sourceAppName() -> String? { nil }
    #endif

}

private final class CaptureState: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var lastChangeCount: Int {
        get {
            lock.lock()
            defer { lock.unlock() }
            return count
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            count = newValue
        }
    }
}
