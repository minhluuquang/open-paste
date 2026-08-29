import AppKit
import OpenPasteCore

/// Reuses source icons, sampled header colors, file icons, and decoded swatch colors.
@MainActor
final class ClipboardCardAppearanceCache {
    static let shared = ClipboardCardAppearanceCache()

    struct SourceAppearance {
        let icon: NSImage
        let headerColor: NSColor
    }

    private let sourceCache = NSCache<NSString, SourceAppearanceBox>()
    private let fileIconCache = NSCache<NSString, NSImage>()
    private let swatchColorCache = NSCache<NSString, NSColor>()

    private init() {
        sourceCache.countLimit = 256
        fileIconCache.countLimit = 256
        swatchColorCache.countLimit = 256
    }

    func sourceAppearance(for item: ClipboardItem) -> SourceAppearance {
        let key = NSString(string: item.sourceAppBundleID ?? "unknown-source")
        if let cached = sourceCache.object(forKey: key) {
            return cached.value
        }
        let icon = sourceAppIcon(bundleIdentifier: item.sourceAppBundleID)
        let appearance = SourceAppearance(icon: icon, headerColor: sampledHeaderColor(from: icon))
        sourceCache.setObject(SourceAppearanceBox(appearance), forKey: key)
        return appearance
    }

    func fileIcon(for item: ClipboardItem) -> NSImage {
        let path = String(data: item.contentData, encoding: .utf8) ?? ""
        let key = NSString(string: path)
        if let cached = fileIconCache.object(forKey: key) {
            return cached
        }
        let icon = NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: path).path)
        fileIconCache.setObject(icon, forKey: key)
        return icon
    }

    func swatchColor(for item: ClipboardItem) -> NSColor? {
        let key = NSString(string: ContentHasher.sha256Hex(item.contentData))
        if let cached = swatchColorCache.object(forKey: key) {
            return cached
        }
        guard let color = try? NSKeyedUnarchiver.unarchivedObject(
            ofClass: NSColor.self,
            from: item.contentData
        ) else {
            return nil
        }
        swatchColorCache.setObject(color, forKey: key)
        return color
    }

    private func sourceAppIcon(bundleIdentifier: String?) -> NSImage {
        guard let bundleIdentifier,
              let applicationURL = NSWorkspace.shared.urlForApplication(
                withBundleIdentifier: bundleIdentifier
              ) else {
            return NSImage(named: NSImage.applicationIconName)
                ?? NSImage(size: NSSize(width: 32, height: 32))
        }
        return NSWorkspace.shared.icon(forFile: applicationURL.path)
    }

    private func sampledHeaderColor(from icon: NSImage) -> NSColor {
        guard let cgImage = icon.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return .controlAccentColor
        }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        let xStep = max(1, bitmap.pixelsWide / 24)
        let yStep = max(1, bitmap.pixelsHigh / 24)
        var redTotal: CGFloat = 0
        var greenTotal: CGFloat = 0
        var blueTotal: CGFloat = 0
        var totalWeight: CGFloat = 0

        for y in stride(from: 0, to: bitmap.pixelsHigh, by: yStep) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: xStep) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                    continue
                }
                let red = color.redComponent
                let green = color.greenComponent
                let blue = color.blueComponent
                let maximum = max(red, green, blue)
                let minimum = min(red, green, blue)
                let weight = (maximum - minimum) * color.alphaComponent
                guard weight > 0.08, maximum > 0.12 else { continue }
                redTotal += red * weight
                greenTotal += green * weight
                blueTotal += blue * weight
                totalWeight += weight
            }
        }

        guard totalWeight > 0 else { return .controlAccentColor }
        let average = NSColor(
            calibratedRed: redTotal / totalWeight,
            green: greenTotal / totalWeight,
            blue: blueTotal / totalWeight,
            alpha: 1
        )
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        average.getHue(
            &hue,
            saturation: &saturation,
            brightness: &brightness,
            alpha: &alpha
        )
        return NSColor(
            calibratedHue: hue,
            saturation: min(0.9, max(0.45, saturation * 1.3)),
            brightness: min(0.88, max(0.55, brightness * 0.9)),
            alpha: 1
        )
    }
}

private final class SourceAppearanceBox: NSObject {
    let value: ClipboardCardAppearanceCache.SourceAppearance

    init(_ value: ClipboardCardAppearanceCache.SourceAppearance) {
        self.value = value
    }
}
