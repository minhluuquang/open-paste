import Foundation
import Testing
import OpenPasteCore
@testable import OpenPaste

struct MockCaptureService: ClipboardCapturing {
    var item: ClipboardItem?

    func captureItem() -> ClipboardItem? { item }
}
struct SearchTextUpdateAttempt: Equatable {
    let itemID: UUID
    let searchText: String?
    let didUpdate: Bool
}

private enum ImageTextRecognizerTestError: Error, Sendable {
    case failed
}

private struct FixedImageTextRecognizer: ImageTextRecognizing {
    let result: Result<String?, ImageTextRecognizerTestError>

    func recognizeText(in imageData: Data) async throws -> String? {
        try result.get()
    }
}

private actor ControlledImageTextRecognizer: ImageTextRecognizing {
    private var continuation: CheckedContinuation<String?, any Error>?
    private var didReceiveRequest = false

    func recognizeText(in imageData: Data) async throws -> String? {
        didReceiveRequest = true
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    func waitUntilRequested() async {
        while !didReceiveRequest {
            await Task.yield()
        }
    }

    func succeed(with transcript: String?) {
        let continuation = continuation
        self.continuation = nil
        continuation?.resume(returning: transcript)
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock(); defer { lock.unlock() }
        count += 1
    }
}


final class MockStorage: StorageServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [ClipboardItem] = []
    private var visibleItemIDs = Set<UUID>()
    private var pinboards: [Pinboard] = []
    private var pinboardItemIDs: [UUID: [UUID]] = [:]
    private(set) var insertedItems: [ClipboardItem] = []
    private(set) var deletedIDs: [UUID] = []
    private(set) var searchTextUpdateAttempts: [SearchTextUpdateAttempt] = []

    @discardableResult
    func insert(_ item: ClipboardItem) throws -> UUID {
        lock.lock(); defer { lock.unlock() }
        if let index = items.firstIndex(where: { $0.contentData == item.contentData }) {
            let persistedID = items[index].id
            items[index].searchText = item.searchText
            items[index].sourceAppBundleID = item.sourceAppBundleID
            items[index].sourceAppName = item.sourceAppName
            items[index].createdAt = item.createdAt
            items[index].deviceID = item.deviceID
            items[index].metadata = item.metadata
            visibleItemIDs.insert(persistedID)
            insertedItems.append(item)
            return persistedID
        }

        items.insert(item, at: 0)
        visibleItemIDs.insert(item.id)
        insertedItems.append(item)
        return item.id
    }
    func updateSearchText(_ searchText: String?, forItemID id: UUID) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            searchTextUpdateAttempts.append(
                SearchTextUpdateAttempt(itemID: id, searchText: searchText, didUpdate: false)
            )
            return false
        }
        items[index].searchText = searchText
        searchTextUpdateAttempts.append(
            SearchTextUpdateAttempt(itemID: id, searchText: searchText, didUpdate: true)
        )
        return true
    }

    func search(_ request: ClipboardSearchRequest) async throws -> [ClipboardSearchResult] {
        try searchSynchronously(request)
    }

    private func searchSynchronously(
        _ request: ClipboardSearchRequest
    ) throws -> [ClipboardSearchResult] {
        lock.lock(); defer { lock.unlock() }
        let terms = request.query
            .replacingOccurrences(of: "\"", with: "")
            .split(whereSeparator: \.isWhitespace)
            .map { normalizedSearchText(String($0)) }

        return items
            .filter { item in
                guard visibleItemIDs.contains(item.id) || item.pinnedPinboardID != nil else {
                    return false
                }
                let words = normalizedSearchText(item.searchText ?? "")
                    .split { !$0.isLetter && !$0.isNumber }
                guard terms.allSatisfy({ term in words.contains(where: { $0.hasPrefix(term) }) }) else {
                    return false
                }
                let filters = request.filters
                guard filters.contentTypes.isEmpty
                        || filters.contentTypes.contains(ClipboardSearchContentType(contentType: item.contentType)),
                      filters.sourceAppBundleIDs.isEmpty
                        || item.sourceAppBundleID.map(filters.sourceAppBundleIDs.contains) == true,
                      filters.deviceIDs.isEmpty || filters.deviceIDs.contains(item.deviceID),
                      filters.pinboardIDs.isEmpty
                        || item.pinnedPinboardID.map(filters.pinboardIDs.contains) == true else {
                    return false
                }
                guard let interval = filters.dateInterval else { return true }
                return item.createdAt >= interval.start && item.createdAt < interval.end
            }
            .sorted {
                if $0.createdAt != $1.createdAt {
                    return $0.createdAt > $1.createdAt
                }
                return $0.id.uuidString < $1.id.uuidString
            }
            .map { item in
                var locations: [ClipboardSearchLocation] = []
                if visibleItemIDs.contains(item.id) {
                    locations.append(.history)
                }
                if let pinboardID = item.pinnedPinboardID {
                    locations.append(.pinboard(pinboardID))
                }
                return ClipboardSearchResult(item: item, locations: locations)
            }
    }

    func fetchSearchFilterOptions() throws -> ClipboardSearchFilterOptions {
        lock.lock(); defer { lock.unlock() }
        let reachableItems = items
            .filter { visibleItemIDs.contains($0.id) || $0.pinnedPinboardID != nil }
            .sorted { $0.createdAt > $1.createdAt }
        var sourceAppsByBundleID: [String: ClipboardSearchSourceAppOption] = [:]
        for item in reachableItems {
            guard let bundleID = item.sourceAppBundleID, !bundleID.isEmpty else { continue }
            let trimmedName = item.sourceAppName?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = trimmedName.flatMap { $0.isEmpty ? nil : $0 } ?? bundleID
            if sourceAppsByBundleID[bundleID] == nil || sourceAppsByBundleID[bundleID]?.name == bundleID {
                sourceAppsByBundleID[bundleID] = ClipboardSearchSourceAppOption(
                    bundleID: bundleID,
                    name: displayName
                )
            }
        }
        return ClipboardSearchFilterOptions(
            sourceApps: sourceAppsByBundleID.values.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            },
            deviceIDs: Set(reachableItems.map(\.deviceID)).sorted {
                $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
            }
        )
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
        searchTextUpdateAttempts.removeAll()
    }

    private func normalizedSearchText(_ text: String) -> String {
        text.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: .autoupdatingCurrent
        )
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
    @Test func imageOCRPersistsImmediatelyThenUpdatesDeduplicatedIdentity() async throws {
        let storage = MockStorage()
        let persistedImage = ClipboardItem(
            contentType: .image,
            contentData: Data("shared-image".utf8),
            deviceID: "test-device"
        )
        try storage.insert(persistedImage)
        storage.resetTracking()
        let recognizer = ControlledImageTextRecognizer()
        let refreshCount = LockedCounter()
        let pipeline = CapturePipeline(
            captureService: MockCaptureService(item: nil),
            exclusions: AppExclusionList(),
            storage: storage,
            imageTextRecognizer: recognizer
        )
        await pipeline.setInsertHandler { refreshCount.increment() }
        let incomingImage = ClipboardItem(
            contentType: .image,
            contentData: persistedImage.contentData,
            deviceID: "test-device"
        )

        let captureTask = Task { await pipeline.insert(incomingImage) }
        await recognizer.waitUntilRequested()

        #expect(try storage.count() == 1)
        #expect(storage.searchTextUpdateAttempts.isEmpty)
        #expect(refreshCount.value == 1)

        let laterText = ClipboardItem(
            contentType: .text,
            contentData: Data("later capture".utf8),
            searchText: "later capture",
            deviceID: "test-device"
        )
        await pipeline.insert(laterText)
        #expect(try storage.count() == 2)
        #expect(refreshCount.value == 2)

        await recognizer.succeed(with: "  meeting notes  ")
        await captureTask.value

        #expect(storage.searchTextUpdateAttempts == [
            SearchTextUpdateAttempt(
                itemID: persistedImage.id,
                searchText: "meeting notes",
                didUpdate: true
            )
        ])
        #expect(try storage.fetchHistoryItems().first(where: { $0.id == persistedImage.id })?.searchText == "meeting notes")
        #expect(refreshCount.value == 3)
    }

    @Test func unsupportedAndEmptyOCRKeepImagesWithoutExtraRefresh() async throws {
        for transcript in [nil, "  \n"] as [String?] {
            let storage = MockStorage()
            let refreshCount = LockedCounter()
            let pipeline = CapturePipeline(
                captureService: MockCaptureService(item: nil),
                exclusions: AppExclusionList(),
                storage: storage,
                imageTextRecognizer: FixedImageTextRecognizer(result: .success(transcript))
            )
            await pipeline.setInsertHandler { refreshCount.increment() }
            let image = ClipboardItem(
                contentType: .image,
                contentData: Data(UUID().uuidString.utf8),
                deviceID: "test-device"
            )

            await pipeline.insert(image)

            #expect(try storage.count() == 1)
            #expect(storage.searchTextUpdateAttempts.isEmpty)
            #expect(refreshCount.value == 1)
        }
    }

    @Test func OCRFailureRetainsCapturedImage() async throws {
        let storage = MockStorage()
        let refreshCount = LockedCounter()
        let pipeline = CapturePipeline(
            captureService: MockCaptureService(item: nil),
            exclusions: AppExclusionList(),
            storage: storage,
            imageTextRecognizer: FixedImageTextRecognizer(result: .failure(.failed))
        )
        await pipeline.setInsertHandler { refreshCount.increment() }
        let image = ClipboardItem(
            contentType: .image,
            contentData: Data("failed-image".utf8),
            deviceID: "test-device"
        )

        await pipeline.insert(image)

        #expect(try storage.fetchHistoryItems().map(\.id) == [image.id])
        #expect(storage.searchTextUpdateAttempts.isEmpty)
        #expect(refreshCount.value == 1)
    }

    @Test func deletionBeforeOCRCompletionDoesNotResurrectOrRefreshItem() async throws {
        let storage = MockStorage()
        let recognizer = ControlledImageTextRecognizer()
        let refreshCount = LockedCounter()
        let pipeline = CapturePipeline(
            captureService: MockCaptureService(item: nil),
            exclusions: AppExclusionList(),
            storage: storage,
            imageTextRecognizer: recognizer
        )
        await pipeline.setInsertHandler { refreshCount.increment() }
        let image = ClipboardItem(
            contentType: .image,
            contentData: Data("deleted-image".utf8),
            deviceID: "test-device"
        )

        let captureTask = Task { await pipeline.insert(image) }
        await recognizer.waitUntilRequested()
        try storage.deleteItems(ids: [image.id])
        await recognizer.succeed(with: "late transcript")
        await captureTask.value

        #expect(try storage.count() == 0)
        #expect(storage.searchTextUpdateAttempts == [
            SearchTextUpdateAttempt(
                itemID: image.id,
                searchText: "late transcript",
                didUpdate: false
            )
        ])
        #expect(refreshCount.value == 1)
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
