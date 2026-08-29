import AppKit
import OpenPasteCore
import Testing
@preconcurrency import VisionKit

@testable import OpenPaste

private final class AnalysisInvocationCounter: @unchecked Sendable {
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

private actor ControlledNilImageAnalysis {
    private var continuation: CheckedContinuation<Void, Never>?
    private var requested = false

    func waitForCompletion() async {
        requested = true
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func waitUntilRequested() async {
        while !requested {
            await Task.yield()
        }
    }

    func finish() {
        continuation?.resume()
        continuation = nil
    }
}

@MainActor
struct ImageSearchHighlightTests {
    @Test func rangesMatchPrefixesPhrasesMultipleWordsAndDiacritics() {
        let transcript = "Résumé roadmap. Resume review. alpha roadmap and alpha roadmap."

        let prefixRanges = ImageSearchHighlightRanges.matchingRanges(
            query: "res",
            transcript: transcript
        )
        #expect(strings(for: prefixRanges, in: transcript) == ["Résumé", "Resume"])

        let phraseRanges = ImageSearchHighlightRanges.matchingRanges(
            query: "\"alpha roadmap\"",
            transcript: transcript
        )
        #expect(strings(for: phraseRanges, in: transcript) == ["alpha roadmap", "alpha roadmap"])

        let combinedRanges = ImageSearchHighlightRanges.matchingRanges(
            query: "road rev",
            transcript: transcript
        )
        #expect(strings(for: combinedRanges, in: transcript) == [
            "roadmap", "review", "roadmap", "roadmap",
        ])
    }

    @Test func rangeCalculationUsesOnlyFreeTextQuery() {
        let transcript = "Text Image Current Mac meeting notes"

        #expect(ImageSearchHighlightRanges.matchingRanges(query: "", transcript: transcript).isEmpty)
        #expect(strings(
            for: ImageSearchHighlightRanges.matchingRanges(query: "meet", transcript: transcript),
            in: transcript
        ) == ["meeting"])
    }

    @Test func cacheReusesFailedAnalysisAndCancelRejectsPendingCompletion() async {
        let counter = AnalysisInvocationCounter()
        let cache = ImageSearchHighlightCache { _ in
            counter.increment()
            return nil
        }
        let itemID = UUID()
        let imageData = Data("image".utf8)

        _ = await cache.analysis(for: itemID, imageData: imageData)
        _ = await cache.analysis(for: itemID, imageData: imageData)
        #expect(counter.value == 1)

        let controlled = ControlledNilImageAnalysis()
        let cancellableCache = ImageSearchHighlightCache { _ in
            await controlled.waitForCompletion()
            return nil
        }
        let request = Task {
            await cancellableCache.analysis(for: itemID, imageData: imageData)
        }
        await controlled.waitUntilRequested()
        cancellableCache.cancel()
        await controlled.finish()

        #expect(await request.value == nil)
    }
    @Test func thumbnailCacheCoalescesUnchangedImageDownsampling() async throws {
        let counter = AnalysisInvocationCounter()
        let cache = ClipboardImageThumbnailCache { data, maximumPixelSize in
            counter.increment()
            return ClipboardImageThumbnailCache.downsample(
                data,
                maximumPixelSize: maximumPixelSize
            )
        }
        let pngData = try #require(Data(
            base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
        let item = ClipboardItem(
            contentType: .image,
            contentData: pngData,
            deviceID: "test"
        )

        let first = await cache.thumbnail(for: item)
        let second = await cache.thumbnail(for: item)

        #expect(first?.pixelWidth == 1)
        #expect(second?.pixelHeight == 1)
        #expect(counter.value == 1)
    }

    @Test func reusedCardRejectsLateThumbnailCompletion() async throws {
        let firstData = Data("first".utf8)
        let secondData = Data("second".utf8)
        let firstDecodeStarted = DispatchSemaphore(value: 0)
        let allowFirstDecode = DispatchSemaphore(value: 0)
        let cache = ClipboardImageThumbnailCache { data, _ in
            let width: Int
            if data == firstData {
                firstDecodeStarted.signal()
                allowFirstDecode.wait()
                width = 1
            } else {
                width = 2
            }
            guard let image = makeTestCGImage(width: width) else { return nil }
            return ClipboardDecodedThumbnail(
                image: image,
                pixelWidth: width,
                pixelHeight: 1
            )
        }
        let first = ClipboardItem(
            contentType: .image,
            contentData: firstData,
            deviceID: "test"
        )
        let second = ClipboardItem(
            contentType: .image,
            contentData: secondData,
            deviceID: "test"
        )
        let card = ClipboardCardView(frame: .zero, thumbnailCache: cache)
        card.configure(
            item: first,
            presentation: CardContentPresenter().presentation(for: first),
            generation: 1
        )
        await waitForSignal(firstDecodeStarted)

        card.configure(
            item: second,
            presentation: CardContentPresenter().presentation(for: second),
            generation: 2
        )
        for _ in 0..<100 where card.previewImageForTesting?.size.width != 2 {
            await Task.yield()
        }
        #expect(card.previewImageForTesting?.size.width == 2)

        allowFirstDecode.signal()
        for _ in 0..<10 {
            await Task.yield()
        }
        #expect(card.item?.id == second.id)
        #expect(card.previewImageForTesting?.size.width == 2)
    }


    @Test func exitingSearchRemovesOverlayAndPreventsStaleCardApplication() {
        let panel = ClipboardPanelView(frame: NSRect(x: 0, y: 0, width: 800, height: 250))
        let image = ClipboardItem(
            contentType: .image,
            contentData: Data("not-decodable".utf8),
            searchText: "meeting notes",
            deviceID: "test"
        )
        panel.updateSearch(
            results: [ClipboardSearchResult(item: image, locations: [.history])],
            filterOptions: ClipboardSearchFilterOptions(),
            pinboards: [],
            request: ClipboardSearchRequest(query: "meet")
        )
        panel.layoutCollectionViewForTesting()
        #expect(descendants(of: panel).contains(where: { $0 is ImageAnalysisOverlayView }))

        panel.endSearch()

        #expect(!descendants(of: panel).contains(where: { $0 is ImageAnalysisOverlayView }))
    }

    private func waitForSignal(_ semaphore: DispatchSemaphore) async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                semaphore.wait()
                continuation.resume()
            }
        }
    }

    private func strings(
        for ranges: [Range<String.Index>],
        in transcript: String
    ) -> [String] {
        ranges.map { String(transcript[$0]) }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}

private func makeTestCGImage(width: Int) -> CGImage? {
    guard let context = CGContext(
        data: nil,
        width: width,
        height: 1,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        return nil
    }
    context.setFillColor(NSColor.systemBlue.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: width, height: 1))
    return context.makeImage()
}
