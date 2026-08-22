import Foundation

public struct AppExclusionList: Sendable {
    private var excludedBundleIDs: Set<String> = []

    public init() {}

    public mutating func add(_ bundleID: String) {
        excludedBundleIDs.insert(bundleID)
    }

    public mutating func remove(_ bundleID: String) {
        excludedBundleIDs.remove(bundleID)
    }

    public func isExcluded(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return excludedBundleIDs.contains(bundleID)
    }

    public var allExcluded: [String] {
        Array(excludedBundleIDs).sorted()
    }
}
