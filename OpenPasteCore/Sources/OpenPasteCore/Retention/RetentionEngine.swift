import Foundation

public struct RetentionPolicy: Sendable {
    public var maxAgeInDays: Int?
    public var maxStorageBytes: Int64?

    public init(maxAgeInDays: Int? = nil, maxStorageBytes: Int64? = nil) {
        self.maxAgeInDays = maxAgeInDays
        self.maxStorageBytes = maxStorageBytes
    }

    public static let unlimited = RetentionPolicy(maxAgeInDays: nil, maxStorageBytes: nil)
}

public protocol RetentionManaging: Sendable {
    func enforce(policy: RetentionPolicy, on items: [ClipboardItem]) -> [UUID]
}

public final class RetentionEngine: RetentionManaging {
    public init() {}

    public func enforce(policy: RetentionPolicy, on items: [ClipboardItem]) -> [UUID] {
        var expiredIDs: [UUID] = []

        if let maxDays = policy.maxAgeInDays {
            let cutoff = Calendar.current.date(byAdding: .day, value: -maxDays, to: Date()) ?? Date()
            for item in items where item.createdAt < cutoff && item.pinnedPinboardID == nil {
                expiredIDs.append(item.id)
            }
        }

        return expiredIDs
    }
}
