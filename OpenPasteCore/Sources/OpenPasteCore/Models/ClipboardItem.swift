import Foundation

public enum ContentType: String, Codable, Sendable {
    case text
    case richText
    case image
    case url
    case color
    case file
}

public struct ClipboardItem: Identifiable, Codable, Sendable {
    public let id: UUID
    public let contentType: ContentType
    public let contentData: Data
    public var searchText: String?
    public var sourceAppBundleID: String?
    public var sourceAppName: String?
    public var createdAt: Date
    public var deviceID: String
    public var pinnedPinboardID: UUID?
    public var metadata: [String: String]

    public init(
        id: UUID = UUID(),
        contentType: ContentType,
        contentData: Data,
        searchText: String? = nil,
        sourceAppBundleID: String? = nil,
        sourceAppName: String? = nil,
        createdAt: Date = Date(),
        deviceID: String,
        pinnedPinboardID: UUID? = nil,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.contentType = contentType
        self.contentData = contentData
        self.searchText = searchText
        self.sourceAppBundleID = sourceAppBundleID
        self.sourceAppName = sourceAppName
        self.createdAt = createdAt
        self.deviceID = deviceID
        self.pinnedPinboardID = pinnedPinboardID
        self.metadata = metadata
    }
}
