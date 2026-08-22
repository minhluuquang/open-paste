import Foundation

public protocol StorageServicing: Sendable {
    func insert(_ item: ClipboardItem) throws
    func fetchAll() throws -> [ClipboardItem]
    func delete(id: UUID) throws
    func count() throws -> Int
}

public final class InMemoryStorage: StorageServicing, @unchecked Sendable {
    private var items: [ClipboardItem] = []
    private let lock = NSLock()

    public init() {}

    public func insert(_ item: ClipboardItem) throws {
        lock.lock()
        defer { lock.unlock() }
        items.insert(item, at: 0)
    }

    public func fetchAll() throws -> [ClipboardItem] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }

    public func delete(id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        items.removeAll { $0.id == id }
    }

    public func count() throws -> Int {
        lock.lock()
        defer { lock.unlock() }
        return items.count
    }
}
