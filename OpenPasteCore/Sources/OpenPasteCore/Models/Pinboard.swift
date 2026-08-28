import Foundation

/// Stores the persistent name, palette color, and zero-based order of one personal pinboard.
public struct Pinboard: Identifiable, Codable, Equatable, Sendable {
    public static let validColorIndices = 0..<12

    public let id: UUID
    public var name: String
    public var colorIndex: Int
    public var sortOrder: Int

    public init(
        id: UUID = UUID(),
        name: String,
        colorIndex: Int,
        sortOrder: Int
    ) {
        self.id = id
        self.name = name
        self.colorIndex = colorIndex
        self.sortOrder = sortOrder
    }

    static func persistedName(from rawName: String) -> String {
        rawName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
    }

    static func nameKey(for persistedName: String) -> String {
        persistedName.lowercased(with: Locale(identifier: "en_US_POSIX"))
    }
}
