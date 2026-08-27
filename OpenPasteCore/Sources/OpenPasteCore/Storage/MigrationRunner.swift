import Foundation
import SQLite3

public protocol Migration: Sendable {
    var version: Int { get }
    func apply(to database: OpaquePointer) throws
}

enum SQLiteStatementError: Error {
    case prepareFailed(String)
    case executionFailed(String)
}

extension OpaquePointer {
    func execute(_ sql: String) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(self, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteStatementError.prepareFailed(lastErrorMessage)
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw SQLiteStatementError.executionFailed(lastErrorMessage)
        }
    }

    fileprivate var lastErrorMessage: String {
        String(cString: sqlite3_errmsg(self))
    }
}

struct MigrationRunner {
    private let database: OpaquePointer
    private let migrations: [any Migration]

    init(database: OpaquePointer, migrations: [any Migration] = [CreateInitialSchemaMigration()]) {
        self.database = database
        self.migrations = migrations.sorted { $0.version < $1.version }
    }

    func run() throws {
        try execute("""
            CREATE TABLE IF NOT EXISTS migrations (
                version INTEGER PRIMARY KEY,
                applied_at REAL NOT NULL
            )
            """)
        let appliedVersions = try loadAppliedVersions()

        for migration in migrations where !appliedVersions.contains(migration.version) {
            try execute("BEGIN IMMEDIATE TRANSACTION")
            do {
                try migration.apply(to: database)
                try bind(version: migration.version, date: Date())
                try execute("COMMIT")
            } catch {
                try? execute("ROLLBACK")
                throw error
            }
        }
    }

    private func loadAppliedVersions() throws -> Set<Int> {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT version FROM migrations", -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteStatementError.prepareFailed(database.lastErrorMessage)
        }
        defer { sqlite3_finalize(statement) }

        var versions = Set<Int>()
        while sqlite3_step(statement) == SQLITE_ROW {
            versions.insert(Int(sqlite3_column_int64(statement, 0)))
        }
        return versions
    }

    private func bind(version: Int, date: Date) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "INSERT INTO migrations (version, applied_at) VALUES (?, ?)", -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteStatementError.prepareFailed(database.lastErrorMessage)
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, Int64(version))
        sqlite3_bind_double(statement, 2, date.timeIntervalSince1970)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw SQLiteStatementError.executionFailed(database.lastErrorMessage)
        }
    }

    private func execute(_ sql: String) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteStatementError.prepareFailed(database.lastErrorMessage)
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw SQLiteStatementError.executionFailed(database.lastErrorMessage)
        }
    }
}
