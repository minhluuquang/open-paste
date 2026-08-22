import Testing
import Foundation
@testable import OpenPasteCore

struct InMemoryStorageTests {
    @Test func insertAndFetch() throws {
        let storage = InMemoryStorage()
        let item = ClipboardItem(
            contentType: .text,
            contentData: Data("hello".utf8),
            deviceID: "test-device"
        )
        try storage.insert(item)
        let fetched = try storage.fetchAll()
        #expect(fetched.count == 1)
        #expect(fetched.first?.id == item.id)
    }

    @Test func deleteRemovesItem() throws {
        let storage = InMemoryStorage()
        let item = ClipboardItem(
            contentType: .text,
            contentData: Data("hello".utf8),
            deviceID: "test-device"
        )
        try storage.insert(item)
        try storage.delete(id: item.id)
        #expect(try storage.count() == 0)
    }
}
