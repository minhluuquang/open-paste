import Foundation

public struct Pinboard: Identifiable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var colorIndex: Int
    public var sortOrder: Int
    public var items: [UUID]

    public init(
        id: UUID = UUID(),
        name: String,
        colorIndex: Int,
        sortOrder: Int,
        items: [UUID] = []
    ) {
        self.id = id
        self.name = name
        self.colorIndex = colorIndex
        self.sortOrder = sortOrder
        self.items = items
    }
}
