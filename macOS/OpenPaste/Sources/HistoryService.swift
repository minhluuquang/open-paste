import CryptoKit
import Foundation
import OpenPasteCore

@MainActor
final class HistoryService {
    private let storage: StorageServicing
    private(set) var items: [ClipboardItem] = []

    init(storage: StorageServicing) {
        self.storage = storage
        reload()
    }

    func reload() {
        do {
            items = try storage.fetchAll()
                .sorted { $0.createdAt > $1.createdAt
                    || ($0.createdAt == $1.createdAt && $0.id.uuidString < $1.id.uuidString) }
        } catch {
            NSLog("OpenPaste history load failed: \(error.localizedDescription)")
            items = []
        }
    }

    func delete(_ item: ClipboardItem) {
        guard item.pinnedPinboardID == nil else { return }
        do {
            try storage.delete(id: item.id)
            reload()
        } catch {
            NSLog("OpenPaste history delete failed: \(error.localizedDescription)")
        }
    }

    func update(_ item: ClipboardItem) {
        do {
            // SQLiteStorage upserts by id, so a direct insert persists edits
            // and pinned items without a delete-before-insert failure.
            try storage.insert(item)
            reload()
        } catch {
            NSLog("OpenPaste history update failed: \(error.localizedDescription)")
        }
    }

    /// Surfaces an existing item as most recently used without re-capturing it.
    func touch(_ id: UUID) {
        guard var item = items.first(where: { $0.id == id }) else { return }
        item.createdAt = Date()
        update(item)
    }
}
