import AppKit
import OpenPasteCore

/// Identifies one section of the complete clipboard search filter catalog.
enum ClipboardSearchFilterCategory: CaseIterable {
    case type
    case app
    case device
    case date
    case pinboard

    var label: String {
        switch self {
        case .type: "Type"
        case .app: "App"
        case .device: "Device"
        case .date: "Date"
        case .pinboard: "Pinboard"
        }
    }
}

enum ClipboardSearchDatePreset: CaseIterable {
    case today
    case yesterday
    case lastWeek
    case lastMonth

    var label: String {
        switch self {
        case .today: String(localized: "Today")
        case .yesterday: String(localized: "Yesterday")
        case .lastWeek: String(localized: "Last Week")
        case .lastMonth: String(localized: "Last Month")
        }
    }

    func interval(
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> DateInterval {
        let startOfToday = calendar.startOfDay(for: now)
        switch self {
        case .today:
            return DateInterval(
                start: startOfToday,
                end: calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now
            )
        case .yesterday:
            return DateInterval(
                start: calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday,
                end: startOfToday
            )
        case .lastWeek:
            return DateInterval(
                start: calendar.date(byAdding: .day, value: -7, to: now) ?? now,
                end: now
            )
        case .lastMonth:
            return DateInterval(
                start: calendar.date(byAdding: .day, value: -30, to: now) ?? now,
                end: now
            )
        }
    }
}

enum ClipboardSearchDateIntervals {
    static func custom(
        startDate: Date,
        inclusiveEndDate: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> DateInterval? {
        let start = calendar.startOfDay(for: startDate)
        let inclusiveEnd = calendar.startOfDay(for: inclusiveEndDate)
        guard start <= inclusiveEnd,
              let end = calendar.date(byAdding: .day, value: 1, to: inclusiveEnd) else {
            return nil
        }
        return DateInterval(start: start, end: end)
    }

    static func label(
        for interval: DateInterval,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        for preset in ClipboardSearchDatePreset.allCases {
            if intervalsMatch(interval, preset.interval(now: now, calendar: calendar), calendar: calendar) {
                return preset.label
            }
        }

        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        let inclusiveEnd = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        return "\(formatter.string(from: interval.start)) – \(formatter.string(from: inclusiveEnd))"
    }

    private static func intervalsMatch(
        _ lhs: DateInterval,
        _ rhs: DateInterval,
        calendar: Calendar
    ) -> Bool {
        if calendar.isDate(lhs.start, inSameDayAs: rhs.start),
           calendar.isDate(lhs.end, inSameDayAs: rhs.end),
           abs(lhs.duration - rhs.duration) < 2 {
            return true
        }
        return abs(lhs.start.timeIntervalSince(rhs.start)) < 2
            && abs(lhs.end.timeIntervalSince(rhs.end)) < 2
    }
}

/// Owns inline filter chips, query editing, contextual suggestions, and search focus behavior.
@MainActor
final class ClipboardSearchBarView: NSView, NSTextFieldDelegate {
    var onRequestChange: ((ClipboardSearchRequest) -> Void)?
    var onShowAllFilters: ((ClipboardSearchFilterCategory?) -> Void)?
    var onFocusResults: (() -> Void)?
    var onCloseSearch: (() -> Void)?
    var onRequestDismiss: (() -> Void)?

    private(set) var request = ClipboardSearchRequest()
    private(set) var suggestionLabels: [String] = []
    private(set) var activeChipCount = 0
    var selectedSuggestionLabel: String? {
        guard suggestions.indices.contains(selectedSuggestionIndex) else { return nil }
        return suggestions[selectedSuggestionIndex].label
    }

    private let fieldBackgroundView = NSView()
    private let contentStackView = NSStackView()
    private let chipStackView = NSStackView()
    private let queryField = NSTextField()
    private let magnifierView = NSImageView()
    private let closeButton = NSButton()
    private let filterButton = NSButton()
    private var filterOptions = ClipboardSearchFilterOptions()
    private var pinboards: [Pinboard] = []
    private var chipByButton: [ObjectIdentifier: ClipboardSearchChip] = [:]
    private var suggestions: [ClipboardSearchSuggestion] = []
    private var selectedSuggestionIndex = 0
    private var suggestionPanel: NSPanel?
    private var suggestionController: ClipboardSearchSuggestionViewController?
    nonisolated(unsafe) private var suggestionEventMonitor: Any?

    var suggestionContainerFrame: NSRect? {
        suggestionPanel?.frame
    }

    var suggestionContainerUsesBorderlessPanel: Bool {
        suggestionPanel?.styleMask.contains(.borderless) == true
    }

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        if let suggestionEventMonitor {
            NSEvent.removeMonitor(suggestionEventMonitor)
        }
    }

    override func layout() {
        super.layout()
        updateSuggestionPanelFrame()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            _ = closeSuggestions()
        }
    }

    func activate(initialText: String?) {
        request = ClipboardSearchRequest(query: initialText ?? "")
        queryField.stringValue = request.query
        rebuildChips()
        focusQuery()
        updateSuggestions()
        onRequestChange?(request)
    }

    func update(
        request: ClipboardSearchRequest,
        filterOptions: ClipboardSearchFilterOptions,
        pinboards: [Pinboard]
    ) {
        self.request = request
        self.filterOptions = filterOptions
        self.pinboards = pinboards
        if queryField.stringValue != request.query {
            let selection = queryField.currentEditor()?.selectedRange
            queryField.stringValue = request.query
            if let selection, NSMaxRange(selection) <= (request.query as NSString).length {
                queryField.currentEditor()?.selectedRange = selection
            }
        }
        rebuildChips()
        updateSuggestions()
    }

    var isQueryFocused: Bool {
        guard let editor = queryField.currentEditor() else { return false }
        return window?.firstResponder === editor
    }

    func focusQuery() {
        window?.makeFirstResponder(queryField)
        queryField.currentEditor()?.selectedRange = NSRange(
            location: (queryField.stringValue as NSString).length,
            length: 0
        )
        updateFocusAppearance(isFocused: true)
    }
    func restoreQueryFocus(selectedRange: NSRange?) {
        focusQuery()
        guard let selectedRange,
              NSMaxRange(selectedRange) <= (queryField.stringValue as NSString).length else { return }
        queryField.currentEditor()?.selectedRange = selectedRange
    }


    func replaceRequest(_ request: ClipboardSearchRequest) {
        update(request: request, filterOptions: filterOptions, pinboards: pinboards)
        onRequestChange?(request)
        focusQuery()
    }

    func closeSuggestions() -> Bool {
        guard !suggestions.isEmpty || suggestionPanel != nil else { return false }
        suggestions = []
        suggestionLabels = []
        if let suggestionEventMonitor {
            NSEvent.removeMonitor(suggestionEventMonitor)
            self.suggestionEventMonitor = nil
        }
        if let suggestionPanel {
            suggestionPanel.parent?.removeChildWindow(suggestionPanel)
            suggestionPanel.orderOut(nil)
            suggestionPanel.contentViewController = nil
            self.suggestionPanel = nil
        }
        suggestionController = nil
        return true
    }

    private func setup() {
        translatesAutoresizingMaskIntoConstraints = false

        magnifierView.image = NSImage(
            systemSymbolName: "magnifyingglass",
            accessibilityDescription: "Search"
        )
        magnifierView.contentTintColor = .secondaryLabelColor
        magnifierView.translatesAutoresizingMaskIntoConstraints = false
        magnifierView.setAccessibilityElement(false)

        chipStackView.orientation = .horizontal
        chipStackView.alignment = .centerY
        chipStackView.spacing = 5
        chipStackView.translatesAutoresizingMaskIntoConstraints = false

        queryField.isBordered = false
        queryField.drawsBackground = false
        queryField.focusRingType = .none
        queryField.placeholderString = "Search Clipboard"
        queryField.font = .systemFont(ofSize: 14)
        queryField.delegate = self
        queryField.translatesAutoresizingMaskIntoConstraints = false
        queryField.setAccessibilityLabel("Search Clipboard")
        queryField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        queryField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        closeButton.bezelStyle = .inline
        closeButton.image = NSImage(
            systemSymbolName: "xmark.circle.fill",
            accessibilityDescription: "Close Search"
        )?.withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
        closeButton.imagePosition = .imageOnly
        closeButton.target = self
        closeButton.action = #selector(closeSearch)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setAccessibilityLabel("Close Search")
        closeButton.toolTip = "Close Search"

        filterButton.bezelStyle = .inline
        filterButton.image = NSImage(systemSymbolName: "line.3.horizontal.decrease", accessibilityDescription: "Search Filters")
        filterButton.imagePosition = .imageOnly
        filterButton.target = self
        filterButton.action = #selector(showFilters)
        filterButton.translatesAutoresizingMaskIntoConstraints = false
        filterButton.setAccessibilityLabel("Search Filters")

        contentStackView.orientation = .horizontal
        contentStackView.alignment = .centerY
        contentStackView.spacing = 7
        contentStackView.translatesAutoresizingMaskIntoConstraints = false
        contentStackView.addArrangedSubview(magnifierView)
        contentStackView.addArrangedSubview(chipStackView)
        contentStackView.addArrangedSubview(queryField)
        contentStackView.addArrangedSubview(closeButton)
        contentStackView.addArrangedSubview(filterButton)

        fieldBackgroundView.wantsLayer = true
        fieldBackgroundView.layer?.cornerRadius = 10
        fieldBackgroundView.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.78).cgColor
        fieldBackgroundView.layer?.borderWidth = 1
        fieldBackgroundView.layer?.borderColor = NSColor.separatorColor.cgColor
        fieldBackgroundView.translatesAutoresizingMaskIntoConstraints = false
        fieldBackgroundView.addSubview(contentStackView)
        addSubview(fieldBackgroundView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 34),
            fieldBackgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
            fieldBackgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
            fieldBackgroundView.topAnchor.constraint(equalTo: topAnchor),
            fieldBackgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),
            contentStackView.leadingAnchor.constraint(equalTo: fieldBackgroundView.leadingAnchor, constant: 9),
            contentStackView.trailingAnchor.constraint(equalTo: fieldBackgroundView.trailingAnchor, constant: -7),
            contentStackView.centerYAnchor.constraint(equalTo: fieldBackgroundView.centerYAnchor),
            magnifierView.widthAnchor.constraint(equalToConstant: 15),
            magnifierView.heightAnchor.constraint(equalToConstant: 15),
            queryField.widthAnchor.constraint(greaterThanOrEqualToConstant: 72),
        ])
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        updateFocusAppearance(isFocused: true)
        updateSuggestions()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        updateFocusAppearance(isFocused: false)
    }

    func controlTextDidChange(_ notification: Notification) {
        request.query = queryField.stringValue
        updateSuggestions()
        onRequestChange?(request)
    }

    func control(
        _ control: NSControl,
        textView: NSTextView,
        doCommandBy commandSelector: Selector
    ) -> Bool {
        if let navigation = VerticalNavigationKeyCommand(textCommand: commandSelector) {
            if moveSuggestion(offset: navigation.offset) { return true }
            if navigation == .next {
                onFocusResults?()
                return true
            }
            return false
        }
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            if acceptSelectedSuggestion() { return true }
            onFocusResults?()
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            onFocusResults?()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            _ = closeSuggestions()
            onRequestDismiss?()
            return true
        case #selector(NSResponder.deleteBackward(_:)):
            guard queryField.stringValue.isEmpty else { return false }
            return removeLastChip()
        default:
            return false
        }
    }

    private func updateFocusAppearance(isFocused: Bool) {
        fieldBackgroundView.layer?.borderWidth = isFocused ? 2 : 1
        fieldBackgroundView.layer?.borderColor = isFocused
            ? NSColor.controlAccentColor.cgColor
            : NSColor.separatorColor.cgColor
    }

    private func rebuildChips() {
        for view in chipStackView.arrangedSubviews {
            chipStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        chipByButton.removeAll()

        let chips = activeChips()
        activeChipCount = chips.count
        for chip in chips {
            let button = NSButton(title: chip.label, target: self, action: #selector(openChip(_:)))
            button.bezelStyle = .roundRect
            button.controlSize = .small
            button.font = .systemFont(ofSize: 11, weight: .medium)
            button.image = chip.image
            button.imagePosition = chip.image == nil ? .noImage : .imageLeading
            button.setAccessibilityLabel("\(chip.category.label) filter: \(chip.label)")
            chipByButton[ObjectIdentifier(button)] = chip
            chipStackView.addArrangedSubview(button)
        }
    }

    private func activeChips() -> [ClipboardSearchChip] {
        var chips: [ClipboardSearchChip] = []
        for contentType in ClipboardSearchContentType.allCases where request.filters.contentTypes.contains(contentType) {
            chips.append(.contentType(contentType))
        }
        for bundleID in request.filters.sourceAppBundleIDs.sorted() {
            let option = filterOptions.sourceApps.first(where: { $0.bundleID == bundleID })
            chips.append(.sourceApp(bundleID: bundleID, name: option?.name ?? bundleID))
        }
        for deviceID in request.filters.deviceIDs.sorted() {
            chips.append(.device(deviceID))
        }
        if let interval = request.filters.dateInterval {
            chips.append(.date(interval, ClipboardSearchDateIntervals.label(for: interval)))
        }
        for pinboardID in request.filters.pinboardIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
            let pinboard = pinboards.first(where: { $0.id == pinboardID })
            chips.append(.pinboard(
                pinboardID,
                pinboard?.name ?? pinboardID.uuidString,
                pinboard?.colorIndex
            ))
        }
        return chips
    }

    private func removeLastChip() -> Bool {
        guard let chip = activeChips().last else { return false }
        remove(chip)
        return true
    }

    private func remove(_ chip: ClipboardSearchChip) {
        switch chip {
        case .contentType(let type):
            request.filters.contentTypes.remove(type)
        case .sourceApp(let bundleID, _):
            request.filters.sourceAppBundleIDs.remove(bundleID)
        case .device(let deviceID):
            request.filters.deviceIDs.remove(deviceID)
        case .date:
            request.filters.dateInterval = nil
        case .pinboard(let pinboardID, _, _):
            request.filters.pinboardIDs.remove(pinboardID)
        }
        rebuildChips()
        updateSuggestions()
        onRequestChange?(request)
        focusQuery()
    }

    @objc private func openChip(_ sender: NSButton) {
        guard let chip = chipByButton[ObjectIdentifier(sender)] else { return }
        onShowAllFilters?(chip.category)
    }

    @objc private func closeSearch() {
        onCloseSearch?()
    }

    @objc private func showFilters() {
        _ = closeSuggestions()
        onShowAllFilters?(nil)
    }


    private func updateSuggestions() {
        guard let token = unfinishedToken(), token.text.hasPrefix("@") else {
            _ = closeSuggestions()
            return
        }
        let filterText = String(token.text.dropFirst())
        let previouslySelectedLabel = selectedSuggestionLabel
        let available = availableSuggestions()
        suggestions = filterText.isEmpty
            ? available
            : available.filter { suggestion in
                matchesWordPrefix(label: suggestion.label, token: filterText)
            }
        suggestionLabels = suggestions.map(\.label)
        selectedSuggestionIndex = previouslySelectedLabel.flatMap { selectedLabel in
            suggestions.firstIndex(where: { $0.label == selectedLabel })
        } ?? 0
        guard !suggestions.isEmpty else {
            _ = closeSuggestions()
            return
        }
        showSuggestionPopover()
    }

    private func availableSuggestions() -> [ClipboardSearchSuggestion] {
        var values: [ClipboardSearchSuggestion] = ClipboardSearchContentType.allCases
            .filter { !request.filters.contentTypes.contains($0) }
            .map { .contentType($0) }
        values.append(contentsOf: filterOptions.sourceApps
            .filter { !request.filters.sourceAppBundleIDs.contains($0.bundleID) }
            .map { .sourceApp($0) })
        values.append(contentsOf: filterOptions.deviceIDs
            .filter { !request.filters.deviceIDs.contains($0) }
            .map { .device($0) })
        values.append(contentsOf: ClipboardSearchDatePreset.allCases.map { .date($0) })
        values.append(contentsOf: pinboards
            .filter { !request.filters.pinboardIDs.contains($0.id) }
            .map { .pinboard($0) })
        return values
    }

    private func unfinishedToken() -> (text: String, range: NSRange)? {
        let query = queryField.stringValue as NSString
        let caret = queryField.currentEditor()?.selectedRange.location ?? query.length
        guard caret <= query.length else { return nil }
        let prefix = query.substring(to: caret) as NSString
        let whitespace = prefix.rangeOfCharacter(
            from: .whitespacesAndNewlines,
            options: .backwards
        )
        let start = whitespace.location == NSNotFound ? 0 : NSMaxRange(whitespace)
        let range = NSRange(location: start, length: caret - start)
        return (query.substring(with: range), range)
    }

    private func matchesWordPrefix(label: String, token: String) -> Bool {
        let normalizedToken = normalize(token)
        return label
            .split { !$0.isLetter && !$0.isNumber }
            .map { normalize(String($0)) }
            .contains { $0.hasPrefix(normalizedToken) }
    }

    private func normalize(_ text: String) -> String {
        text.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: .autoupdatingCurrent
        )
    }

    private func moveSuggestion(offset: Int) -> Bool {
        guard !suggestions.isEmpty else { return false }
        selectedSuggestionIndex = (
            selectedSuggestionIndex + offset + suggestions.count
        ) % suggestions.count
        showSuggestionPopover()
        return true
    }

    private func acceptSelectedSuggestion() -> Bool {
        guard suggestions.indices.contains(selectedSuggestionIndex),
              let token = unfinishedToken() else { return false }
        let suggestion = suggestions[selectedSuggestionIndex]
        apply(suggestion)
        let query = queryField.stringValue as NSString
        request.query = query.replacingCharacters(in: token.range, with: "")
        queryField.stringValue = request.query
        _ = closeSuggestions()
        rebuildChips()
        onRequestChange?(request)
        focusQuery()
        return true
    }

    private func apply(_ suggestion: ClipboardSearchSuggestion) {
        switch suggestion {
        case .contentType(let contentType):
            request.filters.contentTypes.insert(contentType)
        case .sourceApp(let app):
            request.filters.sourceAppBundleIDs.insert(app.bundleID)
        case .device(let deviceID):
            request.filters.deviceIDs.insert(deviceID)
        case .date(let preset):
            request.filters.dateInterval = preset.interval()
        case .pinboard(let pinboard):
            request.filters.pinboardIDs.insert(pinboard.id)
        }
    }

    private func showSuggestionPopover() {
        guard !suggestions.isEmpty, let hostWindow = window else { return }
        let preferredWidth = bounds.width
        if let suggestionController, suggestionPanel != nil {
            suggestionController.update(
                suggestions: suggestions,
                selectedIndex: selectedSuggestionIndex,
                preferredWidth: preferredWidth
            )
            updateSuggestionPanelFrame()
            return
        }
        let controller = ClipboardSearchSuggestionViewController(
            suggestions: suggestions,
            selectedIndex: selectedSuggestionIndex,
            preferredWidth: preferredWidth
        )
        controller.onSelect = { [weak self] index in
            guard let self else { return }
            selectedSuggestionIndex = index
            _ = acceptSelectedSuggestion()
        }

        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = true
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentViewController = controller

        suggestionController = controller
        suggestionPanel = panel
        updateSuggestionPanelFrame()
        hostWindow.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        installSuggestionDismissalMonitor(for: panel)
    }

    private func updateSuggestionPanelFrame() {
        guard let hostWindow = window,
              let suggestionPanel,
              let suggestionController else { return }
        let searchFrame = hostWindow.convertToScreen(convert(bounds, to: nil))
        let panelSize = suggestionController.preferredContentSize
        let visibleFrame = hostWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        let preferredY = searchFrame.maxY + 8
        let panelY: CGFloat
        if let visibleFrame, preferredY + panelSize.height > visibleFrame.maxY - 8 {
            panelY = max(visibleFrame.minY + 8, searchFrame.minY - panelSize.height - 8)
        } else {
            panelY = preferredY
        }
        suggestionPanel.setFrame(
            NSRect(
                x: searchFrame.minX,
                y: panelY,
                width: searchFrame.width,
                height: panelSize.height
            ),
            display: true
        )
    }

    private func installSuggestionDismissalMonitor(for panel: NSPanel) {
        guard suggestionEventMonitor == nil else { return }
        suggestionEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self, weak panel] event in
            guard let self else { return event }
            if event.window === panel {
                return event
            }
            if event.window === self.window {
                let point = self.convert(event.locationInWindow, from: nil)
                if self.bounds.contains(point) {
                    return event
                }
            }
            _ = self.closeSuggestions()
            return event
        }
    }
}

private enum ClipboardSearchChip {
    case contentType(ClipboardSearchContentType)
    case sourceApp(bundleID: String, name: String)
    case device(String)
    case date(DateInterval, String)
    case pinboard(UUID, String, Int?)

    var category: ClipboardSearchFilterCategory {
        switch self {
        case .contentType: .type
        case .sourceApp: .app
        case .device: .device
        case .date: .date
        case .pinboard: .pinboard
        }
    }

    var label: String {
        switch self {
        case .contentType(let type): type.label
        case .sourceApp(_, let name): name
        case .device(let deviceID): deviceID
        case .date(_, let label): label
        case .pinboard(_, let name, _): name
        }
    }

    var image: NSImage? {
        switch self {
        case .contentType(let type):
            return NSImage(systemSymbolName: type.symbolName, accessibilityDescription: nil)
        case .sourceApp(let bundleID, _):
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                return NSImage(systemSymbolName: "app", accessibilityDescription: nil)
            }
            return NSWorkspace.shared.icon(forFile: url.path)
        case .device:
            return NSImage(systemSymbolName: "desktopcomputer", accessibilityDescription: nil)
        case .date:
            return NSImage(systemSymbolName: "calendar", accessibilityDescription: nil)
        case .pinboard(_, _, let colorIndex):
            return colorIndex.map { PinboardColorPalette.dotImage(colorIndex: $0) }
        }
    }
}

private enum ClipboardSearchSuggestion {
    case contentType(ClipboardSearchContentType)
    case sourceApp(ClipboardSearchSourceAppOption)
    case device(String)
    case date(ClipboardSearchDatePreset)
    case pinboard(Pinboard)

    var label: String {
        switch self {
        case .contentType(let type): type.label
        case .sourceApp(let app): app.name
        case .device(let deviceID): deviceID
        case .date(let preset): preset.label
        case .pinboard(let pinboard): pinboard.name
        }
    }

    var category: ClipboardSearchFilterCategory {
        switch self {
        case .contentType: .type
        case .sourceApp: .app
        case .device: .device
        case .date: .date
        case .pinboard: .pinboard
        }
    }

    var image: NSImage? {
        switch self {
        case .contentType(let type):
            return NSImage(systemSymbolName: type.symbolName, accessibilityDescription: nil)
        case .sourceApp(let app):
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else {
                return NSImage(systemSymbolName: "app", accessibilityDescription: nil)
            }
            return NSWorkspace.shared.icon(forFile: url.path)
        case .device:
            return NSImage(systemSymbolName: "desktopcomputer", accessibilityDescription: nil)
        case .date:
            return NSImage(systemSymbolName: "calendar", accessibilityDescription: nil)
        case .pinboard(let pinboard):
            return PinboardColorPalette.dotImage(colorIndex: pinboard.colorIndex)
        }
    }
}

private final class ClipboardSearchSuggestionViewController: NSViewController {
    var onSelect: ((Int) -> Void)?

    private var suggestions: [ClipboardSearchSuggestion]
    private var selectedIndex: Int
    private var preferredWidth: CGFloat
    private let contentStackView = NSStackView()
    private var rowByIndex: [Int: ClipboardSearchFilterPaletteRow] = [:]

    init(
        suggestions: [ClipboardSearchSuggestion],
        selectedIndex: Int,
        preferredWidth: CGFloat
    ) {
        self.suggestions = suggestions
        self.selectedIndex = selectedIndex
        self.preferredWidth = preferredWidth
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: preferredWidth, height: 420)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let containerView = NSVisualEffectView()
        containerView.material = .popover
        containerView.blendingMode = .behindWindow
        containerView.state = .active
        containerView.wantsLayer = true
        containerView.layer?.cornerRadius = 16
        containerView.layer?.cornerCurve = .continuous
        containerView.layer?.masksToBounds = true
        containerView.layer?.borderWidth = 0.5
        containerView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.7).cgColor

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        let documentView = ClipboardSearchFilterDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        contentStackView.orientation = .vertical
        contentStackView.alignment = .leading
        contentStackView.spacing = 12
        contentStackView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(contentStackView)
        containerView.addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: containerView.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            contentStackView.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 8),
            contentStackView.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -8),
            contentStackView.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 12),
            contentStackView.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -12),
        ])

        view = containerView
        rebuildRows()
    }

    func update(
        suggestions: [ClipboardSearchSuggestion],
        selectedIndex: Int,
        preferredWidth: CGFloat
    ) {
        let previousSignature = self.suggestions.map {
            "\($0.category.label)\u{0}\($0.label)"
        }
        let nextSignature = suggestions.map {
            "\($0.category.label)\u{0}\($0.label)"
        }
        self.suggestions = suggestions
        self.selectedIndex = selectedIndex
        self.preferredWidth = preferredWidth
        guard isViewLoaded else { return }
        if previousSignature == nextSignature {
            updatePreferredContentSize()
            refreshKeyboardFocus()
        } else {
            rebuildRows()
        }
    }

    private func rebuildRows() {
        for arrangedView in contentStackView.arrangedSubviews {
            contentStackView.removeArrangedSubview(arrangedView)
            arrangedView.removeFromSuperview()
        }
        rowByIndex.removeAll()

        for category in ClipboardSearchFilterCategory.allCases {
            let indexedSuggestions = suggestions.enumerated().filter {
                $0.element.category == category
            }
            guard !indexedSuggestions.isEmpty else { continue }

            let sectionStackView = NSStackView()
            sectionStackView.orientation = .vertical
            sectionStackView.alignment = .leading
            sectionStackView.spacing = 3
            sectionStackView.translatesAutoresizingMaskIntoConstraints = false

            let headingContainer = NSView()
            headingContainer.translatesAutoresizingMaskIntoConstraints = false
            let heading = NSTextField(labelWithString: category.label)
            heading.font = .systemFont(ofSize: 13, weight: .regular)
            heading.textColor = .secondaryLabelColor
            heading.translatesAutoresizingMaskIntoConstraints = false
            headingContainer.addSubview(heading)
            NSLayoutConstraint.activate([
                headingContainer.heightAnchor.constraint(equalToConstant: 20),
                heading.leadingAnchor.constraint(equalTo: headingContainer.leadingAnchor, constant: 8),
                heading.trailingAnchor.constraint(lessThanOrEqualTo: headingContainer.trailingAnchor, constant: -8),
                heading.centerYAnchor.constraint(equalTo: headingContainer.centerYAnchor),
            ])
            sectionStackView.addArrangedSubview(headingContainer)
            headingContainer.widthAnchor.constraint(equalTo: sectionStackView.widthAnchor).isActive = true

            for (index, suggestion) in indexedSuggestions {
                let row = ClipboardSearchFilterPaletteRow(
                    title: suggestion.label,
                    image: suggestion.image,
                    target: self,
                    action: #selector(selectSuggestion(_:))
                )
                row.tag = index
                row.setAccessibilityLabel("Search filter: \(suggestion.label)")
                rowByIndex[index] = row
                sectionStackView.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: sectionStackView.widthAnchor).isActive = true
            }
            contentStackView.addArrangedSubview(sectionStackView)
            sectionStackView.widthAnchor.constraint(equalTo: contentStackView.widthAnchor).isActive = true
        }

        updatePreferredContentSize()
        refreshKeyboardFocus()
    }

    private func updatePreferredContentSize() {
        let sectionCount = Set(suggestions.map(\.category.label)).count
        let sectionSpacing = max(0, sectionCount - 1) * 12
        let contentHeight = CGFloat(
            suggestions.count * 39 + sectionCount * 20 + sectionSpacing + 24
        )
        preferredContentSize = NSSize(
            width: preferredWidth,
            height: min(420, max(96, contentHeight))
        )
    }

    private func refreshKeyboardFocus() {
        for (index, row) in rowByIndex {
            row.isKeyboardFocused = index == selectedIndex
        }
        guard view.window != nil, let selectedRow = rowByIndex[selectedIndex] else { return }
        selectedRow.scrollToVisible(selectedRow.bounds)
    }

    @objc private func selectSuggestion(_ sender: NSButton) {
        onSelect?(sender.tag)
    }
}

extension ClipboardSearchContentType {
    var label: String {
        switch self {
        case .text: String(localized: "Text")
        case .image: String(localized: "Image")
        case .link: String(localized: "Link")
        case .file: String(localized: "File")
        case .color: String(localized: "Color")
        }
    }

    var symbolName: String {
        switch self {
        case .text: "text.alignleft"
        case .image: "photo"
        case .link: "link"
        case .file: "doc"
        case .color: "paintpalette"
        }
    }
}
