import Foundation

/// Groups stored clipboard formats into the five user-facing search content types.
public enum ClipboardSearchContentType: String, CaseIterable, Codable, Hashable, Sendable {
    case text
    case image
    case link
    case file
    case color

    /// Returns the user-facing search type for a stored clipboard content type.
    public init(contentType: ContentType) {
        switch contentType {
        case .text, .richText:
            self = .text
        case .image:
            self = .image
        case .url:
            self = .link
        case .file:
            self = .file
        case .color:
            self = .color
        }
    }

    /// Lists the stored clipboard content types represented by this search type.
    public var storedContentTypes: Set<ContentType> {
        switch self {
        case .text:
            [.text, .richText]
        case .image:
            [.image]
        case .link:
            [.url]
        case .file:
            [.file]
        case .color:
            [.color]
        }
    }
}

/// Combines independent clipboard search filter categories with AND semantics.
public struct ClipboardSearchFilters: Equatable, Sendable {
    public var contentTypes: Set<ClipboardSearchContentType>
    public var sourceAppBundleIDs: Set<String>
    public var deviceIDs: Set<String>
    public var pinboardIDs: Set<UUID>
    public var dateInterval: DateInterval?

    public init(
        contentTypes: Set<ClipboardSearchContentType> = [],
        sourceAppBundleIDs: Set<String> = [],
        deviceIDs: Set<String> = [],
        pinboardIDs: Set<UUID> = [],
        dateInterval: DateInterval? = nil
    ) {
        self.contentTypes = contentTypes
        self.sourceAppBundleIDs = sourceAppBundleIDs
        self.deviceIDs = deviceIDs
        self.pinboardIDs = pinboardIDs
        self.dateInterval = dateInterval
    }

    /// Returns whether no filter category currently restricts clipboard search.
    public var isEmpty: Bool {
        contentTypes.isEmpty
            && sourceAppBundleIDs.isEmpty
            && deviceIDs.isEmpty
            && pinboardIDs.isEmpty
            && dateInterval == nil
    }
}

/// Carries the free-text query and complete replacement filter state for one search.
public struct ClipboardSearchRequest: Equatable, Sendable {
    public var query: String
    public var filters: ClipboardSearchFilters

    public init(query: String = "", filters: ClipboardSearchFilters = ClipboardSearchFilters()) {
        self.query = query
        self.filters = filters
    }
}

/// Identifies a collection in which a clipboard search result can be revealed.
public enum ClipboardSearchLocation: Equatable, Hashable, Sendable {
    case history
    case pinboard(UUID)
}

/// Pairs a matching clipboard item with its ordered reachable collection locations.
public struct ClipboardSearchResult: Sendable {
    public let item: ClipboardItem
    public let locations: [ClipboardSearchLocation]

    public init(item: ClipboardItem, locations: [ClipboardSearchLocation]) {
        self.item = item
        self.locations = locations
    }
}

/// Identifies one source-app filter by stable bundle ID and current display name.
public struct ClipboardSearchSourceAppOption: Equatable, Hashable, Sendable {
    public let bundleID: String
    public let name: String

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

/// Supplies dynamic source-app and device choices for clipboard search filters.
public struct ClipboardSearchFilterOptions: Equatable, Sendable {
    public var sourceApps: [ClipboardSearchSourceAppOption]
    public var deviceIDs: [String]

    public init(
        sourceApps: [ClipboardSearchSourceAppOption] = [],
        deviceIDs: [String] = []
    ) {
        self.sourceApps = sourceApps
        self.deviceIDs = deviceIDs
    }
}
