import AppKit
import OpenPasteCore
import Testing
@preconcurrency import VisionKit

@testable import OpenPaste

@MainActor
struct ImageSearchHighlightTests {
    @Test func rangesMatchPrefixesPhrasesMultipleWordsAndDiacritics() {
        let transcript = "Résumé roadmap. Resume review. alpha roadmap and alpha roadmap."

        #expect(ImageSearchHighlightRanges.matchingRanges(query: "", transcript: transcript).isEmpty)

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

    @Test func endingSearchRemovesImageAnalysisOverlay() {
        let panel = ClipboardPanelView(frame: NSRect(x: 0, y: 0, width: 800, height: 295))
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
