import OSLog

/// Aggregate panel transition intervals that never record clipboard or user-identifying values.
enum PanelPerformanceTransition: Sendable {
    case panelReady
    case libraryRefresh
    case collectionSwitch
    case searchControlsReady
    case searchFirstResults
    case searchExit
    case snapshotApply
}

/// A begun panel performance interval that must be ended with the same transition name.
struct PanelPerformanceInterval {
    fileprivate let transition: PanelPerformanceTransition
    fileprivate let state: OSSignpostIntervalState
}

/// Emits privacy-safe Points of Interest for clipboard panel rendering transitions.
enum PanelPerformance {
    private static let signposter = OSSignposter(
        subsystem: "io.openpaste.OpenPaste",
        category: "PointsOfInterest"
    )

    static func begin(
        _ transition: PanelPerformanceTransition,
        cold: Bool,
        itemCount: Int = 0,
        cacheHit: Bool = false,
        representedCardCount: Int = 0
    ) -> PanelPerformanceInterval {
        let state: OSSignpostIntervalState
        switch transition {
        case .panelReady:
            state = signposter.beginInterval(
                "panel-ready",
                "mode=\(cold ? "cold" : "warm", privacy: .public) count=\(itemCount) cache-hit=\(cacheHit) represented=\(representedCardCount)"
            )
        case .libraryRefresh:
            state = signposter.beginInterval(
                "library-refresh",
                "mode=\(cold ? "cold" : "warm", privacy: .public) count=\(itemCount) cache-hit=\(cacheHit) represented=\(representedCardCount)"
            )
        case .collectionSwitch:
            state = signposter.beginInterval(
                "collection-switch",
                "mode=\(cold ? "cold" : "warm", privacy: .public) count=\(itemCount) cache-hit=\(cacheHit) represented=\(representedCardCount)"
            )
        case .searchControlsReady:
            state = signposter.beginInterval(
                "search-controls-ready",
                "mode=\(cold ? "cold" : "warm", privacy: .public) count=\(itemCount) cache-hit=\(cacheHit) represented=\(representedCardCount)"
            )
        case .searchFirstResults:
            state = signposter.beginInterval(
                "search-first-results",
                "mode=\(cold ? "cold" : "warm", privacy: .public) count=\(itemCount) cache-hit=\(cacheHit) represented=\(representedCardCount)"
            )
        case .searchExit:
            state = signposter.beginInterval(
                "search-exit",
                "mode=\(cold ? "cold" : "warm", privacy: .public) count=\(itemCount) cache-hit=\(cacheHit) represented=\(representedCardCount)"
            )
        case .snapshotApply:
            state = signposter.beginInterval(
                "snapshot-apply",
                "mode=\(cold ? "cold" : "warm", privacy: .public) count=\(itemCount) cache-hit=\(cacheHit) represented=\(representedCardCount)"
            )
        }
        return PanelPerformanceInterval(transition: transition, state: state)
    }

    static func end(
        _ interval: PanelPerformanceInterval,
        itemCount: Int,
        cacheHit: Bool,
        representedCardCount: Int
    ) {
        switch interval.transition {
        case .panelReady:
            signposter.endInterval(
                "panel-ready",
                interval.state,
                "count=\(itemCount) cache-hit=\(cacheHit) represented=\(representedCardCount)"
            )
        case .libraryRefresh:
            signposter.endInterval(
                "library-refresh",
                interval.state,
                "count=\(itemCount) cache-hit=\(cacheHit) represented=\(representedCardCount)"
            )
        case .collectionSwitch:
            signposter.endInterval(
                "collection-switch",
                interval.state,
                "count=\(itemCount) cache-hit=\(cacheHit) represented=\(representedCardCount)"
            )
        case .searchControlsReady:
            signposter.endInterval(
                "search-controls-ready",
                interval.state,
                "count=\(itemCount) cache-hit=\(cacheHit) represented=\(representedCardCount)"
            )
        case .searchFirstResults:
            signposter.endInterval(
                "search-first-results",
                interval.state,
                "count=\(itemCount) cache-hit=\(cacheHit) represented=\(representedCardCount)"
            )
        case .searchExit:
            signposter.endInterval(
                "search-exit",
                interval.state,
                "count=\(itemCount) cache-hit=\(cacheHit) represented=\(representedCardCount)"
            )
        case .snapshotApply:
            signposter.endInterval(
                "snapshot-apply",
                interval.state,
                "count=\(itemCount) cache-hit=\(cacheHit) represented=\(representedCardCount)"
            )
        }
    }
}
