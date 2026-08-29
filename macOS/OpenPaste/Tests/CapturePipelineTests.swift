import Foundation
import OpenPasteCore
import Testing

@testable import OpenPaste

private final class SequenceCaptureService: ClipboardCapturing, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [ClipboardItem?]

    init(_ items: [ClipboardItem?]) {
        self.items = items
    }

    func captureItem() -> ClipboardItem? {
        lock.withLock {
            guard !items.isEmpty else { return nil }
            return items.removeFirst()
        }
    }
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

private actor GatedImageTextRecognizer: ImageTextRecognizing {
    private var recognitionContinuation: CheckedContinuation<String?, any Error>?
    private var requestContinuation: CheckedContinuation<Void, Never>?
    private var wasRequested = false

    func recognizeText(in imageData: Data) async throws -> String? {
        wasRequested = true
        requestContinuation?.resume()
        requestContinuation = nil
        return try await withCheckedThrowingContinuation { continuation in
            recognitionContinuation = continuation
        }
    }

    func waitUntilRequested() async {
        guard !wasRequested else { return }
        await withCheckedContinuation { continuation in
            requestContinuation = continuation
        }
    }

    func succeed(with transcript: String?) {
        recognitionContinuation?.resume(returning: transcript)
        recognitionContinuation = nil
    }
}

@MainActor
struct CapturePipelineTests {
    @Test func excludedSourceIsNotStored() async throws {
        let (storage, databaseURL) = try makeStorage()
        defer { try? FileManager.default.removeItem(at: databaseURL.deletingLastPathComponent()) }
        var exclusions = AppExclusionList()
        exclusions.add("com.apple.Passwords")
        let pipeline = CapturePipeline(
            captureService: SequenceCaptureService([.password]),
            exclusions: exclusions,
            storage: storage
        )

        await pipeline.processPasteboardChange()

        #expect(try storage.fetchHistoryItems().isEmpty)
    }

    @Test func pausedPipelineDoesNotCapture() async throws {
        let (storage, databaseURL) = try makeStorage()
        defer { try? FileManager.default.removeItem(at: databaseURL.deletingLastPathComponent()) }
        let pipeline = CapturePipeline(
            captureService: SequenceCaptureService([.text]),
            exclusions: AppExclusionList(),
            storage: storage
        )
        await pipeline.setPaused(true)

        await pipeline.processPasteboardChange()

        #expect(try storage.fetchHistoryItems().isEmpty)
    }

    @Test func captureAppliesRetentionAndPreservesExpiredPinnedItem() async throws {
        let (storage, databaseURL) = try makeStorage()
        defer { try? FileManager.default.removeItem(at: databaseURL.deletingLastPathComponent()) }
        let pinned = ClipboardItem(
            contentType: .text,
            contentData: Data("expired pinned payload".utf8),
            searchText: "expired pinned payload",
            createdAt: Date(timeIntervalSince1970: 1),
            deviceID: "test-device"
        )
        try storage.insert(pinned)
        let board = try storage.createPinboard(name: "Saved", colorIndex: 0, containing: [pinned.id])
        let captured = ClipboardItem(
            contentType: .text,
            contentData: Data("new".utf8),
            searchText: "new",
            createdAt: Date(timeIntervalSince1970: 2),
            deviceID: "test-device"
        )
        let pipeline = CapturePipeline(
            captureService: SequenceCaptureService([captured]),
            exclusions: AppExclusionList(),
            storage: storage
        )
        await pipeline.setRetentionPolicy(
            RetentionPolicy(maxStorageBytes: Int64(captured.contentData.count))
        )

        await pipeline.processPasteboardChange()

        #expect(try storage.fetchHistoryItems().map(\.id) == [captured.id])
        #expect(try storage.fetchPinboardItems(pinboardID: board.id).map(\.id) == [pinned.id])
        #expect(try storage.count() == 2)
    }

    @Test func suppressedPastebackConsumesOnlyTheStagedChange() async throws {
        let (storage, databaseURL) = try makeStorage()
        defer { try? FileManager.default.removeItem(at: databaseURL.deletingLastPathComponent()) }
        let stagedPasteback = ClipboardItem(
            contentType: .text,
            contentData: Data("staged pasteback".utf8),
            searchText: "staged pasteback",
            deviceID: "test-device"
        )
        let userCopy = ClipboardItem(
            contentType: .text,
            contentData: Data("distinct user copy".utf8),
            searchText: "distinct user copy",
            createdAt: Date(timeIntervalSince1970: 2),
            deviceID: "test-device"
        )
        let copyAfterCanceledSuppression = ClipboardItem(
            contentType: .text,
            contentData: Data("copy after canceled suppression".utf8),
            searchText: "copy after canceled suppression",
            createdAt: Date(timeIntervalSince1970: 3),
            deviceID: "test-device"
        )
        let pipeline = CapturePipeline(
            captureService: SequenceCaptureService([
                stagedPasteback,
                userCopy,
                copyAfterCanceledSuppression,
            ]),
            exclusions: AppExclusionList(),
            storage: storage
        )
        await pipeline.suppressNextCapture()

        await pipeline.processPasteboardChange()
        await pipeline.processPasteboardChange()

        var history = try storage.fetchHistoryItems()
        #expect(history.map(\.id) == [userCopy.id])
        #expect(history.map(\.contentData) == [userCopy.contentData])

        await pipeline.suppressNextCapture()
        await pipeline.cancelSuppressedCapture()
        await pipeline.processPasteboardChange()

        history = try storage.fetchHistoryItems()
        #expect(history.map(\.id) == [copyAfterCanceledSuppression.id, userCopy.id])
    }


    @Test func imagePersistsBeforeOCRAndIndexesTrimmedTextOnStoredIdentity() async throws {
        let (storage, databaseURL) = try makeStorage()
        defer { try? FileManager.default.removeItem(at: databaseURL.deletingLastPathComponent()) }
        let storedImage = ClipboardItem(
            contentType: .image,
            contentData: Data("shared-image-bytes".utf8),
            createdAt: Date(timeIntervalSince1970: 1),
            deviceID: "test-device"
        )
        try storage.insert(storedImage)
        let board = try storage.createPinboard(
            name: "Saved",
            colorIndex: 0,
            containing: [storedImage.id]
        )
        try storage.expireHistoryItems(ids: [storedImage.id])
        let recognizer = GatedImageTextRecognizer()
        let incomingImage = ClipboardItem(
            contentType: .image,
            contentData: storedImage.contentData,
            createdAt: Date(timeIntervalSince1970: 2),
            deviceID: "test-device"
        )
        let pipeline = CapturePipeline(
            captureService: SequenceCaptureService([]),
            exclusions: AppExclusionList(),
            storage: storage,
            imageTextRecognizer: recognizer
        )

        let captureTask = Task { await pipeline.insert(incomingImage) }
        await recognizer.waitUntilRequested()

        #expect(try storage.fetchHistoryItems().map(\.id) == [storedImage.id])
        #expect(try storage.fetchPinboardItems(pinboardID: board.id).map(\.id) == [storedImage.id])
        #expect(try storage.fetchHistoryItems().first?.searchText == nil)

        await recognizer.succeed(with: "  meeting notes  ")
        await captureTask.value

        let results = try await storage.search(ClipboardSearchRequest(query: "meeting"))
        #expect(results.map(\.item.id) == [storedImage.id])
        #expect(results.first?.item.searchText == "meeting notes")
    }

    @Test func imageRemainsCapturedWhenOCRProducesNoSearchableText() async throws {
        let outcomes: [Result<String?, ImageTextRecognizerTestError>] = [
            .success(nil),
            .success("  \n"),
            .failure(.failed),
        ]

        for (index, outcome) in outcomes.enumerated() {
            let (storage, databaseURL) = try makeStorage()
            defer { try? FileManager.default.removeItem(at: databaseURL.deletingLastPathComponent()) }
            let image = ClipboardItem(
                contentType: .image,
                contentData: Data("image-\(index)".utf8),
                deviceID: "test-device"
            )
            let pipeline = CapturePipeline(
                captureService: SequenceCaptureService([]),
                exclusions: AppExclusionList(),
                storage: storage,
                imageTextRecognizer: FixedImageTextRecognizer(result: outcome)
            )

            await pipeline.insert(image)

            let reopened = try SQLiteStorage(path: databaseURL.path)
            let stored = try #require(reopened.fetchHistoryItems().first)
            #expect(stored.id == image.id)
            #expect(stored.contentData == image.contentData)
            #expect(stored.searchText == nil)
        }
    }

    @Test func deletingImageWhileOCRRunsDoesNotResurrectIt() async throws {
        let (storage, databaseURL) = try makeStorage()
        defer { try? FileManager.default.removeItem(at: databaseURL.deletingLastPathComponent()) }
        let recognizer = GatedImageTextRecognizer()
        let image = ClipboardItem(
            contentType: .image,
            contentData: Data("deleted-image".utf8),
            deviceID: "test-device"
        )
        let pipeline = CapturePipeline(
            captureService: SequenceCaptureService([]),
            exclusions: AppExclusionList(),
            storage: storage,
            imageTextRecognizer: recognizer
        )

        let captureTask = Task { await pipeline.insert(image) }
        await recognizer.waitUntilRequested()
        try storage.deleteItems(ids: [image.id])
        await recognizer.succeed(with: "late transcript")
        await captureTask.value

        #expect(try storage.count() == 0)
        #expect(try await storage.search(ClipboardSearchRequest(query: "late")).isEmpty)
    }

    private func makeStorage() throws -> (SQLiteStorage, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("openpaste-capture-pipeline-\(UUID().uuidString)", isDirectory: true)
        let databaseURL = directory.appendingPathComponent("history.sqlite")
        return (try SQLiteStorage(path: databaseURL.path), databaseURL)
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
