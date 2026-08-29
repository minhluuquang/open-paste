import Foundation
import SQLite3

public enum SQLiteStorageError: Error, Equatable {
    case openFailed(String)
    case prepareFailed(String)
    case executionFailed(String)
    case invalidData
    case invalidPinboardName
    case duplicatePinboardName
    case invalidPinboardColorIndex
    case pinboardNotFound
    case clipboardItemNotFound
    case invalidPinboardPosition
}

extension SQLiteStorageError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .openFailed(let message):
            "Unable to open the clipboard database: \(message)"
        case .prepareFailed(let message):
            "Unable to prepare a clipboard database operation: \(message)"
        case .executionFailed(let message):
            "Unable to complete a clipboard database operation: \(message)"
        case .invalidData:
            "The clipboard database contains invalid data."
        case .invalidPinboardName:
            "Pinboard names cannot be empty."
        case .duplicatePinboardName:
            "A pinboard with this name already exists."
        case .invalidPinboardColorIndex:
            "The selected pinboard color is unavailable."
        case .pinboardNotFound:
            "The pinboard no longer exists."
        case .clipboardItemNotFound:
            "A selected clipboard item no longer exists."
        case .invalidPinboardPosition:
            "The requested pinboard position is invalid."
        }
    }
}

public final class SQLiteStorage: StorageServicing, @unchecked Sendable {
    private let database: OpaquePointer?
    private let blobs: BlobStore
    private let queue = DispatchQueue(label: "com.openpaste.storage.sqlite")

    public init(path: String) throws {
        let databaseURL = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(
            at: databaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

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
            try SQLiteSchema.create(in: safeOpenedDatabase)
        } catch {
            sqlite3_close_v2(safeOpenedDatabase)
            throw error
        }
    }

    deinit {
        sqlite3_close_v2(database)
    }

    @discardableResult
    public func insert(_ item: ClipboardItem) throws -> UUID {
        let metadataData = try JSONEncoder().encode(item.metadata)
        guard let metadata = String(data: metadataData, encoding: .utf8) else {
            throw SQLiteStorageError.invalidData
        }

        return try queue.sync {
            let contentHash = try blobs.write(item.contentData)
            return try withTransaction {
                if try clipboardItemExists(id: item.id) {
                    try updateExistingItem(
                        id: item.id,
                        with: item,
                        contentHash: contentHash,
                        metadata: metadata,
                        restoreHistoryVisibility: false
                    )
                    return item.id
                }

                if let storedID = try firstItemID(withContentHash: contentHash) {
                    try updateExistingItem(
                        id: storedID,
                        with: item,
                        contentHash: contentHash,
                        metadata: metadata,
                        restoreHistoryVisibility: true
                    )
                    return storedID
                }

                let position: Int?
                if let pinboardID = item.pinnedPinboardID {
                    guard try pinboardExists(id: pinboardID) else {
                        throw SQLiteStorageError.pinboardNotFound
                    }
                    position = try pinboardItemIDs(pinboardID: pinboardID).count
                } else {
                    position = nil
                }

                try execute(
                    """
                    INSERT INTO clipboard_items (
                        id, content_type, content_hash, search_text, source_app_bundle_id,
                        source_app_name, created_at, device_id, pinned_pinboard_id, metadata,
                        is_in_history, pinboard_position
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?)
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
                        .integer(position.map(Int64.init)),
                    ]
                )
                return item.id
            }
        }
    }

    public func fetchHistoryItems() throws -> [ClipboardItem] {
        try queue.sync {
            try fetchItems(
                whereClause: "is_in_history = 1",
                bindings: [],
                orderClause: "created_at DESC, id"
            )
        }
    }

    public func expireHistoryItems(ids: [UUID]) throws {
        let orderedIDs = orderedUnique(ids)
        guard !orderedIDs.isEmpty else { return }

        try queue.sync {
            try withTransaction {
                let states = try orderedIDs.map(clipboardItemState)
                for state in states {
                    if state.pinboardID == nil {
                        try execute("DELETE FROM clipboard_items WHERE id = ?", bindings: [.text(state.id.uuidString)])
                    } else {
                        try execute(
                            "UPDATE clipboard_items SET is_in_history = 0 WHERE id = ?",
                            bindings: [.text(state.id.uuidString)]
                        )
                    }
                }
            }
        }
    }

    public func deleteItems(ids: [UUID]) throws {
        let orderedIDs = orderedUnique(ids)
        guard !orderedIDs.isEmpty else { return }

        try queue.sync {
            try withTransaction {
                let states = try orderedIDs.map(clipboardItemState)
                let affectedPinboards = Set(states.compactMap(\.pinboardID))
                for identifier in orderedIDs {
                    try execute("DELETE FROM clipboard_items WHERE id = ?", bindings: [.text(identifier.uuidString)])
                }
                for pinboardID in affectedPinboards {
                    try normalizeItemPositions(pinboardID: pinboardID)
                }
            }
        }
    }

    public func fetchPinboards() throws -> [Pinboard] {
        try queue.sync {
            try query(
                "SELECT id, name, color_index, sort_order FROM pinboards ORDER BY sort_order, id"
            ) { row in
                guard let identifier = row.uuid(0),
                      let name = row.text(1),
                      let colorIndex = row.integer(2),
                      let sortOrder = row.integer(3) else {
                    throw SQLiteStorageError.invalidData
                }
                return Pinboard(
                    id: identifier,
                    name: name,
                    colorIndex: Int(colorIndex),
                    sortOrder: Int(sortOrder)
                )
            }
        }
    }

    public func fetchPinboardItems(pinboardID: UUID) throws -> [ClipboardItem] {
        try queue.sync {
            guard try pinboardExists(id: pinboardID) else {
                throw SQLiteStorageError.pinboardNotFound
            }
            return try fetchItems(
                whereClause: "pinned_pinboard_id = ?",
                bindings: [.text(pinboardID.uuidString)],
                orderClause: "pinboard_position, id"
            )
        }
    }

    public func createPinboard(
        name: String,
        colorIndex: Int,
        containing itemIDs: [UUID]
    ) throws -> Pinboard {
        let persistedName = try validatedPinboardName(name)
        try validateColorIndex(colorIndex)
        let orderedItemIDs = orderedUnique(itemIDs)

        return try queue.sync {
            try withTransaction {
                try validateUniquePinboardName(persistedName, excluding: nil)
                _ = try orderedItemIDs.map(clipboardItemState)
                let pinboard = Pinboard(
                    name: persistedName,
                    colorIndex: colorIndex,
                    sortOrder: try pinboardIDs().count
                )
                try execute(
                    """
                    INSERT INTO pinboards (id, name, name_key, color_index, sort_order)
                    VALUES (?, ?, ?, ?, ?)
                    """,
                    bindings: [
                        .text(pinboard.id.uuidString),
                        .text(pinboard.name),
                        .text(Pinboard.nameKey(for: pinboard.name)),
                        .integer(Int64(pinboard.colorIndex)),
                        .integer(Int64(pinboard.sortOrder)),
                    ]
                )
                try moveItemsLocked(orderedItemIDs, toPinboard: pinboard.id, at: nil)
                return pinboard
            }
        }
    }

    public func updatePinboard(id: UUID, name: String, colorIndex: Int) throws {
        let persistedName = try validatedPinboardName(name)
        try validateColorIndex(colorIndex)

        try queue.sync {
            try withTransaction {
                guard try pinboardExists(id: id) else {
                    throw SQLiteStorageError.pinboardNotFound
                }
                try validateUniquePinboardName(persistedName, excluding: id)
                try execute(
                    "UPDATE pinboards SET name = ?, name_key = ?, color_index = ? WHERE id = ?",
                    bindings: [
                        .text(persistedName),
                        .text(Pinboard.nameKey(for: persistedName)),
                        .integer(Int64(colorIndex)),
                        .text(id.uuidString),
                    ]
                )
            }
        }
    }

    public func movePinboard(id: UUID, to index: Int) throws {
        try queue.sync {
            try withTransaction {
                var identifiers = try pinboardIDs()
                guard let currentIndex = identifiers.firstIndex(of: id) else {
                    throw SQLiteStorageError.pinboardNotFound
                }
                identifiers.remove(at: currentIndex)
                guard index >= 0, index <= identifiers.count else {
                    throw SQLiteStorageError.invalidPinboardPosition
                }
                identifiers.insert(id, at: index)
                try writePinboardOrder(identifiers)
            }
        }
    }

    public func deletePinboardAndItems(id: UUID) throws {
        try queue.sync {
            try withTransaction {
                guard try pinboardExists(id: id) else {
                    throw SQLiteStorageError.pinboardNotFound
                }
                try execute(
                    "DELETE FROM clipboard_items WHERE pinned_pinboard_id = ?",
                    bindings: [.text(id.uuidString)]
                )
                try execute("DELETE FROM pinboards WHERE id = ?", bindings: [.text(id.uuidString)])
                try writePinboardOrder(try pinboardIDs())
            }
        }
    }

    public func moveItems(_ itemIDs: [UUID], toPinboard pinboardID: UUID, at index: Int?) throws {
        let orderedItemIDs = orderedUnique(itemIDs)
        try queue.sync {
            try withTransaction {
                try moveItemsLocked(orderedItemIDs, toPinboard: pinboardID, at: index)
            }
        }
    }

    public func unpinItems(_ itemIDs: [UUID]) throws {
        let orderedItemIDs = orderedUnique(itemIDs)
        guard !orderedItemIDs.isEmpty else { return }

        try queue.sync {
            try withTransaction {
                let states = try orderedItemIDs.map(clipboardItemState)
                let affectedPinboards = Set(states.compactMap(\.pinboardID))
                for state in states where state.pinboardID != nil {
                    if state.isInHistory {
                        try execute(
                            """
                            UPDATE clipboard_items
                            SET pinned_pinboard_id = NULL, pinboard_position = NULL
                            WHERE id = ?
                            """,
                            bindings: [.text(state.id.uuidString)]
                        )
                    } else {
                        try execute("DELETE FROM clipboard_items WHERE id = ?", bindings: [.text(state.id.uuidString)])
                    }
                }
                for pinboardID in affectedPinboards {
                    try normalizeItemPositions(pinboardID: pinboardID)
                }
            }
        }
    }

    public func updateSearchText(_ searchText: String?, forItemID id: UUID) throws -> Bool {
        try queue.sync {
            try execute(
                "UPDATE clipboard_items SET search_text = ? WHERE id = ?",
                bindings: [.text(searchText), .text(id.uuidString)]
            )
            return sqlite3_changes(database) > 0
        }
    }

    public func search(
        _ request: ClipboardSearchRequest
    ) async throws -> [ClipboardSearchResult] {
        let cancellationToken = SQLiteSearchCancellationToken()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    do {
                        try cancellationToken.checkCancellation()
                        continuation.resume(
                            returning: try searchLocked(
                                request,
                                cancellationToken: cancellationToken
                            )
                        )
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancellationToken.cancel()
        }
    }

    public func fetchSearchFilterOptions() throws -> ClipboardSearchFilterOptions {
        try queue.sync {
            try fetchSearchFilterOptionsLocked()
        }
    }

    public func count() throws -> Int {
        try queue.sync {
            try query("SELECT COUNT(*) FROM clipboard_items") { row in
                Int(row.integer(0) ?? 0)
            }.first ?? 0
        }
    }

    private func fetchItems(
        whereClause: String,
        bindings: [Binding],
        orderClause: String
    ) throws -> [ClipboardItem] {
        try query(
            """
            SELECT id, content_type, content_hash, search_text, source_app_bundle_id,
                   source_app_name, created_at, device_id, pinned_pinboard_id, metadata
            FROM clipboard_items
            WHERE \(whereClause)
            ORDER BY \(orderClause)
            """,
            bindings: bindings
        ) { row in
            try self.clipboardItem(from: row)
        }
    }

    private func searchLocked(
        _ request: ClipboardSearchRequest,
        cancellationToken: SQLiteSearchCancellationToken
    ) throws -> [ClipboardSearchResult] {
        var joins: [String] = []
        var clauses = [
            "(clipboard_items.is_in_history = 1 OR clipboard_items.pinned_pinboard_id IS NOT NULL)"
        ]
        var bindings: [Binding] = []

        if let expression = ClipboardFTSQueryCompiler.compile(request.query) {
            joins.append(
                "JOIN clipboard_items_fts ON clipboard_items_fts.rowid = clipboard_items.rowid"
            )
            clauses.append("clipboard_items_fts MATCH ?")
            bindings.append(.text(expression))
        }

        let storedContentTypes = Set(
            request.filters.contentTypes.flatMap { searchType in
                searchType.storedContentTypes.map(\.rawValue)
            }
        ).sorted()
        appendSearchValues(
            storedContentTypes,
            column: "clipboard_items.content_type",
            clauses: &clauses,
            bindings: &bindings
        )
        appendSearchValues(
            request.filters.sourceAppBundleIDs.sorted(),
            column: "clipboard_items.source_app_bundle_id",
            clauses: &clauses,
            bindings: &bindings
        )
        appendSearchValues(
            request.filters.deviceIDs.sorted(),
            column: "clipboard_items.device_id",
            clauses: &clauses,
            bindings: &bindings
        )
        appendSearchValues(
            request.filters.pinboardIDs.map(\.uuidString).sorted(),
            column: "clipboard_items.pinned_pinboard_id",
            clauses: &clauses,
            bindings: &bindings
        )

        if let dateInterval = request.filters.dateInterval {
            clauses.append("clipboard_items.created_at >= ?")
            clauses.append("clipboard_items.created_at < ?")
            bindings.append(.double(dateInterval.start.timeIntervalSince1970))
            bindings.append(.double(dateInterval.end.timeIntervalSince1970))
        }

        let sql = """
            SELECT clipboard_items.id, clipboard_items.content_type, clipboard_items.content_hash,
                   clipboard_items.search_text, clipboard_items.source_app_bundle_id,
                   clipboard_items.source_app_name, clipboard_items.created_at,
                   clipboard_items.device_id, clipboard_items.pinned_pinboard_id,
                   clipboard_items.metadata, clipboard_items.is_in_history
            FROM clipboard_items
            \(joins.joined(separator: "\n"))
            WHERE \(clauses.joined(separator: " AND "))
            ORDER BY clipboard_items.created_at DESC, clipboard_items.id
            """

        try cancellationToken.checkCancellation()
        return try query(sql, bindings: bindings) { row in
            try cancellationToken.checkCancellation()
            let item = try self.clipboardItem(from: row)
            var locations: [ClipboardSearchLocation] = []
            if row.integer(10) == 1 {
                locations.append(.history)
            }
            if let pinboardID = item.pinnedPinboardID {
                locations.append(.pinboard(pinboardID))
            }
            return ClipboardSearchResult(item: item, locations: locations)
        }
    }

    private func fetchSearchFilterOptionsLocked() throws -> ClipboardSearchFilterOptions {
        let sourceRows: [(bundleID: String, name: String?)] = try query(
            """
            SELECT source_app_bundle_id, source_app_name
            FROM clipboard_items
            WHERE (is_in_history = 1 OR pinned_pinboard_id IS NOT NULL)
              AND source_app_bundle_id IS NOT NULL
              AND TRIM(source_app_bundle_id) <> ''
            ORDER BY created_at DESC, id
            """
        ) { row in
            guard let bundleID = row.text(0) else {
                throw SQLiteStorageError.invalidData
            }
            return (bundleID, row.text(1))
        }

        var appNamesByBundleID: [String: String] = [:]
        var bundleIDsWithNames = Set<String>()
        for sourceRow in sourceRows {
            if appNamesByBundleID[sourceRow.bundleID] == nil {
                appNamesByBundleID[sourceRow.bundleID] = sourceRow.bundleID
            }
            let name = sourceRow.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !name.isEmpty, bundleIDsWithNames.insert(sourceRow.bundleID).inserted {
                appNamesByBundleID[sourceRow.bundleID] = name
            }
        }

        let sourceApps = appNamesByBundleID.map { bundleID, name in
            ClipboardSearchSourceAppOption(bundleID: bundleID, name: name)
        }.sorted { lhs, rhs in
            let nameOrder = compareSearchLabels(lhs.name, rhs.name)
            if nameOrder != .orderedSame {
                return nameOrder == .orderedAscending
            }
            return compareSearchLabels(lhs.bundleID, rhs.bundleID) == .orderedAscending
        }

        let deviceIDs = try Set(query(
            """
            SELECT DISTINCT device_id
            FROM clipboard_items
            WHERE (is_in_history = 1 OR pinned_pinboard_id IS NOT NULL)
              AND TRIM(device_id) <> ''
            """
        ) { row in
            guard let deviceID = row.text(0) else {
                throw SQLiteStorageError.invalidData
            }
            return deviceID
        }).sorted { lhs, rhs in
            let order = compareSearchLabels(lhs, rhs)
            return order == .orderedAscending || (order == .orderedSame && lhs < rhs)
        }

        return ClipboardSearchFilterOptions(sourceApps: sourceApps, deviceIDs: deviceIDs)
    }

    private func appendSearchValues(
        _ values: [String],
        column: String,
        clauses: inout [String],
        bindings: inout [Binding]
    ) {
        guard !values.isEmpty else { return }
        let placeholders = Array(repeating: "?", count: values.count).joined(separator: ", ")
        clauses.append("\(column) IN (\(placeholders))")
        bindings.append(contentsOf: values.map { .text($0) })
    }

    private func clipboardItem(from row: SQLiteRow) throws -> ClipboardItem {
        guard let identifier = row.uuid(0),
              let contentTypeRaw = row.text(1),
              let contentType = ContentType(rawValue: contentTypeRaw),
              let contentHash = row.text(2),
              let createdAt = row.date(6),
              let deviceID = row.text(7) else {
            throw SQLiteStorageError.invalidData
        }

        return ClipboardItem(
            id: identifier,
            contentType: contentType,
            contentData: try blobs.read(hash: contentHash),
            searchText: row.text(3),
            sourceAppBundleID: row.text(4),
            sourceAppName: row.text(5),
            createdAt: createdAt,
            deviceID: deviceID,
            pinnedPinboardID: row.uuid(8),
            metadata: try Self.decodeMetadata(row.text(9))
        )
    }

    private func compareSearchLabels(_ lhs: String, _ rhs: String) -> ComparisonResult {
        lhs.compare(
            rhs,
            options: [.caseInsensitive, .diacriticInsensitive],
            range: nil,
            locale: .autoupdatingCurrent
        )
    }

    private func updateExistingItem(
        id: UUID,
        with item: ClipboardItem,
        contentHash: String,
        metadata: String,
        restoreHistoryVisibility: Bool
    ) throws {
        let historyAssignment = restoreHistoryVisibility ? ", is_in_history = 1" : ""
        try execute(
            """
            UPDATE clipboard_items
            SET content_type = ?, content_hash = ?, search_text = ?, source_app_bundle_id = ?,
                source_app_name = ?, created_at = ?, device_id = ?, metadata = ?\(historyAssignment)
            WHERE id = ?
            """,
            bindings: [
                .text(item.contentType.rawValue),
                .text(contentHash),
                .text(item.searchText),
                .text(item.sourceAppBundleID),
                .text(item.sourceAppName),
                .double(item.createdAt.timeIntervalSince1970),
                .text(item.deviceID),
                .text(metadata),
                .text(id.uuidString),
            ]
        )
    }

    private func moveItemsLocked(_ itemIDs: [UUID], toPinboard pinboardID: UUID, at index: Int?) throws {
        guard try pinboardExists(id: pinboardID) else {
            throw SQLiteStorageError.pinboardNotFound
        }
        let states = try itemIDs.map(clipboardItemState)
        var destinationIDs = try pinboardItemIDs(pinboardID: pinboardID)
        let selectedIDs = Set(itemIDs)

        if let index {
            destinationIDs.removeAll { selectedIDs.contains($0) }
            guard index >= 0, index <= destinationIDs.count else {
                throw SQLiteStorageError.invalidPinboardPosition
            }
            destinationIDs.insert(contentsOf: itemIDs, at: index)
        } else {
            let destinationSet = Set(destinationIDs)
            destinationIDs.append(contentsOf: itemIDs.filter { !destinationSet.contains($0) })
        }

        let affectedSourcePinboards = Set(
            states.compactMap(\.pinboardID).filter { $0 != pinboardID }
        )
        for (position, identifier) in destinationIDs.enumerated() {
            try execute(
                """
                UPDATE clipboard_items
                SET pinned_pinboard_id = ?, pinboard_position = ?
                WHERE id = ?
                """,
                bindings: [
                    .text(pinboardID.uuidString),
                    .integer(Int64(position)),
                    .text(identifier.uuidString),
                ]
            )
        }

        for sourcePinboardID in affectedSourcePinboards {
            try normalizeItemPositions(pinboardID: sourcePinboardID)
        }
    }

    private func validatedPinboardName(_ name: String) throws -> String {
        let persistedName = Pinboard.persistedName(from: name)
        guard !persistedName.isEmpty else {
            throw SQLiteStorageError.invalidPinboardName
        }
        return persistedName
    }

    private func validateColorIndex(_ colorIndex: Int) throws {
        guard Pinboard.validColorIndices.contains(colorIndex) else {
            throw SQLiteStorageError.invalidPinboardColorIndex
        }
    }

    private func validateUniquePinboardName(_ name: String, excluding pinboardID: UUID?) throws {
        let matchingID = try query(
            "SELECT id FROM pinboards WHERE name_key = ? LIMIT 1",
            bindings: [.text(Pinboard.nameKey(for: name))]
        ) { row in
            row.uuid(0)
        }.first ?? nil
        if let matchingID, matchingID != pinboardID {
            throw SQLiteStorageError.duplicatePinboardName
        }
    }

    private func pinboardExists(id: UUID) throws -> Bool {
        try query(
            "SELECT 1 FROM pinboards WHERE id = ? LIMIT 1",
            bindings: [.text(id.uuidString)]
        ) { _ in true }.first ?? false
    }

    private func clipboardItemExists(id: UUID) throws -> Bool {
        try query(
            "SELECT 1 FROM clipboard_items WHERE id = ? LIMIT 1",
            bindings: [.text(id.uuidString)]
        ) { _ in true }.first ?? false
    }

    private func firstItemID(withContentHash contentHash: String) throws -> UUID? {
        try query(
            "SELECT id FROM clipboard_items WHERE content_hash = ? ORDER BY created_at DESC, id LIMIT 1",
            bindings: [.text(contentHash)]
        ) { row in
            row.uuid(0)
        }.first ?? nil
    }

    private func clipboardItemState(_ id: UUID) throws -> ClipboardItemState {
        let state = try query(
            """
            SELECT pinned_pinboard_id, is_in_history
            FROM clipboard_items WHERE id = ? LIMIT 1
            """,
            bindings: [.text(id.uuidString)]
        ) { row in
            ClipboardItemState(
                id: id,
                pinboardID: row.uuid(0),
                isInHistory: row.integer(1) == 1
            )
        }.first
        guard let state else {
            throw SQLiteStorageError.clipboardItemNotFound
        }
        return state
    }

    private func pinboardIDs() throws -> [UUID] {
        try query("SELECT id FROM pinboards ORDER BY sort_order, id") { row in
            guard let identifier = row.uuid(0) else {
                throw SQLiteStorageError.invalidData
            }
            return identifier
        }
    }

    private func pinboardItemIDs(pinboardID: UUID) throws -> [UUID] {
        try query(
            """
            SELECT id FROM clipboard_items
            WHERE pinned_pinboard_id = ?
            ORDER BY pinboard_position, id
            """,
            bindings: [.text(pinboardID.uuidString)]
        ) { row in
            guard let identifier = row.uuid(0) else {
                throw SQLiteStorageError.invalidData
            }
            return identifier
        }
    }

    private func normalizeItemPositions(pinboardID: UUID) throws {
        let identifiers = try pinboardItemIDs(pinboardID: pinboardID)
        for (position, identifier) in identifiers.enumerated() {
            try execute(
                "UPDATE clipboard_items SET pinboard_position = ? WHERE id = ?",
                bindings: [.integer(Int64(position)), .text(identifier.uuidString)]
            )
        }
    }

    private func writePinboardOrder(_ identifiers: [UUID]) throws {
        for (sortOrder, identifier) in identifiers.enumerated() {
            try execute(
                "UPDATE pinboards SET sort_order = ? WHERE id = ?",
                bindings: [.integer(Int64(sortOrder)), .text(identifier.uuidString)]
            )
        }
    }

    private func orderedUnique(_ identifiers: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return identifiers.filter { seen.insert($0).inserted }
    }

    private func withTransaction<Result>(_ operation: () throws -> Result) throws -> Result {
        try execute("BEGIN IMMEDIATE TRANSACTION")
        do {
            let result = try operation()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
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

    private func query<Result>(
        _ sql: String,
        bindings: [Binding] = [],
        transform: (SQLiteRow) throws -> Result
    ) throws -> [Result] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteStorageError.prepareFailed(lastErrorMessage)
        }
        try bind(bindings, to: statement)

        var results: [Result] = []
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
                        _ = sqlite3_bind_text(
                            statement,
                            position,
                            buffer.baseAddress,
                            Int32(buffer.count),
                            unsafeBitCast(-1, to: (@convention(c) (UnsafeMutableRawPointer?) -> Void).self)
                        )
                    }
                } else {
                    sqlite3_bind_null(statement, position)
                }
            case .double(let value):
                sqlite3_bind_double(statement, position, value)
            case .integer(let value):
                if let value {
                    sqlite3_bind_int64(statement, position, value)
                } else {
                    sqlite3_bind_null(statement, position)
                }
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

private final class SQLiteSearchCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var isCancelled = false

    func cancel() {
        lock.lock()
        isCancelled = true
        lock.unlock()
    }

    func checkCancellation() throws {
        lock.lock()
        let cancelled = isCancelled
        lock.unlock()
        if cancelled {
            throw CancellationError()
        }
    }
}

private struct ClipboardItemState {
    let id: UUID
    let pinboardID: UUID?
    let isInHistory: Bool
}

private enum Binding {
    case text(String?)
    case double(Double)
    case integer(Int64?)
}

private struct SQLiteRow {
    let handle: OpaquePointer

    init(statement: OpaquePointer) {
        handle = statement
    }

    func text(_ index: Int32) -> String? {
        guard sqlite3_column_type(handle, index) != SQLITE_NULL else { return nil }
        return sqlite3_column_text(handle, index).map { String(cString: $0) }
    }

    func date(_ index: Int32) -> Date? {
        guard sqlite3_column_type(handle, index) != SQLITE_NULL else { return nil }
        return Date(timeIntervalSince1970: sqlite3_column_double(handle, index))
    }

    func integer(_ index: Int32) -> Int64? {
        guard sqlite3_column_type(handle, index) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(handle, index)
    }

    func uuid(_ index: Int32) -> UUID? {
        guard let text = text(index) else { return nil }
        return UUID(uuidString: text)
    }
}
