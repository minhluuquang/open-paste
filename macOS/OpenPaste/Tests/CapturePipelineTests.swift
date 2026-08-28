import Foundation
import Testing
import OpenPasteCore
@testable import OpenPaste

struct MockCaptureService: ClipboardCapturing {
    var item: ClipboardItem?

    func captureItem() -> ClipboardItem? { item }
}

final class MockStorage: StorageServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [ClipboardItem] = []
    private var visibleItemIDs = Set<UUID>()
    private var pinboards: [Pinboard] = []
    private var pinboardItemIDs: [UUID: [UUID]] = [:]
    private(set) var insertedItems: [ClipboardItem] = []
    private(set) var deletedIDs: [UUID] = []

    func insert(_ item: ClipboardItem) throws {
        lock.lock(); defer { lock.unlock() }
        items.insert(item, at: 0)
        visibleItemIDs.insert(item.id)
        insertedItems.append(item)
    }

    func fetchHistoryItems() throws -> [ClipboardItem] {
        lock.lock(); defer { lock.unlock() }
        return items.filter { visibleItemIDs.contains($0.id) }
    }

    func expireHistoryItems(ids: [UUID]) throws {
        lock.lock(); defer { lock.unlock() }
        let identifiers = Set(ids)
        for identifier in identifiers {
            guard let item = items.first(where: { $0.id == identifier }) else {
                throw SQLiteStorageError.clipboardItemNotFound
            }
            visibleItemIDs.remove(identifier)
            if item.pinnedPinboardID == nil {
                items.removeAll { $0.id == identifier }
                deletedIDs.append(identifier)
            }
        }
    }

    func deleteItems(ids: [UUID]) throws {
        lock.lock(); defer { lock.unlock() }
        let identifiers = Set(ids)
        guard identifiers.allSatisfy({ identifier in items.contains(where: { $0.id == identifier }) }) else {
            throw SQLiteStorageError.clipboardItemNotFound
        }
        items.removeAll { identifiers.contains($0.id) }
        visibleItemIDs.subtract(identifiers)
        for pinboardID in pinboardItemIDs.keys {
            pinboardItemIDs[pinboardID]?.removeAll { identifiers.contains($0) }
        }
        deletedIDs.append(contentsOf: ids)
    }

    func fetchPinboards() throws -> [Pinboard] {
        lock.lock(); defer { lock.unlock() }
        return pinboards
    }

    func fetchPinboardItems(pinboardID: UUID) throws -> [ClipboardItem] {
        lock.lock(); defer { lock.unlock() }
        guard pinboards.contains(where: { $0.id == pinboardID }) else {
            throw SQLiteStorageError.pinboardNotFound
        }
        let identifiers = pinboardItemIDs[pinboardID] ?? []
        return identifiers.compactMap { identifier in items.first(where: { $0.id == identifier }) }
    }

    func createPinboard(name: String, colorIndex: Int, containing itemIDs: [UUID]) throws -> Pinboard {
        lock.lock(); defer { lock.unlock() }
        let persistedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !persistedName.isEmpty else { throw SQLiteStorageError.invalidPinboardName }
        guard Pinboard.validColorIndices.contains(colorIndex) else {
            throw SQLiteStorageError.invalidPinboardColorIndex
        }
        guard !pinboards.contains(where: { $0.name.caseInsensitiveCompare(persistedName) == .orderedSame }) else {
            throw SQLiteStorageError.duplicatePinboardName
        }
        guard itemIDs.allSatisfy({ identifier in items.contains(where: { $0.id == identifier }) }) else {
            throw SQLiteStorageError.clipboardItemNotFound
        }
        let board = Pinboard(name: persistedName, colorIndex: colorIndex, sortOrder: pinboards.count)
        pinboards.append(board)
        moveItemsLocked(itemIDs, toPinboard: board.id, at: nil)
        return board
    }

    func updatePinboard(id: UUID, name: String, colorIndex: Int) throws {
        lock.lock(); defer { lock.unlock() }
        guard let index = pinboards.firstIndex(where: { $0.id == id }) else {
            throw SQLiteStorageError.pinboardNotFound
        }
        pinboards[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        pinboards[index].colorIndex = colorIndex
    }

    func movePinboard(id: UUID, to index: Int) throws {
        lock.lock(); defer { lock.unlock() }
        guard let currentIndex = pinboards.firstIndex(where: { $0.id == id }) else {
            throw SQLiteStorageError.pinboardNotFound
        }
        let board = pinboards.remove(at: currentIndex)
        guard pinboards.indices.contains(index) || index == pinboards.count else {
            pinboards.insert(board, at: currentIndex)
            throw SQLiteStorageError.invalidPinboardPosition
        }
        pinboards.insert(board, at: index)
        for position in pinboards.indices {
            pinboards[position].sortOrder = position
        }
    }

    func deletePinboardAndItems(id: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        guard pinboards.contains(where: { $0.id == id }) else {
            throw SQLiteStorageError.pinboardNotFound
        }
        let identifiers = Set(pinboardItemIDs.removeValue(forKey: id) ?? [])
        items.removeAll { identifiers.contains($0.id) }
        visibleItemIDs.subtract(identifiers)
        pinboards.removeAll { $0.id == id }
        for position in pinboards.indices {
            pinboards[position].sortOrder = position
        }
    }

    func moveItems(_ itemIDs: [UUID], toPinboard pinboardID: UUID, at index: Int?) throws {
        lock.lock(); defer { lock.unlock() }
        guard pinboards.contains(where: { $0.id == pinboardID }) else {
            throw SQLiteStorageError.pinboardNotFound
        }
        guard itemIDs.allSatisfy({ identifier in items.contains(where: { $0.id == identifier }) }) else {
            throw SQLiteStorageError.clipboardItemNotFound
        }
        moveItemsLocked(itemIDs, toPinboard: pinboardID, at: index)
    }

    func unpinItems(_ itemIDs: [UUID]) throws {
        lock.lock(); defer { lock.unlock() }
        let identifiers = Set(itemIDs)
        guard identifiers.allSatisfy({ identifier in items.contains(where: { $0.id == identifier }) }) else {
            throw SQLiteStorageError.clipboardItemNotFound
        }
        for itemIndex in items.indices.reversed() where identifiers.contains(items[itemIndex].id) {
            let identifier = items[itemIndex].id
            if visibleItemIDs.contains(identifier) {
                items[itemIndex].pinnedPinboardID = nil
            } else {
                items.remove(at: itemIndex)
            }
        }
        for pinboardID in pinboardItemIDs.keys {
            pinboardItemIDs[pinboardID]?.removeAll { identifiers.contains($0) }
        }
    }

    func count() throws -> Int {
        lock.lock(); defer { lock.unlock() }
        return items.count
    }

    func resetTracking() {
        lock.lock(); defer { lock.unlock() }
        insertedItems.removeAll()
        deletedIDs.removeAll()
    }

    private func moveItemsLocked(_ itemIDs: [UUID], toPinboard pinboardID: UUID, at index: Int?) {
        let orderedIDs = itemIDs.reduce(into: [UUID]()) { result, identifier in
            if !result.contains(identifier) {
                result.append(identifier)
            }
        }
        for sourcePinboardID in pinboardItemIDs.keys {
            pinboardItemIDs[sourcePinboardID]?.removeAll { orderedIDs.contains($0) }
        }
        var destinationIDs = pinboardItemIDs[pinboardID] ?? []
        let insertionIndex = min(max(index ?? destinationIDs.count, 0), destinationIDs.count)
        destinationIDs.insert(contentsOf: orderedIDs, at: insertionIndex)
        pinboardItemIDs[pinboardID] = destinationIDs
        for itemIndex in items.indices where orderedIDs.contains(items[itemIndex].id) {
            items[itemIndex].pinnedPinboardID = pinboardID
        }
    }
}

struct ExpiringRetentionEngine: RetentionManaging {
    func itemIDsToExpire(policy: RetentionPolicy, on items: [ClipboardItem]) -> [UUID] {
        Array(items.dropFirst().map(\.id))
    }
}

@MainActor
struct CapturePipelineTests {
    @Test func excludedSourceIsNotStored() async throws {
        let storage = MockStorage()
        var exclusions = AppExclusionList()
        exclusions.add("com.apple.Passwords")
        let pipeline = CapturePipeline(
            captureService: MockCaptureService(item: .password),
            exclusions: exclusions,
            storage: storage
        )

        await pipeline.processPasteboardChange()

        #expect(try storage.count() == 0)
    }

    @Test func pausedPipelineDoesNotCapture() async throws {
        let storage = MockStorage()
        let pipeline = CapturePipeline(
            captureService: MockCaptureService(item: .text),
            exclusions: AppExclusionList(),
            storage: storage
        )
        await pipeline.setPaused(true)

        await pipeline.processPasteboardChange()

        #expect(try storage.count() == 0)
    }

    @Test func captureInsertsThenRetentionDeletesExpired() async throws {
        let storage = MockStorage()
        let existing = ClipboardItem(contentType: .text, contentData: Data("old".utf8), deviceID: "test")
        try storage.insert(existing)
        storage.resetTracking()
        let pipeline = CapturePipeline(
            captureService: MockCaptureService(item: .text),
            exclusions: AppExclusionList(),
            storage: storage,
            retentionEngine: ExpiringRetentionEngine()
        )

        await pipeline.processPasteboardChange()

        #expect(storage.insertedItems.count == 1)
        #expect(storage.deletedIDs == [existing.id])
    }

    @Test func suppressedPastebackIsDroppedAndConsumesOneChange() async throws {
        let storage = MockStorage()
        let pipeline = CapturePipeline(
            captureService: MockCaptureService(item: .text),
            exclusions: AppExclusionList(),
            storage: storage
        )
        await pipeline.suppressNextCapture()

        await pipeline.processPasteboardChange()

        #expect(try storage.count() == 0)

        await pipeline.processPasteboardChange()

        #expect(storage.insertedItems.count == 1)
    }

    @Test func canceledSuppressionAllowsNextCapture() async throws {
        let storage = MockStorage()
        let pipeline = CapturePipeline(
            captureService: MockCaptureService(item: .text),
            exclusions: AppExclusionList(),
            storage: storage
        )
        await pipeline.suppressNextCapture()
        await pipeline.cancelSuppressedCapture()

        await pipeline.processPasteboardChange()

        #expect(storage.insertedItems.count == 1)
    }
}

private extension ClipboardItem {
    static let text = ClipboardItem(
        contentType: .text,
        contentData: Data("hello".utf8),
        sourceAppBundleID: "com.apple.Safari",
        deviceID: "test-device"
    )

    static let password = ClipboardItem(
        contentType: .text,
        contentData: Data("secret".utf8),
        sourceAppBundleID: "com.apple.Passwords",
        deviceID: "test-device"
    )
}
