import AppKit
import OpenPasteCore

/// Presents the complete Type, App, Device, Date, and Pinboard clipboard filter catalog.
@MainActor
final class ClipboardSearchFiltersViewController: NSViewController {
    var onRequestChange: ((ClipboardSearchRequest) -> Void)?

    private(set) var visibleSectionLabels: [String] = []
    var isCustomRangeApplyEnabled: Bool { customRangeApplyButton.isEnabled }
    var keyboardFocusedFilterLabel: String? {
        guard choiceButtons.indices.contains(keyboardFocusedIndex) else { return nil }
        return choiceButtons[keyboardFocusedIndex].title
    }

    private var request: ClipboardSearchRequest
    private var filterOptions: ClipboardSearchFilterOptions
    private var pinboards: [Pinboard]
    private var revealedCategory: ClipboardSearchFilterCategory?
    private let contentStackView = NSStackView()
    private let customRangeContainer = NSStackView()
    private let customStartPicker = NSDatePicker()
    private let customEndPicker = NSDatePicker()
    private let customRangeApplyButton = NSButton()
    private var choiceByButton: [ObjectIdentifier: ClipboardSearchFilterChoice] = [:]
    private var firstControlByCategory: [ClipboardSearchFilterCategory: NSView] = [:]
    private var choiceButtons: [ClipboardSearchFilterPaletteRow] = []
    private var keyboardFocusedIndex = 0

    init(
        request: ClipboardSearchRequest,
        filterOptions: ClipboardSearchFilterOptions,
        pinboards: [Pinboard],
        revealCategory: ClipboardSearchFilterCategory? = nil
    ) {
        self.request = request
        self.filterOptions = filterOptions
        self.pinboards = pinboards
        self.revealedCategory = revealCategory
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 430, height: 520)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let scrollView = ClipboardSearchFilterPaletteScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        let documentView = ClipboardSearchFilterDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        contentStackView.orientation = .vertical
        contentStackView.alignment = .leading
        contentStackView.spacing = 12
        contentStackView.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        contentStackView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(contentStackView)

        NSLayoutConstraint.activate([
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            contentStackView.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            contentStackView.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            contentStackView.topAnchor.constraint(equalTo: documentView.topAnchor),
            contentStackView.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
        ])
        scrollView.onKeyEvent = { [weak self] event in
            self?.handleFilterListKeyEvent(event) ?? false
        }

        view = scrollView
        rebuildSections()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        focusRevealedCategory()
        view.window?.makeFirstResponder(view)
    }

    func update(
        request: ClipboardSearchRequest,
        filterOptions: ClipboardSearchFilterOptions,
        pinboards: [Pinboard],
        revealCategory: ClipboardSearchFilterCategory? = nil
    ) {
        self.request = request
        self.filterOptions = filterOptions
        self.pinboards = pinboards
        self.revealedCategory = revealCategory
        guard isViewLoaded else { return }
        rebuildSections()
        focusRevealedCategory()
    }

    private func rebuildSections() {
        let previouslyFocusedLabel = keyboardFocusedFilterLabel
        for arrangedView in contentStackView.arrangedSubviews {
            contentStackView.removeArrangedSubview(arrangedView)
            arrangedView.removeFromSuperview()
        }
        choiceByButton.removeAll()
        choiceButtons.removeAll()
        firstControlByCategory.removeAll()
        visibleSectionLabels = ClipboardSearchFilterCategory.allCases.map(\.label)

        addTypeSection()
        addAppSection()
        addDeviceSection()
        addDateSection()
        addPinboardSection()

        keyboardFocusedIndex = previouslyFocusedLabel.flatMap { label in
            choiceButtons.firstIndex(where: { $0.title == label })
        } ?? min(keyboardFocusedIndex, max(0, choiceButtons.count - 1))
        refreshKeyboardFocusedFilter()
    }

    private func addTypeSection() {
        let rows = ClipboardSearchContentType.allCases.map { contentType in
            makeCheckbox(
                title: contentType.label,
                image: NSImage(systemSymbolName: contentType.symbolName, accessibilityDescription: nil),
                isOn: request.filters.contentTypes.contains(contentType),
                choice: .contentType(contentType)
            )
        }
        addSection(category: .type, rows: rows)
    }

    private func addAppSection() {
        let rows: [NSView]
        if filterOptions.sourceApps.isEmpty {
            rows = [makeUnavailableLabel("No source apps yet")]
        } else {
            rows = filterOptions.sourceApps.map { app in
                let image: NSImage?
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) {
                    image = NSWorkspace.shared.icon(forFile: url.path)
                } else {
                    image = NSImage(systemSymbolName: "app", accessibilityDescription: nil)
                }
                return makeCheckbox(
                    title: app.name,
                    image: image,
                    isOn: request.filters.sourceAppBundleIDs.contains(app.bundleID),
                    choice: .sourceApp(app.bundleID)
                )
            }
        }
        addSection(category: .app, rows: rows)
    }

    private func addDeviceSection() {
        let rows: [NSView]
        if filterOptions.deviceIDs.isEmpty {
            rows = [makeUnavailableLabel("No devices yet")]
        } else {
            rows = filterOptions.deviceIDs.map { deviceID in
                makeCheckbox(
                    title: deviceID,
                    image: NSImage(systemSymbolName: "desktopcomputer", accessibilityDescription: nil),
                    isOn: request.filters.deviceIDs.contains(deviceID),
                    choice: .device(deviceID)
                )
            }
        }
        addSection(category: .device, rows: rows)
    }

    private func addDateSection() {
        var rows: [NSView] = ClipboardSearchDatePreset.allCases.map { preset in
            makeCheckbox(
                title: preset.label,
                image: NSImage(systemSymbolName: "calendar", accessibilityDescription: nil),
                isOn: isSelected(preset),
                choice: .datePreset(preset)
            )
        }

        let isCustom = request.filters.dateInterval.map { interval in
            !ClipboardSearchDatePreset.allCases.contains(where: { isSelected($0, interval: interval) })
        } ?? false
        let customButton = makeCheckbox(
            title: "Custom Range",
            image: NSImage(systemSymbolName: "calendar.badge.clock", accessibilityDescription: nil),
            isOn: isCustom,
            choice: .customDate
        )
        rows.append(customButton)

        configureCustomRangeControls(interval: isCustom ? request.filters.dateInterval : nil)
        customRangeContainer.isHidden = !isCustom
        rows.append(customRangeContainer)
        addSection(category: .date, rows: rows)
    }

    private func addPinboardSection() {
        let rows: [NSView]
        if pinboards.isEmpty {
            rows = [makeUnavailableLabel("No Pinboards yet")]
        } else {
            rows = pinboards.map { pinboard in
                makeCheckbox(
                    title: pinboard.name,
                    image: PinboardColorPalette.dotImage(colorIndex: pinboard.colorIndex),
                    isOn: request.filters.pinboardIDs.contains(pinboard.id),
                    choice: .pinboard(pinboard.id)
                )
            }
        }
        addSection(category: .pinboard, rows: rows)
    }

    private func addSection(category: ClipboardSearchFilterCategory, rows: [NSView]) {
        let sectionStack = NSStackView()
        sectionStack.orientation = .vertical
        sectionStack.alignment = .leading
        sectionStack.spacing = 3
        sectionStack.translatesAutoresizingMaskIntoConstraints = false
        sectionStack.setAccessibilityElement(true)
        sectionStack.setAccessibilityLabel("\(category.label) filters")

        let heading = NSTextField(labelWithString: category.label)
        heading.font = .systemFont(ofSize: 12, weight: .medium)
        heading.textColor = .secondaryLabelColor
        sectionStack.addArrangedSubview(heading)
        for row in rows {
            sectionStack.addArrangedSubview(row)
            if row is ClipboardSearchFilterPaletteRow {
                row.widthAnchor.constraint(equalTo: sectionStack.widthAnchor).isActive = true
            }
        }
        if let first = rows.first {
            firstControlByCategory[category] = first
        }
        contentStackView.addArrangedSubview(sectionStack)
        sectionStack.widthAnchor.constraint(
            equalTo: contentStackView.widthAnchor,
            constant: -20
        ).isActive = true
    }

    private func makeCheckbox(
        title: String,
        image: NSImage?,
        isOn: Bool,
        choice: ClipboardSearchFilterChoice
    ) -> ClipboardSearchFilterPaletteRow {
        let button = ClipboardSearchFilterPaletteRow(
            title: title,
            image: image,
            target: self,
            action: #selector(toggleChoice(_:))
        )
        button.state = isOn ? .on : .off
        button.setAccessibilityLabel("\(title) filter")
        choiceByButton[ObjectIdentifier(button)] = choice
        choiceButtons.append(button)
        return button
    }

    private func makeUnavailableLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.textColor = .tertiaryLabelColor
        label.font = .systemFont(ofSize: 12)
        return label
    }

    private func configureCustomRangeControls(interval: DateInterval?) {
        for view in customRangeContainer.arrangedSubviews {
            customRangeContainer.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        customRangeContainer.orientation = .horizontal
        customRangeContainer.alignment = .centerY
        customRangeContainer.spacing = 6

        let calendar = Calendar.autoupdatingCurrent
        customStartPicker.datePickerStyle = .textFieldAndStepper
        customStartPicker.datePickerElements = .yearMonthDay
        customStartPicker.target = self
        customStartPicker.action = #selector(customDateChanged)
        customStartPicker.setAccessibilityLabel("Custom range start date")
        customStartPicker.dateValue = interval?.start ?? Date()

        customEndPicker.datePickerStyle = .textFieldAndStepper
        customEndPicker.datePickerElements = .yearMonthDay
        customEndPicker.target = self
        customEndPicker.action = #selector(customDateChanged)
        customEndPicker.setAccessibilityLabel("Custom range end date")
        if let interval {
            customEndPicker.dateValue = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        } else {
            customEndPicker.dateValue = Date()
        }

        customRangeApplyButton.title = "Apply"
        customRangeApplyButton.bezelStyle = .rounded
        customRangeApplyButton.target = self
        customRangeApplyButton.action = #selector(applyCustomRange)
        customRangeApplyButton.setAccessibilityLabel("Apply custom date range")

        customRangeContainer.addArrangedSubview(customStartPicker)
        customRangeContainer.addArrangedSubview(customEndPicker)
        customRangeContainer.addArrangedSubview(customRangeApplyButton)
        updateCustomRangeApplyState()
    }

    @objc private func toggleChoice(_ sender: NSButton) {
        guard let choice = choiceByButton[ObjectIdentifier(sender)] else { return }
        let isOn = sender.state == .on
        switch choice {
        case .contentType(let contentType):
            setMembership(contentType, isOn: isOn, in: &request.filters.contentTypes)
        case .sourceApp(let bundleID):
            setMembership(bundleID, isOn: isOn, in: &request.filters.sourceAppBundleIDs)
        case .device(let deviceID):
            setMembership(deviceID, isOn: isOn, in: &request.filters.deviceIDs)
        case .datePreset(let preset):
            request.filters.dateInterval = isOn ? preset.interval() : nil
        case .customDate:
            customRangeContainer.isHidden = !isOn
            if !isOn {
                request.filters.dateInterval = nil
                onRequestChange?(request)
            }
            return
        case .pinboard(let pinboardID):
            setMembership(pinboardID, isOn: isOn, in: &request.filters.pinboardIDs)
        }
        onRequestChange?(request)
        rebuildSections()
    }

    private func setMembership<Value: Hashable>(
        _ value: Value,
        isOn: Bool,
        in values: inout Set<Value>
    ) {
        if isOn {
            values.insert(value)
        } else {
            values.remove(value)
        }
    }

    @objc private func customDateChanged() {
        updateCustomRangeApplyState()
    }

    private func updateCustomRangeApplyState() {
        let calendar = Calendar.autoupdatingCurrent
        customRangeApplyButton.isEnabled = calendar.startOfDay(for: customStartPicker.dateValue)
            <= calendar.startOfDay(for: customEndPicker.dateValue)
    }

    @objc private func applyCustomRange() {
        guard let interval = ClipboardSearchDateIntervals.custom(
            startDate: customStartPicker.dateValue,
            inclusiveEndDate: customEndPicker.dateValue
        ) else { return }
        request.filters.dateInterval = interval
        onRequestChange?(request)
        rebuildSections()
    }

    private func isSelected(_ preset: ClipboardSearchDatePreset) -> Bool {
        guard let interval = request.filters.dateInterval else { return false }
        return isSelected(preset, interval: interval)
    }

    private func isSelected(
        _ preset: ClipboardSearchDatePreset,
        interval: DateInterval
    ) -> Bool {
        ClipboardSearchDateIntervals.label(for: interval) == preset.label
    }

    private func focusRevealedCategory() {
        if let revealedCategory,
           let control = firstControlByCategory[revealedCategory],
           let row = control as? ClipboardSearchFilterPaletteRow,
           let index = choiceButtons.firstIndex(where: { $0 === row }) {
            keyboardFocusedIndex = index
        }
        refreshKeyboardFocusedFilter()
    }

    private func handleFilterListKeyEvent(_ event: NSEvent) -> Bool {
        if let navigation = VerticalNavigationKeyCommand(keyEvent: event) {
            moveKeyboardFocusedFilter(offset: navigation.offset)
            return true
        }
        switch event.keyCode {
        case 36, 48:
            activateKeyboardFocusedFilter()
            return true
        default:
            return false
        }
    }

    private func moveKeyboardFocusedFilter(offset: Int) {
        guard !choiceButtons.isEmpty else { return }
        keyboardFocusedIndex = (
            keyboardFocusedIndex + offset + choiceButtons.count
        ) % choiceButtons.count
        refreshKeyboardFocusedFilter()
    }

    private func activateKeyboardFocusedFilter() {
        guard choiceButtons.indices.contains(keyboardFocusedIndex) else { return }
        choiceButtons[keyboardFocusedIndex].performClick(nil)
    }

    private func refreshKeyboardFocusedFilter() {
        for (index, button) in choiceButtons.enumerated() {
            button.isKeyboardFocused = index == keyboardFocusedIndex
        }
        if choiceButtons.indices.contains(keyboardFocusedIndex) {
            let button = choiceButtons[keyboardFocusedIndex]
            button.scrollToVisible(button.bounds)
        }
    }
}

private enum ClipboardSearchFilterChoice {
    case contentType(ClipboardSearchContentType)
    case sourceApp(String)
    case device(String)
    case datePreset(ClipboardSearchDatePreset)
    case customDate
    case pinboard(UUID)
}

private final class ClipboardSearchFilterPaletteScrollView: NSScrollView {
    var onKeyEvent: ((NSEvent) -> Bool)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if onKeyEvent?(event) == true { return }
        super.keyDown(with: event)
    }
}
