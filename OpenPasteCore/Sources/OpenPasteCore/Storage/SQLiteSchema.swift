import SQLite3

/// Creates the disposable development database schema used by SQLiteStorage.
enum SQLiteSchema {
    static func create(in database: OpaquePointer) throws {
        try execute("BEGIN IMMEDIATE TRANSACTION", in: database)
        do {
            for statement in statements {
                try execute(statement, in: database)
            }
            try execute("COMMIT", in: database)
        } catch {
            try? execute("ROLLBACK", in: database)
            throw error
        }
    }

    private static func execute(_ sql: String, in database: OpaquePointer) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteStorageError.prepareFailed(String(cString: sqlite3_errmsg(database)))
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw SQLiteStorageError.executionFailed(String(cString: sqlite3_errmsg(database)))
        }
    }

    private static let statements = [
        """
        CREATE TABLE IF NOT EXISTS pinboards (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            name_key TEXT NOT NULL UNIQUE,
            color_index INTEGER NOT NULL,
            sort_order INTEGER NOT NULL
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS clipboard_items (
            id TEXT PRIMARY KEY,
            content_type TEXT NOT NULL,
            content_hash TEXT NOT NULL,
            search_text TEXT,
            source_app_bundle_id TEXT,
            source_app_name TEXT,
            created_at REAL NOT NULL,
            device_id TEXT NOT NULL,
            pinned_pinboard_id TEXT,
            metadata TEXT NOT NULL,
            is_in_history INTEGER NOT NULL DEFAULT 1 CHECK (is_in_history IN (0, 1)),
            pinboard_position INTEGER
        )
        """,
        "CREATE TABLE IF NOT EXISTS tags (id TEXT PRIMARY KEY, name TEXT NOT NULL)",
        """
        CREATE TABLE IF NOT EXISTS clipboard_item_tags (
            item_id TEXT NOT NULL REFERENCES clipboard_items(id) ON DELETE CASCADE,
            tag_id TEXT NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
            PRIMARY KEY (item_id, tag_id)
        )
        """,
        """
        CREATE INDEX IF NOT EXISTS clipboard_items_history_created_at
        ON clipboard_items(is_in_history, created_at DESC)
        """,
        """
        CREATE INDEX IF NOT EXISTS clipboard_items_pinboard_position
        ON clipboard_items(pinned_pinboard_id, pinboard_position)
        """,
    ]
}
