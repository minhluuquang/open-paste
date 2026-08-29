import AppKit
import ImageIO
import OpenPasteCore
@preconcurrency import VisionKit

/// Caches one VisionKit image analysis per image for the lifetime of a search session.
@MainActor
final class ImageSearchHighlightCache {
    typealias AnalyzeImage = @Sendable (Data) async -> ImageAnalysis?

    private struct Entry {
        let contentHash: String
        let task: Task<ImageAnalysis?, Never>
    }

    private let analyzeImage: AnalyzeImage
    private var entries: [UUID: Entry] = [:]
    private(set) var generation = 0

    init() {
        let analyzer = ImageAnalyzer()
        analyzeImage = { imageData in
            let preparedImage = await Task.detached(priority: .userInitiated) {
                Self.prepareImage(imageData)
            }.value
            guard ImageAnalyzer.isSupported,
                  let preparedImage else {
                return nil
            }
            return try? await analyzer.analyze(
                preparedImage.image,
                orientation: preparedImage.orientation,
                configuration: ImageAnalyzer.Configuration([.text])
            )
        }
    }

    init(analyzeImage: @escaping AnalyzeImage) {
        self.analyzeImage = analyzeImage
    }

    func analysis(for itemID: UUID, imageData: Data) async -> ImageAnalysis? {
        let requestGeneration = generation
        let contentHash = await Task.detached(priority: .userInitiated) {
            ContentHasher.sha256Hex(imageData)
        }.value
        guard generation == requestGeneration, !Task.isCancelled else { return nil }
        let task: Task<ImageAnalysis?, Never>
        if let entry = entries[itemID], entry.contentHash == contentHash {
            task = entry.task
        } else {
            entries[itemID]?.task.cancel()
            task = Task { [analyzeImage] in
                await analyzeImage(imageData)
            }
            entries[itemID] = Entry(contentHash: contentHash, task: task)
        }
        let analysis = await task.value
        guard generation == requestGeneration, !Task.isCancelled else { return nil }
        return analysis
    }

    func invalidate(itemID: UUID) {
        entries.removeValue(forKey: itemID)?.task.cancel()
        generation += 1
    }

    func cancel() {
        generation += 1
        for entry in entries.values {
            entry.task.cancel()
        }
        entries.removeAll()
    }

    nonisolated private static func prepareImage(_ imageData: Data) -> PreparedImage? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        return PreparedImage(image: image, orientation: orientation(from: source))
    }

    nonisolated private static func orientation(
        from source: CGImageSource
    ) -> CGImagePropertyOrientation {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let rawOrientation = properties[kCGImagePropertyOrientation] as? NSNumber,
              let orientation = CGImagePropertyOrientation(rawValue: rawOrientation.uint32Value) else {
            return .up
        }
        return orientation
    }
}

private struct PreparedImage: @unchecked Sendable {
    let image: CGImage
    let orientation: CGImagePropertyOrientation
}

/// Calculates transcript ranges for ordinary word prefixes and complete quoted phrases.
enum ImageSearchHighlightRanges {
    struct Query: Sendable {
        fileprivate let components: [Component]

        var isEmpty: Bool {
            components.isEmpty
        }
    }

    static func parseQuery(_ query: String) -> Query {
        Query(components: parse(query))
    }

    static func matchingRanges(query: String, transcript: String) -> [Range<String.Index>] {
        matchingRanges(query: parseQuery(query), transcript: transcript)
    }

    static func matchingRanges(query: Query, transcript: String) -> [Range<String.Index>] {
        let components = query.components
        guard !components.isEmpty, !transcript.isEmpty else { return [] }
        var ranges = Set<NSRange>()
        let fullRange = transcript.startIndex..<transcript.endIndex

        for component in components {
            switch component {
            case .prefix(let term):
                transcript.enumerateSubstrings(in: fullRange, options: .byWords) { word, range, _, _ in
                    guard let word,
                          normalize(word).hasPrefix(normalize(term)) else { return }
                    ranges.insert(NSRange(range, in: transcript))
                }
            case .phrase(let phrase):
                var searchRange = fullRange
                while let match = transcript.range(
                    of: phrase,
                    options: [.caseInsensitive, .diacriticInsensitive],
                    range: searchRange,
                    locale: .autoupdatingCurrent
                ) {
                    ranges.insert(NSRange(match, in: transcript))
                    guard match.upperBound < transcript.endIndex else { break }
                    searchRange = match.upperBound..<transcript.endIndex
                }
            }
        }

        return ranges
            .sorted {
                if $0.location != $1.location { return $0.location < $1.location }
                return $0.length < $1.length
            }
            .compactMap { Range($0, in: transcript) }
    }

    private static func parse(_ query: String) -> [Component] {
        var components: [Component] = []
        var ordinaryText = ""
        var index = query.startIndex

        func appendOrdinaryTerms() {
            components.append(contentsOf: ordinaryText
                .split(whereSeparator: \.isWhitespace)
                .map { .prefix(String($0)) })
            ordinaryText.removeAll(keepingCapacity: true)
        }

        while index < query.endIndex {
            guard query[index] == "\"" else {
                ordinaryText.append(query[index])
                index = query.index(after: index)
                continue
            }
            let phraseStart = query.index(after: index)
            guard let phraseEnd = query[phraseStart...].firstIndex(of: "\"") else {
                ordinaryText.append(contentsOf: query[phraseStart...])
                break
            }
            appendOrdinaryTerms()
            let phrase = query[phraseStart..<phraseEnd]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !phrase.isEmpty {
                components.append(.phrase(phrase))
            }
            index = query.index(after: phraseEnd)
        }
        appendOrdinaryTerms()
        return components
    }

    private static func normalize(_ text: String) -> String {
        text.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: .autoupdatingCurrent
        )
    }

    fileprivate enum Component: Sendable {
        case prefix(String)
        case phrase(String)
    }
}
