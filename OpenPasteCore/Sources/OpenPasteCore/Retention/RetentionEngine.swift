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

/// Chooses visible clipboard history rows that should expire under a retention policy.
public protocol RetentionManaging: Sendable {
    func itemIDsToExpire(policy: RetentionPolicy, on items: [ClipboardItem]) -> [UUID]
}

public final class RetentionEngine: RetentionManaging {
    public init() {}

    public func itemIDsToExpire(policy: RetentionPolicy, on items: [ClipboardItem]) -> [UUID] {
        var candidatesByID: [UUID: ClipboardItem] = [:]

        if let maxDays = policy.maxAgeInDays {
            let cutoff = Date().addingTimeInterval(-TimeInterval(maxDays) * 86_400)
            for item in items where item.createdAt < cutoff {
                candidatesByID[item.id] = item
            }
        }

        let totalBytes = items.reduce(0) { $0 + Int64($1.contentData.count) }
        if let storageLimit = policy.maxStorageBytes, totalBytes > storageLimit {
            var retainedBytes = totalBytes
            let oldestFirst = items
                .sorted { lhs, rhs in
                    if lhs.createdAt != rhs.createdAt {
                        return lhs.createdAt < rhs.createdAt
                    }
                    return lhs.id.uuidString < rhs.id.uuidString
                }

            for item in oldestFirst where retainedBytes > storageLimit {
                candidatesByID[item.id] = item
                retainedBytes -= Int64(item.contentData.count)
            }
        }

        return candidatesByID.values
            .sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }
            .map(\.id)
    }

}
