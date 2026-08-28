import AppKit
import OpenPasteCore

struct PinboardColorPalette {
    static let names = [
        "Red", "Orange", "Yellow", "Green", "Mint", "Teal",
        "Cyan", "Blue", "Indigo", "Purple", "Pink", "Brown",
    ]

    static let colors: [NSColor] = [
        .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemMint, .systemTeal,
        .systemCyan, .systemBlue, .systemIndigo, .systemPurple, .systemPink, .systemBrown,
    ]

    static func color(at index: Int) -> NSColor {
        guard Pinboard.validColorIndices.contains(index) else { return .systemRed }
        return colors[index]
    }

    static func name(at index: Int) -> String {
        guard names.indices.contains(index) else { return names[0] }
        return names[index]
    }

    static func dotImage(colorIndex: Int, diameter: CGFloat = 10) -> NSImage {
        let color = color(at: colorIndex)
        return NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { bounds in
            color.setFill()
            NSBezierPath(ovalIn: bounds).fill()
            return true
        }
    }
}
