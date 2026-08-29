import AppKit
import ApplicationServices
import OpenPasteCore

struct PasteService {
    func stage(_ item: ClipboardItem, asPlainText: Bool) throws {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        if asPlainText, let text = Self.plainText(for: item) {
            pasteboard.setString(text, forType: .string)
        } else {
            try Self.write(item, to: pasteboard)
        }
    }

    /// Requests the macOS Accessibility permission required for synthetic Cmd-V delivery.
    func requestAccessibilityPermission() -> Bool {
        let options = [
            "AXTrustedCheckOptionPrompt": true
        ] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }
    func sendCommandV(toProcessID processID: pid_t? = nil) {
        guard AXIsProcessTrusted() else {
            NSLog("OpenPaste paste unavailable: Accessibility permission is required to send Cmd-V.")
            return
        }
        guard let keyDown = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: false) else { return }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        if let processID {
            keyDown.postToPid(processID)
            usleep(25_000)
            keyUp.postToPid(processID)
        } else {
            keyDown.post(tap: .cghidEventTap)
            usleep(25_000)
            keyUp.post(tap: .cghidEventTap)
        }
    }

    static func plainText(for item: ClipboardItem) -> String? {
        switch item.contentType {
        case .text:
            return String(data: item.contentData, encoding: .utf8)
        case .richText:
            guard let attributed = NSAttributedString(rtf: item.contentData, documentAttributes: nil) else { return nil }
            return attributed.string
        case .url, .file:
            guard let raw = String(data: item.contentData, encoding: .utf8),
                  let url = URL(string: raw) else { return nil }
            return url.absoluteString
        case .image:
            return nil
        case .color:
            return colorHex(from: item.contentData)
        }
    }

    static func write(_ item: ClipboardItem, to pasteboard: NSPasteboard) throws {
        switch item.contentType {
        case .text:
            guard let text = String(data: item.contentData, encoding: .utf8) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            pasteboard.setString(text, forType: .string)
        case .richText:
            pasteboard.setData(item.contentData, forType: .rtf)
            if let text = plainText(for: item) {
                pasteboard.setString(text, forType: .string)
            }
        case .image:
            guard let image = NSImage(data: item.contentData),
                  let tiffData = image.tiffRepresentation else {
                throw CocoaError(.fileReadCorruptFile)
            }
            pasteboard.setData(tiffData, forType: .tiff)
            if let bitmap = NSBitmapImageRep(data: item.contentData),
               let pngData = bitmap.representation(using: .png, properties: [:]) {
                pasteboard.setData(pngData, forType: .png)
            }
        case .url:
            try writeURL(from: item.contentData, to: pasteboard)
        case .file:
            guard let raw = String(data: item.contentData, encoding: .utf8),
                  let url = URL(string: raw) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            pasteboard.writeObjects([url as NSURL])
        case .color:
            let color = try unarchiveColor(item.contentData)
            pasteboard.setData(try archiveColor(color), forType: .color)
        }
    }

    private static func writeURL(from data: Data, to pasteboard: NSPasteboard) throws {
        guard let raw = String(data: data, encoding: .utf8), let url = URL(string: raw) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        pasteboard.setString(url.absoluteString, forType: .URL)
        pasteboard.setString(url.absoluteString, forType: .string)
    }

    static func colorHex(from data: Data) -> String? {
        guard let color = try? unarchiveColor(data), let resolved = color.usingColorSpace(.sRGB) else {
            return nil
        }
        return hex(red: resolved.redComponent, green: resolved.greenComponent, blue: resolved.blueComponent)
    }

    private static func hex(red: CGFloat, green: CGFloat, blue: CGFloat) -> String {
        String(
            format: "#%02X%02X%02X",
            Int((red * 255).rounded()),
            Int((green * 255).rounded()),
            Int((blue * 255).rounded())
        )
    }

    private static func unarchiveColor(_ data: Data) throws -> NSColor {
        guard let color = try NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: data) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return color
    }

    private static func archiveColor(_ color: NSColor) throws -> Data {
        try NSKeyedArchiver.archivedData(withRootObject: color, requiringSecureCoding: true)
    }
}
