import Testing
import Foundation
@testable import OpenPasteCore

struct RetentionEngineTests {
    private var now: Date { Date() }

    private func makeItem(
        id: UUID,
        createdAt: Date,
        byteCount: Int = 1,
        pinned: Bool = false
    ) -> ClipboardItem {
        ClipboardItem(
            id: id,
            contentType: .text,
            contentData: Data(repeating: 0, count: byteCount),
            createdAt: createdAt,
            deviceID: "test-device",
            pinnedPinboardID: pinned ? UUID() : nil
        )
    }

    @Test func emptyHistoryReturnsEmpty() {
        let result = RetentionEngine().itemIDsToExpire(policy: .unlimited, on: [])

        #expect(result.isEmpty)
    }

    @Test func nilPolicyReturnsEmpty() {
        let old = makeItem(id: UUID(), createdAt: now.addingTimeInterval(-86_400 * 2))
        let policy = RetentionPolicy(maxAgeInDays: nil, maxStorageBytes: nil)

        #expect(RetentionEngine().itemIDsToExpire(policy: policy, on: [old]).isEmpty)
        #expect(RetentionEngine().itemIDsToExpire(policy: .unlimited, on: [old]).isEmpty)
    }

    @Test func dayExpiryDeletesOldUnpinnedItems() {
        let oldID = UUID()
        let recentID = UUID()
        let items = [
            makeItem(id: oldID, createdAt: now.addingTimeInterval(-86_400 - 1)),
            makeItem(id: recentID, createdAt: now.addingTimeInterval(-60))
        ]
        let policy = RetentionPolicy(maxAgeInDays: 1)

        #expect(RetentionEngine().itemIDsToExpire(policy: policy, on: items) == [oldID])
    }

    @Test func dayExpiryIncludesPinnedItems() {
        let pinnedOldID = UUID()
        let unpinnedOldID = UUID()
        let items = [
            makeItem(id: pinnedOldID, createdAt: now.addingTimeInterval(-86_400 * 10), pinned: true),
            makeItem(id: unpinnedOldID, createdAt: now.addingTimeInterval(-86_400 * 9))
        ]
        let policy = RetentionPolicy(maxAgeInDays: 2)

        #expect(RetentionEngine().itemIDsToExpire(policy: policy, on: items) == [pinnedOldID, unpinnedOldID])
    }

    @Test func byteLimitDeletesOldestUntilUnderThreshold() {
        let oldestID = UUID()
        let middleID = UUID()
        let newestID = UUID()
        let items = [
            makeItem(id: oldestID, createdAt: now.addingTimeInterval(-30), byteCount: 4),
            makeItem(id: middleID, createdAt: now.addingTimeInterval(-20), byteCount: 3),
            makeItem(id: newestID, createdAt: now.addingTimeInterval(-10), byteCount: 2)
        ]
        let policy = RetentionPolicy(maxStorageBytes: 5)

        #expect(RetentionEngine().itemIDsToExpire(policy: policy, on: items) == [oldestID])
    }

    @Test func byteLimitIncludesPinnedItemsInOldestFirstOrder() throws {
        let pinnedOldestID = UUID()
        let unpinnedMiddleID = UUID()
        let newestID = UUID()
        let items = [
            makeItem(id: pinnedOldestID, createdAt: now.addingTimeInterval(-30), byteCount: 8, pinned: true),
            makeItem(id: unpinnedMiddleID, createdAt: now.addingTimeInterval(-20), byteCount: 3),
            makeItem(id: newestID, createdAt: now.addingTimeInterval(-10), byteCount: 2)
        ]
        let policy = RetentionPolicy(maxStorageBytes: 4)

        #expect(RetentionEngine().itemIDsToExpire(policy: policy, on: items) == [pinnedOldestID, unpinnedMiddleID])
    }

    @Test func byteLimitExpiresOversizedPinnedHistory() {
        let pinnedOnly = makeItem(
            id: UUID(),
            createdAt: now.addingTimeInterval(-30),
            byteCount: 100,
            pinned: true
        )
        let policy = RetentionPolicy(maxStorageBytes: 1)

        #expect(RetentionEngine().itemIDsToExpire(policy: policy, on: [pinnedOnly]) == [pinnedOnly.id])
    }

    @Test func mixedPolicyCombinesAndOrdersDeletionsOldestFirst() throws {
        let expiredPinnedID = UUID()
        let oldestCandidateID = UUID()
        let expiredRecentID = UUID()
        let retainedID = UUID()
        let items = [
            makeItem(id: expiredPinnedID, createdAt: now.addingTimeInterval(-40), byteCount: 6, pinned: true),
            makeItem(id: oldestCandidateID, createdAt: now.addingTimeInterval(-30), byteCount: 4),
            makeItem(id: expiredRecentID, createdAt: now.addingTimeInterval(-15), byteCount: 3),
            makeItem(id: retainedID, createdAt: now.addingTimeInterval(-5), byteCount: 2)
        ]
        let policy = RetentionPolicy(maxAgeInDays: 1 / 24 / 60, maxStorageBytes: 7)

        #expect(RetentionEngine().itemIDsToExpire(policy: policy, on: items) == [
            expiredPinnedID,
            oldestCandidateID,
            expiredRecentID,
            retainedID,
        ])
    }
}
