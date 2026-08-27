import Foundation
import SQLite3

public enum SQLiteStorageError: Error, Equatable {
    case openFailed(String)
    case prepareFailed(String)
    case executionFailed(String)
    case invalidData
    case pinnedItemProtected
}

public final class SQLiteStorage: StorageServicing, @unchecked Sendable {
    private let database: OpaquePointer?
    private let blobs: BlobStore
    private let queue = DispatchQueue(label: "com.openpaste.storage.sqlite")

    public init(path: String, migrations: [any Migration] = [CreateInitialSchemaMigration()]) throws {
        let databaseURL = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: databaseURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        var openedDatabase: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &openedDatabase, flags, nil) == SQLITE_OK,
              let safeOpenedDatabase = openedDatabase else {
            let message = openedDatabase.map { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error"
            sqlite3_close_v2(openedDatabase)
            throw SQLiteStorageError.openFailed(message)
        }

        database = safeOpenedDatabase
        blobs = try BlobStore(
            directory: databaseURL.deletingLastPathComponent()
                .appendingPathComponent("\(databaseURL.lastPathComponent)-blobs", isDirectory: true)
        )

        do {
            try MigrationRunner(database: safeOpenedDatabase, migrations: migrations).run()
        } catch {
            sqlite3_close_v2(safeOpenedDatabase)
            throw error
        }
    }

    deinit {
        sqlite3_close_v2(database)
    }

    public func insert(_ item: ClipboardItem) throws {
        let contentHash = try queue.sync {
            try blobs.write(item.contentData)
        }

        let metadataData = try JSONEncoder().encode(item.metadata)
        guard let metadata = String(data: metadataData, encoding: .utf8) else {
            throw SQLiteStorageError.invalidData
        }

        let existingID = try queue.sync(execute: {
            try query(
                "SELECT id FROM clipboard_items WHERE content_hash = ? LIMIT 1",
                bindings: [.text(contentHash)]
            ) { row in
                row.text(0).flatMap(UUID.init(uuidString:))
            }.first ?? nil
        })
        if let existingID, existingID != item.id {
            try touchExistingItem(existingID, with: item, metadata: metadata)
            return
        }

        try queue.sync {
            try execute(
                """
                INSERT INTO clipboard_items (
                    id, content_type, content_hash, search_text, source_app_bundle_id,
                    source_app_name, created_at, device_id, pinned_pinboard_id, metadata
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    content_type = excluded.content_type,
                    content_hash = excluded.content_hash,
                    search_text = excluded.search_text,
                    source_app_bundle_id = excluded.source_app_bundle_id,
                    source_app_name = excluded.source_app_name,
                    created_at = excluded.created_at,
                    device_id = excluded.device_id,
                    pinned_pinboard_id = excluded.pinned_pinboard_id,
                    metadata = excluded.metadata
                """,
                bindings: [
                    .text(item.id.uuidString),
                    .text(item.contentType.rawValue),
                    .text(contentHash),
                    .text(item.searchText),
                    .text(item.sourceAppBundleID),
                    .text(item.sourceAppName),
                    .double(item.createdAt.timeIntervalSince1970),
                    .text(item.deviceID),
                    .text(item.pinnedPinboardID?.uuidString),
                    .text(metadata),
                ]
            )
        }
    }

    public func fetchAll() throws -> [ClipboardItem] {
        try queue.sync {
            try query(
                """
                SELECT id, content_type, content_hash, search_text, source_app_bundle_id,
                       source_app_name, created_at, device_id, pinned_pinboard_id, metadata
                FROM clipboard_items ORDER BY created_at DESC
                """
            ) { row in
                guard let identifierText = row.text(0), let identifier = UUID(uuidString: identifierText),
                      let contentTypeRaw = row.text(1), let contentType = ContentType(rawValue: contentTypeRaw),
                      let contentHash = row.text(2), let createdAt = row.date(6), let deviceID = row.text(7) else {
                    throw SQLiteStorageError.invalidData
                }

                return ClipboardItem(
                    id: identifier,
                    contentType: contentType,
                    contentData: try self.blobs.read(hash: contentHash),
                    searchText: row.text(3),
                    sourceAppBundleID: row.text(4),
                    sourceAppName: row.text(5),
                    createdAt: createdAt,
                    deviceID: deviceID,
                    pinnedPinboardID: row.uuid(8),
                    metadata: try Self.decodeMetadata(row.text(9))
                )
            }
        }
    }

    public func delete(id: UUID) throws {
        let pinnedPinboardID = try fetchPinnedPinboardID(id: id)
        guard pinnedPinboardID == nil else {
            throw SQLiteStorageError.pinnedItemProtected
        }

        try queue.sync {
            try execute("DELETE FROM clipboard_items WHERE id = ?", bindings: [.text(id.uuidString)])
        }
    }

    public func count() throws -> Int {
        try queue.sync {
            try query("SELECT COUNT(*) FROM clipboard_items") { row in
                Int(sqlite3_column_int64(row.handle, 0))
            }.first ?? 0
        }
    }

    private func fetchPinnedPinboardID(id: UUID) throws -> UUID? {
        try queue.sync {
            try query("SELECT pinned_pinboard_id FROM clipboard_items WHERE id = ?", bindings: [.text(id.uuidString)]) { row in
                row.uuid(0)
            }.first ?? nil
        }
    }

    private func touchExistingItem(_ existingID: UUID, with item: ClipboardItem, metadata: String) throws {
        try queue.sync {
            try execute(
                """
                UPDATE clipboard_items
                SET created_at = ?, search_text = ?, source_app_bundle_id = ?,
                    source_app_name = ?, device_id = ?, pinned_pinboard_id = ?, metadata = ?
                WHERE id = ?
                """,
                bindings: [
                    .double(item.createdAt.timeIntervalSince1970),
                    .text(item.searchText),
                    .text(item.sourceAppBundleID),
                    .text(item.sourceAppName),
                    .text(item.deviceID),
                    .text(item.pinnedPinboardID?.uuidString),
                    .text(metadata),
                    .text(existingID.uuidString),
                ]
            )
        }
    }

    private func execute(_ sql: String, bindings: [Binding] = []) throws {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteStorageError.prepareFailed(lastErrorMessage)
        }
        try bind(bindings, to: statement)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw SQLiteStorageError.executionFailed(lastErrorMessage)
        }
    }

    private func query<T>(_ sql: String, bindings: [Binding] = [], transform: (SQLiteRow) throws -> T) throws -> [T] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteStorageError.prepareFailed(lastErrorMessage)
        }
        try bind(bindings, to: statement)

        var results: [T] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            guard let statement else { throw SQLiteStorageError.invalidData }
            results.append(try transform(SQLiteRow(statement: statement)))
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else {
            throw SQLiteStorageError.executionFailed(lastErrorMessage)
        }
        return results
    }

    private func bind(_ bindings: [Binding], to statement: OpaquePointer?) throws {
        for (index, binding) in bindings.enumerated() {
            let position = Int32(index + 1)
            switch binding {
            case .text(let value):
                if let value {
                    var stringValue = value
                    stringValue.withUTF8 { buffer in
                        _ = sqlite3_bind_text(statement, position, buffer.baseAddress, Int32(buffer.count), unsafeBitCast(-1, to: (@convention(c) (UnsafeMutableRawPointer?) -> Void).self))
                    }
                } else {
                    sqlite3_bind_null(statement, position)
                }
            case .double(let value):
                sqlite3_bind_double(statement, position, value)
            }
        }
    }

    private var lastErrorMessage: String {
        guard let database else { return "Database is closed" }
        return String(cString: sqlite3_errmsg(database))
    }

    private static func decodeMetadata(_ text: String?) throws -> [String: String] {
        guard let text else { return [:] }
        return try JSONDecoder().decode([String: String].self, from: Data(text.utf8))
    }
}

private enum Binding {
    case text(String?)
    case double(Double)
}

private struct SQLiteRow {
    let handle: OpaquePointer

    init(statement: OpaquePointer) {
        self.handle = statement
    }

    func text(_ index: Int32) -> String? {
        guard sqlite3_column_type(handle, index) != SQLITE_NULL else { return nil }
        return sqlite3_column_text(handle, index).map { String(cString: $0) }
    }

    func date(_ index: Int32) -> Date? {
        guard sqlite3_column_type(handle, index) != SQLITE_NULL else { return nil }
        return Date(timeIntervalSince1970: sqlite3_column_double(handle, index))
    }

    func uuid(_ index: Int32) -> UUID? {
        guard let text = text(index) else { return nil }
        return UUID(uuidString: text)
    }
}
