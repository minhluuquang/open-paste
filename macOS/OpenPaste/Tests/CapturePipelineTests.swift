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
    private(set) var insertedItems: [ClipboardItem] = []
    private(set) var deletedIDs: [UUID] = []

    func insert(_ item: ClipboardItem) throws {
        lock.lock(); defer { lock.unlock() }
        items.insert(item, at: 0)
        insertedItems.append(item)
    }

    func fetchAll() throws -> [ClipboardItem] {
        lock.lock(); defer { lock.unlock() }
        return items
    }

    func delete(id: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        items.removeAll { $0.id == id }
        deletedIDs.append(id)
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
}

struct ExpiringRetentionEngine: RetentionManaging {
    func enforce(policy: RetentionPolicy, on items: [ClipboardItem]) -> [UUID] {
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
