import Testing
import Foundation
@testable import OpenPasteCore

struct RetentionEngineTests {
    private func makeItem(createdAt: Date, byteCount: Int = 1) -> ClipboardItem {
        ClipboardItem(
            contentType: .text,
            contentData: Data(repeating: 0, count: byteCount),
            createdAt: createdAt,
            deviceID: "test-device"
        )
    }

    @Test func unlimitedPolicyRetainsAllItems() {
        let now = Date()
        let old = makeItem(createdAt: now.addingTimeInterval(-86_400 * 2))

        #expect(RetentionEngine().itemIDsToExpire(policy: .unlimited, on: [old]).isEmpty)
    }

    @Test func dayExpiryDeletesOldUnpinnedItems() {
        let now = Date()
        let old = makeItem(createdAt: now.addingTimeInterval(-86_400 - 1))
        let recent = makeItem(createdAt: now.addingTimeInterval(-60))
        let policy = RetentionPolicy(maxAgeInDays: 1)

        #expect(RetentionEngine().itemIDsToExpire(policy: policy, on: [old, recent]) == [old.id])
    }

    @Test func byteLimitDeletesOldestUntilUnderThreshold() {
        let now = Date()
        let oldest = makeItem(createdAt: now.addingTimeInterval(-30), byteCount: 4)
        let middle = makeItem(createdAt: now.addingTimeInterval(-20), byteCount: 3)
        let newest = makeItem(createdAt: now.addingTimeInterval(-10), byteCount: 2)
        let policy = RetentionPolicy(maxStorageBytes: 5)

        #expect(
            RetentionEngine().itemIDsToExpire(policy: policy, on: [oldest, middle, newest])
                == [oldest.id])
    }

    @Test func byteLimitExpiresSingleOversizedItem() {
        let now = Date()
        let oversized = makeItem(createdAt: now.addingTimeInterval(-30), byteCount: 100)
        let policy = RetentionPolicy(maxStorageBytes: 1)

        #expect(
            RetentionEngine().itemIDsToExpire(policy: policy, on: [oversized])
                == [oversized.id])
    }

    @Test func mixedPolicyCombinesAndOrdersDeletionsOldestFirst() {
        let now = Date()
        let ageAndByteCandidate = makeItem(
            createdAt: now.addingTimeInterval(-86_400 * 2),
            byteCount: 5
        )
        let byteCandidate = makeItem(
            createdAt: now.addingTimeInterval(-43_200),
            byteCount: 4
        )
        let retained = makeItem(
            createdAt: now.addingTimeInterval(-60),
            byteCount: 1
        )
        let policy = RetentionPolicy(maxAgeInDays: 1, maxStorageBytes: 4)

        #expect(
            RetentionEngine().itemIDsToExpire(
                policy: policy,
                on: [retained, byteCandidate, ageAndByteCandidate]
            ) == [ageAndByteCandidate.id, byteCandidate.id]
        )
    }
}
