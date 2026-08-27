import Foundation

public protocol StorageServicing: Sendable {
    func insert(_ item: ClipboardItem) throws
    func fetchAll() throws -> [ClipboardItem]
    func delete(id: UUID) throws
    func count() throws -> Int
}

