import Foundation

/// Compiles clipboard search text into one bound, syntax-safe FTS5 expression.
enum ClipboardFTSQueryCompiler {
    static func compile(_ query: String) -> String? {
        let components = parse(query)
        guard !components.isEmpty else { return nil }

        return components.map { component in
            switch component {
            case .prefix(let term):
                "\"\(escape(term))\"*"
            case .phrase(let phrase):
                "\"\(escape(phrase))\""
            }
        }.joined(separator: " AND ")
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

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: "\"\"")
    }

    private enum Component {
        case prefix(String)
        case phrase(String)
    }
}
