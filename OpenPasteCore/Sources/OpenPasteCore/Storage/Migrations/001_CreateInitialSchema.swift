import Foundation

public struct CreateInitialSchemaMigration: Migration {
    public let version = 1

    public init() {}

    public func apply(to database: OpaquePointer) throws {
        let statements = [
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
                metadata TEXT NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS pinboards (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                color TEXT NOT NULL,
                created_at REAL NOT NULL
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
            CREATE TABLE IF NOT EXISTS migrations (
                version INTEGER PRIMARY KEY,
                applied_at REAL NOT NULL
            )
            """,
        ]

        for statement in statements {
            try database.execute(statement)
        }
    }
}
