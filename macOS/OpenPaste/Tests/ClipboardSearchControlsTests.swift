import AppKit
import OpenPasteCore
import Testing

@testable import OpenPaste

@MainActor
struct ClipboardSearchControlsTests {
    @Test func pinboardBarTransformsBetweenNamedAndSearchControls() throws {
        let bar = PinboardBarView(frame: NSRect(x: 0, y: 0, width: 800, height: 44))
        let board = Pinboard(name: "Saved", colorIndex: 4, sortOrder: 0)
        bar.update(pinboards: [board], selection: .history)

        let normalSearchButton = try #require(button(in: bar, accessibilityLabel: "Search Clipboard"))
        #expect(!normalSearchButton.isHidden)
        #expect(!bar.isSearching)
        #expect(normalSearchButton.title.isEmpty)
        #expect(normalSearchButton.imagePosition == .imageOnly)
        #expect(normalSearchButton.bezelStyle == .inline)
        #expect((normalSearchButton.image?.size.height ?? 0) >= 18)
        bar.layoutSubtreeIfNeeded()
        let clipboardButton = try #require(descendants(of: bar).compactMap { $0 as? NSButton }.first {
            $0.title == "Clipboard"
        })
        #expect(
            normalSearchButton.convert(normalSearchButton.bounds, to: bar).maxX
                <= clipboardButton.convert(clipboardButton.bounds, to: bar).minX
        )

        bar.beginSearch(initialText: "alpha")
        #expect(bar.isSearching)
        #expect(normalSearchButton.isHidden)
        #expect(descendants(of: bar).contains(where: { $0 is ClipboardSearchBarView && !$0.isHidden }))
        bar.layoutSubtreeIfNeeded()
        let activeSearchBar = try #require(descendants(of: bar).first {
            $0 is ClipboardSearchBarView && !$0.isHidden
        })
        #expect(activeSearchBar.frame.width < bar.bounds.width * 0.65)
        #expect(button(in: bar, accessibilityLabel: "Show Clipboard") != nil)
        #expect(button(in: bar, accessibilityLabel: "Show Saved Pinboard") != nil)

        bar.endSearch()

        #expect(!bar.isSearching)
        #expect(!normalSearchButton.isHidden)
    }

    @Test func compactCollectionControlsExitSearchToExactDestination() throws {
        let bar = PinboardBarView(frame: NSRect(x: 0, y: 0, width: 800, height: 44))
        let board = Pinboard(name: "Saved", colorIndex: 2, sortOrder: 0)
        var selections: [ClipboardCollectionSelection?] = []
        bar.onEndSearch = { selections.append($0) }
        bar.update(pinboards: [board], selection: .history)
        bar.beginSearch(initialText: nil)

        try #require(button(in: bar, accessibilityLabel: "Show Saved Pinboard")).performClick(nil)
        try #require(button(in: bar, accessibilityLabel: "Show Clipboard")).performClick(nil)

        #expect(selections == [.pinboard(board.id), .history])
    }

    @Test func searchSuggestionsBecomeChipsOnlyAfterExplicitAcceptance() throws {
        let bar = ClipboardSearchBarView(frame: NSRect(x: 0, y: 0, width: 560, height: 34))
        let app = ClipboardSearchSourceAppOption(bundleID: "com.example.image", name: "Imaging App")
        let field = try #require(queryField(in: bar))
        var requests: [ClipboardSearchRequest] = []
        bar.onRequestChange = { requests.append($0) }
        bar.update(
            request: ClipboardSearchRequest(query: "@im"),
            filterOptions: ClipboardSearchFilterOptions(sourceApps: [app], deviceIDs: ["Current Mac"]),
            pinboards: []
        )
        field.stringValue = "@im"
        bar.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))

        #expect(bar.activeChipCount == 0)
        #expect(bar.suggestionLabels.contains("Image"))
        #expect(bar.suggestionLabels.contains("Imaging App"))
        #expect(requests.last?.filters.isEmpty == true)

        let handled = bar.control(
            field,
            textView: NSTextView(),
            doCommandBy: #selector(NSResponder.insertNewline(_:))
        )

        #expect(handled)
        #expect(requests.last?.filters.contentTypes == [.image])
        #expect(requests.last?.query.isEmpty == true)
        #expect(bar.activeChipCount == 1)
    }

    @Test func atSignFilterPaletteSupportsArrowsAndTabAcceptance() throws {
        let bar = ClipboardSearchBarView(frame: NSRect(x: 0, y: 0, width: 560, height: 34))
        let field = try #require(queryField(in: bar))
        var emitted: [ClipboardSearchRequest] = []
        bar.onRequestChange = { emitted.append($0) }
        bar.update(
            request: ClipboardSearchRequest(query: "@"),
            filterOptions: ClipboardSearchFilterOptions(),
            pinboards: []
        )
        field.stringValue = "@"
        bar.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field)
        )

        #expect(bar.suggestionLabels.prefix(3) == ["Text", "Image", "Link"])
        #expect(bar.selectedSuggestionLabel == "Text")
        #expect(bar.control(
            field,
            textView: NSTextView(),
            doCommandBy: #selector(NSResponder.moveDown(_:))
        ))
        #expect(bar.selectedSuggestionLabel == "Image")
        #expect(bar.control(
            field,
            textView: NSTextView(),
            doCommandBy: #selector(NSResponder.moveUp(_:))
        ))
        #expect(bar.selectedSuggestionLabel == "Text")
        #expect(bar.control(
            field,
            textView: NSTextView(),
            doCommandBy: #selector(NSResponder.insertTab(_:))
        ))
        #expect(emitted.last?.filters.contentTypes == [.text])
        #expect(emitted.last?.query.isEmpty == true)
    }

    @Test func atSignFilterPaletteMatchesSearchWidthWithoutPopoverArrow() throws {
        let bar = ClipboardSearchBarView(frame: NSRect(x: 0, y: 0, width: 560, height: 34))
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 560, height: 34),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = bar
        window.orderFront(nil)
        defer {
            _ = bar.closeSuggestions()
            window.orderOut(nil)
        }

        bar.activate(initialText: "@")

        let containerFrame = try #require(bar.suggestionContainerFrame)
        #expect(abs(containerFrame.width - bar.bounds.width) < 0.5)
        #expect(bar.suggestionContainerUsesBorderlessPanel)
    }

    @Test func emptyBackspaceRemovesLastChipAndCloseButtonEndsSearch() throws {
        let bar = ClipboardSearchBarView(frame: NSRect(x: 0, y: 0, width: 560, height: 34))
        let field = try #require(queryField(in: bar))
        var request = ClipboardSearchRequest(
            query: "",
            filters: ClipboardSearchFilters(contentTypes: [.text, .image])
        )
        var emitted: [ClipboardSearchRequest] = []
        var closeCount = 0
        bar.onRequestChange = { emitted.append($0) }
        bar.onCloseSearch = { closeCount += 1 }
        bar.update(request: request, filterOptions: ClipboardSearchFilterOptions(), pinboards: [])

        #expect(bar.activeChipCount == 2)
        #expect(bar.control(
            field,
            textView: NSTextView(),
            doCommandBy: #selector(NSResponder.deleteBackward(_:))
        ))
        #expect(emitted.last?.filters.contentTypes == [.text])
        #expect(bar.activeChipCount == 1)

        request = ClipboardSearchRequest(
            query: "needle",
            filters: ClipboardSearchFilters(contentTypes: [.text])
        )
        bar.update(request: request, filterOptions: ClipboardSearchFilterOptions(), pinboards: [])
        let emittedCountBeforeClose = emitted.count
        bar.layoutSubtreeIfNeeded()
        let closeButton = try #require(button(in: bar, accessibilityLabel: "Close Search"))
        let closePoint = closeButton.convert(
            NSPoint(x: closeButton.bounds.midX, y: closeButton.bounds.midY),
            to: bar
        )
        #expect(bar.hitTest(closePoint) === closeButton)
        closeButton.performClick(nil)

        #expect(closeCount == 1)
        #expect(emitted.count == emittedCountBeforeClose)
    }

    @Test func escapeFromSearchFieldRequestsPanelDismissal() throws {
        let bar = ClipboardSearchBarView(frame: NSRect(x: 0, y: 0, width: 560, height: 34))
        let field = try #require(queryField(in: bar))
        var dismissCount = 0
        var closeCount = 0
        bar.onRequestDismiss = { dismissCount += 1 }
        bar.onCloseSearch = { closeCount += 1 }

        let handled = bar.control(
            field,
            textView: NSTextView(),
            doCommandBy: #selector(NSResponder.cancelOperation(_:))
        )

        #expect(handled)
        #expect(dismissCount == 1)
        #expect(closeCount == 0)
    }

    @Test func filterPopoverKeepsAllSectionsAndSingleDeviceVisible() {
        let controller = ClipboardSearchFiltersViewController(
            request: ClipboardSearchRequest(),
            filterOptions: ClipboardSearchFilterOptions(deviceIDs: ["Current Mac"]),
            pinboards: []
        )
        _ = controller.view

        #expect(controller.visibleSectionLabels == ["Type", "App", "Device", "Date", "Pinboard"])
        #expect(button(in: controller.view, title: "Current Mac") != nil)
        #expect(ClipboardSearchContentType.allCases.allSatisfy { type in
            button(in: controller.view, title: type.label) != nil
        })
        #expect(button(in: controller.view, title: "Rich Text") == nil)
    }

    @Test func completeFilterPaletteSupportsArrowAndControlNPSelection() throws {
        let controller = ClipboardSearchFiltersViewController(
            request: ClipboardSearchRequest(),
            filterOptions: ClipboardSearchFilterOptions(),
            pinboards: []
        )
        var emitted: [ClipboardSearchRequest] = []
        controller.onRequestChange = { emitted.append($0) }
        _ = controller.view

        #expect(controller.keyboardFocusedFilterLabel == "Text")
        controller.view.keyDown(with: try #require(
            keyEvent(keyCode: 125, characters: "", modifiers: [])
        ))
        #expect(controller.keyboardFocusedFilterLabel == "Image")
        controller.view.keyDown(with: try #require(
            keyEvent(keyCode: 45, characters: "n", modifiers: .control)
        ))
        #expect(controller.keyboardFocusedFilterLabel == "Link")
        controller.view.keyDown(with: try #require(
            keyEvent(keyCode: 35, characters: "p", modifiers: .control)
        ))
        #expect(controller.keyboardFocusedFilterLabel == "Image")
        controller.view.keyDown(with: try #require(
            keyEvent(keyCode: 48, characters: "\t", modifiers: [])
        ))
        #expect(emitted.last?.filters.contentTypes == [.image])
    }

    @Test func filterCategoriesAllowMultipleValuesAndDateAllowsOne() throws {
        let controller = ClipboardSearchFiltersViewController(
            request: ClipboardSearchRequest(),
            filterOptions: ClipboardSearchFilterOptions(),
            pinboards: []
        )
        var emitted: [ClipboardSearchRequest] = []
        controller.onRequestChange = { emitted.append($0) }
        _ = controller.view

        try #require(button(in: controller.view, title: "Text")).performClick(nil)
        try #require(button(in: controller.view, title: "Image")).performClick(nil)
        #expect(emitted.last?.filters.contentTypes == [.text, .image])

        try #require(button(in: controller.view, title: "Today")).performClick(nil)
        let todayInterval = emitted.last?.filters.dateInterval
        try #require(button(in: controller.view, title: "Yesterday")).performClick(nil)
        #expect(emitted.last?.filters.dateInterval != todayInterval)
        #expect(emitted.last?.filters.dateInterval != nil)
    }

    @Test func invalidCustomRangeDisablesApplyUntilDatesAreOrdered() throws {
        let controller = ClipboardSearchFiltersViewController(
            request: ClipboardSearchRequest(),
            filterOptions: ClipboardSearchFilterOptions(),
            pinboards: []
        )
        var emitted: [ClipboardSearchRequest] = []
        controller.onRequestChange = { emitted.append($0) }
        _ = controller.view
        try #require(button(in: controller.view, title: "Custom Range")).performClick(nil)
        let pickers = descendants(of: controller.view).compactMap { $0 as? NSDatePicker }
        #expect(pickers.count == 2)
        let startPicker = try #require(pickers.first(where: {
            $0.accessibilityLabel() == "Custom range start date"
        }))
        let endPicker = try #require(pickers.first(where: {
            $0.accessibilityLabel() == "Custom range end date"
        }))
        startPicker.dateValue = Date(timeIntervalSince1970: 200_000)
        endPicker.dateValue = Date(timeIntervalSince1970: 100_000)
        sendAction(for: startPicker)
        #expect(!controller.isCustomRangeApplyEnabled)

        endPicker.dateValue = Date(timeIntervalSince1970: 300_000)
        sendAction(for: endPicker)
        #expect(controller.isCustomRangeApplyEnabled)
        try #require(button(in: controller.view, title: "Apply")).performClick(nil)
        #expect(emitted.last?.filters.dateInterval != nil)
    }

    @Test func datePresetsUseCalendarDayAndRollingBounds() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        let today = ClipboardSearchDatePreset.today.interval(now: now, calendar: calendar)
        let yesterday = ClipboardSearchDatePreset.yesterday.interval(now: now, calendar: calendar)
        let lastWeek = ClipboardSearchDatePreset.lastWeek.interval(now: now, calendar: calendar)
        let lastMonth = ClipboardSearchDatePreset.lastMonth.interval(now: now, calendar: calendar)

        #expect(today.start == calendar.startOfDay(for: now))
        #expect(today.end == calendar.date(byAdding: .day, value: 1, to: today.start))
        #expect(yesterday.end == today.start)
        #expect(yesterday.start == calendar.date(byAdding: .day, value: -1, to: today.start))
        #expect(lastWeek.start == calendar.date(byAdding: .day, value: -7, to: now))
        #expect(lastWeek.end == now)
        #expect(lastMonth.start == calendar.date(byAdding: .day, value: -30, to: now))
        #expect(lastMonth.end == now)
    }

    @Test func secondCommandFShowsCompleteFilters() throws {
        let panel = ClipboardPanelView(frame: NSRect(x: 0, y: 0, width: 800, height: 250))
        let spy = ClipboardPanelDelegateSpy()
        panel.delegate = spy
        let commandF = try #require(keyEvent(keyCode: 3, characters: "f", modifiers: .command))

        panel.keyDown(with: commandF)
        panel.keyDown(with: commandF)

        let pinboardBar = try #require(panel.subviews.compactMap { $0 as? PinboardBarView }.first)
        #expect(spy.beganSearchCount == 1)
        #expect(pinboardBar.filterPresentationCount == 1)
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }

    private func button(in view: NSView, accessibilityLabel: String) -> NSButton? {
        descendants(of: view).compactMap { $0 as? NSButton }.first {
            $0.accessibilityLabel() == accessibilityLabel
        }
    }

    private func button(in view: NSView, title: String) -> NSButton? {
        descendants(of: view).compactMap { $0 as? NSButton }.first { $0.title == title }
    }

    private func queryField(in view: NSView) -> NSTextField? {
        descendants(of: view).compactMap { $0 as? NSTextField }.first {
            $0.accessibilityLabel() == "Search Clipboard"
        }
    }

    private func sendAction(for picker: NSDatePicker) {
        guard let action = picker.action else { return }
        _ = NSApp.sendAction(action, to: picker.target, from: picker)
    }

    private func keyEvent(
        keyCode: UInt16,
        characters: String,
        modifiers: NSEvent.ModifierFlags
    ) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        )
    }
}
