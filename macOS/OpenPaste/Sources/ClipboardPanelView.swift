import AppKit
import OpenPasteCore
import Quartz

enum ClipboardPanelPinboardAction {
    case create(name: String, colorIndex: Int, itemIDs: [UUID])
    case update(id: UUID, name: String, colorIndex: Int)
    case deletePinboard(id: UUID)
    case movePinboard(id: UUID, to: Int)
    case moveItems(itemIDs: [UUID], pinboardID: UUID, index: Int?)
    case unpinItems(itemIDs: [UUID])
}
enum ClipboardPanelContentState: Equatable {
    case loading
    case content
    case unavailable
}


@MainActor
protocol ClipboardPanelViewDelegate: AnyObject {
    func clipboardPanelView(_ view: ClipboardPanelView, didFocus item: ClipboardItem)
    func clipboardPanelView(_ view: ClipboardPanelView, didActivate item: ClipboardItem)
    func clipboardPanelView(_ view: ClipboardPanelView, didRequestPlainTextFor item: ClipboardItem)
    func clipboardPanelView(_ view: ClipboardPanelView, didDeleteItems itemIDs: [UUID]) throws
    func clipboardPanelView(_ view: ClipboardPanelView, didQuickSelect item: ClipboardItem)
    func clipboardPanelView(_ view: ClipboardPanelView, didCommitEdited item: ClipboardItem) throws
    func clipboardPanelView(_ view: ClipboardPanelView, didSelect collection: ClipboardCollectionSelection)
    func clipboardPanelView(_ view: ClipboardPanelView, didRequestCollectionCycle offset: Int)
    func clipboardPanelViewDidBeginSearch(_ view: ClipboardPanelView)
    func clipboardPanelView(
        _ view: ClipboardPanelView,
        didChangeSearch request: ClipboardSearchRequest
    )
    func clipboardPanelView(
        _ view: ClipboardPanelView,
        didEndSearchSelecting collection: ClipboardCollectionSelection?
    )
    func clipboardPanelView(
        _ view: ClipboardPanelView,
        didRequestShow itemID: UUID,
        in location: ClipboardSearchLocation
    )
    func clipboardPanelView(
        _ view: ClipboardPanelView,
        perform action: ClipboardPanelPinboardAction
    ) throws -> Pinboard?
    func clipboardPanelViewDidRequestDismiss(_ view: ClipboardPanelView)
}

@MainActor
final class ClipboardPanelView: NSView {
    weak var delegate: (any ClipboardPanelViewDelegate)?
    private(set) var items: [ClipboardItem] = []
    private(set) var pinboards: [Pinboard] = []
    private(set) var collectionSelection = ClipboardCollectionSelection.history
    private(set) var focusedItemID: UUID?
    private(set) var selectedItemIDs: [UUID] = []
    private(set) var isSearching = false
    private(set) var searchResultsByItemID: [UUID: ClipboardSearchResult] = [:]
    private(set) var contentState = ClipboardPanelContentState.loading
    private var searchLocationByMenuItem: [ObjectIdentifier: ClipboardSearchLocation] = [:]
    private let imageSearchHighlightCache = ImageSearchHighlightCache()
    private var searchDisplayGeneration = 0
    private var searchQuery = ""
    private var imageHighlightQuery = ImageSearchHighlightRanges.parseQuery("")
    private var displayGeneration: UInt64 = 0
    private var presentationsByItemID: [UUID: ClipboardCardPresentation] = [:]
    private var configurationGenerationByItemID: [UUID: UInt64] = [:]

    private let pinboardBar = PinboardBarView()
    private let collectionView = NSCollectionView()
    private let collectionViewLayout = NSCollectionViewFlowLayout()
    private let scrollView = NSScrollView()
    private let emptyLabel = NSTextField(labelWithString: "History is empty")
    private var dataSource: NSCollectionViewDiffableDataSource<Int, UUID>?
    private var allowsCollectionReordering = false
    private var selectionAnchorID: UUID?
    private var editor: TextCardEditor?
    private var pinboardPopover: NSPopover?
    private let cardWidth: CGFloat = 240
    private let cardHeight: CGFloat = 180
    private let horizontalPadding: CGFloat = 16
    private let verticalPadding: CGFloat = 10

    var focusedItem: ClipboardItem? {
        focusedItemID.flatMap { focusedID in items.first(where: { $0.id == focusedID }) }
    }

    var selectedItemsInVisibleOrder: [ClipboardItem] {
        let selectedIDs = Set(selectedItemIDs)
        return items.filter { selectedIDs.contains($0.id) }
    }
    var representedCardCount: Int {
        collectionView.visibleItems().count
    }
    var representedCardObjectIDs: [ObjectIdentifier] {
        collectionView.visibleItems().map { ObjectIdentifier($0) }
    }
    var emptyMessage: String {
        emptyLabel.stringValue
    }
    private(set) var snapshotApplicationCount = 0
    private(set) var explicitLayoutFlushCount = 0
    var representedCardViewsForTesting: [ClipboardCardView] {
        visibleCardViews().sorted { lhs, rhs in
            let leftIndex = lhs.item.flatMap { item in items.firstIndex(where: { $0.id == item.id }) }
                ?? .max
            let rightIndex = rhs.item.flatMap { item in items.firstIndex(where: { $0.id == item.id }) }
                ?? .max
            return leftIndex < rightIndex
        }
    }
    var representedCardObjectIDsByItemIDForTesting: [UUID: ObjectIdentifier] {
        Dictionary(uniqueKeysWithValues: visibleCardViews().compactMap { card in
            card.item.map { ($0.id, ObjectIdentifier(card)) }
        })
    }
    var representedCardGenerationsByItemIDForTesting: [UUID: UInt64] {
        Dictionary(uniqueKeysWithValues: visibleCardViews().compactMap { card in
            card.item.map { ($0.id, card.configurationGeneration) }
        })
    }

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) { nil }

    func update(
        pinboards: [Pinboard],
        selection: ClipboardCollectionSelection,
        displayedItems: [ClipboardItem],
        changedItemIDs: Set<UUID> = []
    ) {
        contentState = .content
        let selectionChanged = collectionSelection != selection
        collectionSelection = selection
        self.pinboards = pinboards
        pinboardBar.update(pinboards: pinboards, selection: selection)
        searchResultsByItemID.removeAll()
        applyDisplayedItems(
            displayedItems,
            changedItemIDs: changedItemIDs,
            emptyMessage: selection == .history ? "History is empty" : "Pinboard is empty",
            allowsReordering: {
                if case .pinboard = selection { return true }
                return false
            }(),
            scrollToLeading: selectionChanged
        )
    }

    func showLoading(
        pinboards: [Pinboard],
        selection: ClipboardCollectionSelection
    ) {
        contentState = .loading
        collectionSelection = selection
        self.pinboards = pinboards
        pinboardBar.update(pinboards: pinboards, selection: selection)
        searchResultsByItemID.removeAll()
        applyDisplayedItems(
            [],
            changedItemIDs: [],
            emptyMessage: "Loading…",
            allowsReordering: false,
            scrollToLeading: false
        )
    }

    func showUnavailable(
        pinboards: [Pinboard],
        selection: ClipboardCollectionSelection
    ) {
        contentState = .unavailable
        collectionSelection = selection
        self.pinboards = pinboards
        pinboardBar.update(pinboards: pinboards, selection: selection)
        searchResultsByItemID.removeAll()
        applyDisplayedItems(
            [],
            changedItemIDs: [],
            emptyMessage: selection == .history ? "Clipboard unavailable" : "Pinboard unavailable",
            allowsReordering: false,
            scrollToLeading: false
        )
    }


    func beginSearch(initialText: String?) {
        if isSearching {
            pinboardBar.showAllFilters()
            return
        }
        isSearching = true
        searchResultsByItemID.removeAll()
        delegate?.clipboardPanelViewDidBeginSearch(self)
        pinboardBar.beginSearch(initialText: initialText)
    }

    func updateSearch(
        results: [ClipboardSearchResult],
        filterOptions: ClipboardSearchFilterOptions,
        pinboards: [Pinboard],
        request: ClipboardSearchRequest
    ) {
        updateSearchControls(
            filterOptions: filterOptions,
            pinboards: pinboards,
            request: request
        )
        updateSearchResults(results, request: request)
    }

    func updateSearchControls(
        filterOptions: ClipboardSearchFilterOptions,
        pinboards: [Pinboard],
        request: ClipboardSearchRequest
    ) {
        isSearching = true
        self.pinboards = pinboards
        let firstResponder = window?.firstResponder
        let selectedRange = (firstResponder as? NSTextView)?.selectedRange()
        let queryWasFocused = pinboardBar.isSearchQueryFocused
        pinboardBar.updateSearch(
            request: request,
            filterOptions: filterOptions,
            pinboards: pinboards
        )
        if queryWasFocused {
            pinboardBar.restoreSearchQueryFocus(selectedRange: selectedRange)
        } else if let firstResponder {
            window?.makeFirstResponder(firstResponder)
            if let selectedRange, let textView = firstResponder as? NSTextView {
                textView.setSelectedRange(selectedRange)
            }
        }
    }

    func updateSearchResults(
        _ results: [ClipboardSearchResult],
        request: ClipboardSearchRequest
    ) {
        contentState = .content
        isSearching = true
        searchQuery = request.query
        imageHighlightQuery = ImageSearchHighlightRanges.parseQuery(request.query)
        searchDisplayGeneration += 1
        searchResultsByItemID = Dictionary(
            uniqueKeysWithValues: results.map { ($0.item.id, $0) }
        )
        let resultItems = results.map(\.item)
        applyDisplayedItems(
            resultItems,
            changedItemIDs: changedClipboardItemIDs(from: items, to: resultItems),
            emptyMessage: "Nothing found",
            allowsReordering: false,
            scrollToLeading: false
        )
        configureVisibleImageHighlights()
    }

    func showSearchUnavailable(
        request: ClipboardSearchRequest,
        filterOptions: ClipboardSearchFilterOptions,
        pinboards: [Pinboard]
    ) {
        contentState = .unavailable
        isSearching = true
        searchDisplayGeneration += 1
        searchQuery = request.query
        imageHighlightQuery = ImageSearchHighlightRanges.parseQuery(request.query)
        self.pinboards = pinboards
        searchResultsByItemID.removeAll()
        pinboardBar.updateSearch(
            request: request,
            filterOptions: filterOptions,
            pinboards: pinboards
        )
        applyDisplayedItems(
            [],
            changedItemIDs: [],
            emptyMessage: "Search unavailable",
            allowsReordering: false,
            scrollToLeading: false
        )
    }

    func endSearch() {
        searchDisplayGeneration += 1
        imageSearchHighlightCache.cancel()
        for card in visibleCardViews() {
            card.clearImageSearchHighlight()
        }
        searchQuery = ""
        imageHighlightQuery = ImageSearchHighlightRanges.parseQuery("")
        isSearching = false
        searchResultsByItemID.removeAll()
        pinboardBar.endSearch()
        // Hiding the query field leaves NSPanel as first responder, bypassing
        // this view's Escape handling.
        window?.makeFirstResponder(self)
    }

    func focusSearchQuery() {
        pinboardBar.focusQuery()
    }

    private func focusSearchResults() {
        guard !items.isEmpty else { return }
        if focusedItemID == nil {
            focusedItemID = items[0].id
            selectedItemIDs = [items[0].id]
            selectionAnchorID = items[0].id
        }
        window?.makeFirstResponder(self)
        refreshSelection(scrollToLeading: false)
    }

    private func applyDisplayedItems(
        _ displayedItems: [ClipboardItem],
        changedItemIDs: Set<UUID>,
        emptyMessage: String,
        allowsReordering: Bool,
        scrollToLeading: Bool
    ) {
        let currentIdentifiers = dataSource?.snapshot().itemIdentifiers ?? []
        let newIdentifiers = displayedItems.map(\.id)
        let noOp = currentIdentifiers == newIdentifiers && changedItemIDs.isEmpty
        if noOp {
            items = displayedItems
            allowsCollectionReordering = allowsReordering
            emptyLabel.stringValue = emptyMessage
            emptyLabel.isHidden = !displayedItems.isEmpty
            scrollView.isHidden = displayedItems.isEmpty
            refreshSelection(scrollToLeading: scrollToLeading)
            return
        }
        let snapshotApplyInterval = PanelPerformance.begin(
            .snapshotApply,
            cold: currentIdentifiers.isEmpty,
            itemCount: displayedItems.count,
            cacheHit: currentIdentifiers == newIdentifiers,
            representedCardCount: representedCardCount
        )
        snapshotApplicationCount += 1
        let previousFocusedID = focusedItemID
        let previousSelectedIDs = Set(selectedItemIDs)
        let previousItemsByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let newItemsByID = Dictionary(uniqueKeysWithValues: displayedItems.map { ($0.id, $0) })
        let presentationChangedItemIDs = Set(changedItemIDs.filter { itemID in
            guard let previousItem = previousItemsByID[itemID],
                  let newItem = newItemsByID[itemID] else {
                return true
            }
            return cardPresentationChanged(from: previousItem, to: newItem)
        })
        items = displayedItems
        allowsCollectionReordering = allowsReordering
        displayGeneration += 1
        let retainedIDs = Set(newIdentifiers)
        presentationsByItemID = presentationsByItemID.filter {
            retainedIDs.contains($0.key) && !presentationChangedItemIDs.contains($0.key)
        }
        configurationGenerationByItemID = configurationGenerationByItemID.filter {
            retainedIDs.contains($0.key) && !presentationChangedItemIDs.contains($0.key)
        }
        ClipboardImageThumbnailCache.shared.invalidate(itemIDs: presentationChangedItemIDs)
        for itemID in presentationChangedItemIDs {
            imageSearchHighlightCache.invalidate(itemID: itemID)
        }
        updateVisibleCards(
            changedItemIDs: changedItemIDs,
            presentationChangedItemIDs: presentationChangedItemIDs,
            itemsByID: newItemsByID
        )

        let visibleIDs = Set(newIdentifiers)
        selectedItemIDs = newIdentifiers.filter { previousSelectedIDs.contains($0) }
        focusedItemID = previousFocusedID.flatMap { visibleIDs.contains($0) ? $0 : nil }
        if focusedItemID == nil, let firstID = newIdentifiers.first {
            focusedItemID = firstID
            selectedItemIDs = [firstID]
            selectionAnchorID = firstID
        } else if selectedItemIDs.isEmpty, let focusedItemID {
            selectedItemIDs = [focusedItemID]
        }

        emptyLabel.stringValue = emptyMessage
        emptyLabel.isHidden = !displayedItems.isEmpty
        scrollView.isHidden = displayedItems.isEmpty
        if currentIdentifiers == newIdentifiers {
            refreshSelection(scrollToLeading: scrollToLeading)
            configureVisibleImageHighlights()
            PanelPerformance.end(
                snapshotApplyInterval,
                itemCount: displayedItems.count,
                cacheHit: true,
                representedCardCount: representedCardCount
            )
            return
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, UUID>()
        snapshot.appendSections([0])
        snapshot.appendItems(newIdentifiers)
        dataSource?.apply(snapshot, animatingDifferences: false) { [weak self] in
            guard let self else { return }
            refreshSelection(scrollToLeading: scrollToLeading)
            configureVisibleImageHighlights()
            PanelPerformance.end(
                snapshotApplyInterval,
                itemCount: displayedItems.count,
                cacheHit: currentIdentifiers == newIdentifiers,
                representedCardCount: representedCardCount
            )
        }
    }

    private func cardPresentationChanged(
        from previousItem: ClipboardItem,
        to newItem: ClipboardItem
    ) -> Bool {
        previousItem.contentType != newItem.contentType
            || previousItem.contentData != newItem.contentData
            || previousItem.sourceAppBundleID != newItem.sourceAppBundleID
            || previousItem.sourceAppName != newItem.sourceAppName
            || previousItem.createdAt != newItem.createdAt
    }

    private func updateVisibleCards(
        changedItemIDs: Set<UUID>,
        presentationChangedItemIDs: Set<UUID>,
        itemsByID: [UUID: ClipboardItem]
    ) {
        for case let collectionItem as ClipboardCardCollectionViewItem
            in collectionView.visibleItems() {
            guard let representedItemID = collectionItem.cardView.item?.id,
                  changedItemIDs.contains(representedItemID),
                  let item = itemsByID[representedItemID] else {
                continue
            }
            if presentationChangedItemIDs.contains(representedItemID) {
                configure(collectionItem, with: item)
            } else {
                collectionItem.cardView.updateRepresentedItem(item)
            }
        }
    }

    private func configure(
        _ collectionItem: ClipboardCardCollectionViewItem,
        with item: ClipboardItem
    ) {
        let itemID = item.id
        let presentation = presentationsByItemID[itemID]
            ?? CardContentPresenter().presentation(for: item)
        presentationsByItemID[itemID] = presentation
        let generation = configurationGenerationByItemID[itemID] ?? displayGeneration
        configurationGenerationByItemID[itemID] = generation
        collectionItem.configure(
            item: item,
            presentation: presentation,
            generation: generation,
            delegate: self
        )
        collectionItem.cardView.isSelected = selectedItemIDs.contains(itemID)
        if let itemIndex = items.firstIndex(where: { $0.id == itemID }),
           let focusedIndex = focusedItemID.flatMap({ focusedID in
               items.firstIndex(where: { $0.id == focusedID })
           }) {
            collectionItem.cardView.isNeighbor = abs(itemIndex - focusedIndex) == 1
        } else {
            collectionItem.cardView.isNeighbor = false
        }
        configureAccessibilityActions(for: collectionItem.cardView, item: item)
        configureImageHighlightIfNeeded(for: collectionItem.cardView)
    }

    func layoutCollectionViewForTesting() {
        layoutSubtreeIfNeeded()
        collectionView.layoutSubtreeIfNeeded()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let barPoint = pinboardBar.convert(point, from: self)
        if pinboardBar.bounds.contains(barPoint) {
            return pinboardBar.hitTest(barPoint)
        }
        return super.hitTest(point)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard modifiers.contains(.command),
              let character = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }
        switch character {
        case "f":
            handleCommandF()
            return true
        case "g" where isSearching:
            showFocusedSearchResult()
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "f" {
            handleCommandF()
            return
        }
        if isSearching,
           modifiers.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "g" {
            showFocusedSearchResult()
            return
        }
        if !isSearching,
           modifiers.contains(.command),
           event.keyCode == 123 || event.keyCode == 124 {
            delegate?.clipboardPanelView(
                self,
                didRequestCollectionCycle: event.keyCode == 123 ? -1 : 1
            )
            return
        }
        if !isSearching, modifiers.contains([.command, .shift]), event.keyCode == 45 {
            presentCreatePinboard(containing: [], relativeTo: pinboardBar.creationAnchorView)
            return
        }
        if modifiers.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "a" {
            selectAllDisplayedItems()
            return
        }

        if isSearching,
           VerticalNavigationKeyCommand(keyEvent: event) == .previous,
           focusedItemID == items.first?.id {
            focusSearchQuery()
            return
        }
        switch event.keyCode {
        case 53:
            delegate?.clipboardPanelViewDidRequestDismiss(self)
        case 123:
            moveFocus(-1, extendingSelection: modifiers.contains(.shift))
        case 124:
            moveFocus(1, extendingSelection: modifiers.contains(.shift))
        case 126 where isSearching && focusedItemID == items.first?.id:
            focusSearchQuery()
        case 48 where isSearching:
            focusSearchQuery()
        case 49:
            let ignoredModifiers: NSEvent.ModifierFlags = [.numericPad, .function]
            if modifiers.subtracting(ignoredModifiers).isEmpty {
                requestQuickLook()
            } else {
                super.keyDown(with: event)
            }
        case 51:
            requestDeletion()
        case 36:
            if modifiers.contains(.shift) {
                requestPlainText()
            } else {
                activateFocusedItem()
            }
        case 14 where modifiers.contains(.command):
            beginEditing()
        default:
            if modifiers.contains(.command),
               let character = event.charactersIgnoringModifiers,
               let number = Int(character),
               items.indices.contains(number - 1) {
                delegate?.clipboardPanelView(self, didQuickSelect: items[number - 1])
                return
            }
            if !isSearching, let initialText = printableSearchText(from: event, modifiers: modifiers) {
                beginSearch(initialText: initialText)
                return
            }
            super.keyDown(with: event)
        }
    }

    private func handleCommandF() {
        if isSearching {
            pinboardBar.showAllFilters()
        } else {
            beginSearch(initialText: nil)
        }
    }

    private func printableSearchText(
        from event: NSEvent,
        modifiers: NSEvent.ModifierFlags
    ) -> String? {
        guard modifiers.intersection([.command, .control, .option]).isEmpty,
              let characters = event.characters,
              !characters.isEmpty,
              characters.unicodeScalars.allSatisfy({
                  !CharacterSet.controlCharacters.contains($0)
              }) else {
            return nil
        }
        return characters
    }

    func moveSelection(_ offset: Int) {
        moveFocus(offset, extendingSelection: false)
    }

    func select(itemID: UUID) {
        guard items.contains(where: { $0.id == itemID }) else { return }
        focusedItemID = itemID
        selectionAnchorID = itemID
        selectedItemIDs = [itemID]
        refreshSelection(scrollToLeading: false)
    }

    func beginEditing() {
        guard let focusedItem,
              focusedItem.contentType == .text || focusedItem.contentType == .richText,
              let index = items.firstIndex(where: { $0.id == focusedItem.id }) else { return }
        editor?.removeFromSuperview()
        collectionView.scrollToItems(
            at: [IndexPath(item: index, section: 0)],
            scrollPosition: .nearestHorizontalEdge
        )
        collectionView.layoutSubtreeIfNeeded()
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  let currentFocusedItem = focusedItemID.flatMap({
                      focusedID in items.first(where: { $0.id == focusedID })
                  }),
                  currentFocusedItem.id == focusedItem.id,
                  let card = representedCardView(for: focusedItem.id) else { return }
            installEditor(for: currentFocusedItem, anchoredTo: card)
        }
    }

    private func installEditor(for focusedItem: ClipboardItem, anchoredTo card: ClipboardCardView) {
        let cardFrame = card.convert(card.bounds, to: self)
        let textEditor = TextCardEditor(
            frame: cardFrame.insetBy(dx: -4, dy: -4),
            text: presentationsByItemID[focusedItem.id]?.title
                ?? CardContentPresenter().displayTitle(for: focusedItem)
        )
        textEditor.onCancel = { [weak self] in
            guard let self else { return }
            editor?.removeFromSuperview()
            editor = nil
            window?.makeFirstResponder(self)
        }
        textEditor.onCommit = { [weak self] newText in
            guard let self, let focusedItem = self.focusedItem else { return }
            let updatedItem = ClipboardItem(
                id: focusedItem.id,
                contentType: .text,
                contentData: Data(newText.utf8),
                searchText: newText,
                sourceAppBundleID: focusedItem.sourceAppBundleID,
                sourceAppName: focusedItem.sourceAppName,
                createdAt: focusedItem.createdAt,
                deviceID: focusedItem.deviceID,
                pinnedPinboardID: focusedItem.pinnedPinboardID,
                metadata: focusedItem.metadata
            )
            do {
                try delegate?.clipboardPanelView(self, didCommitEdited: updatedItem)
                editor?.removeFromSuperview()
                editor = nil
                window?.makeFirstResponder(self)
            } catch {
                presentOperationError(
                    title: "Unable to Update Clipboard Item",
                    logPrefix: "OpenPaste clipboard item update failed:",
                    error: error
                )
            }
        }
        addSubview(textEditor)
        editor = textEditor
        window?.makeFirstResponder(textEditor)
    }

    private func representedCardView(for itemID: UUID) -> ClipboardCardView? {
        visibleCardViews().first { $0.item?.id == itemID }
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        pinboardBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pinboardBar)
        configurePinboardBar()

        collectionViewLayout.scrollDirection = .horizontal
        collectionViewLayout.itemSize = NSSize(width: cardWidth, height: cardHeight)
        collectionViewLayout.minimumInteritemSpacing = 12
        collectionViewLayout.minimumLineSpacing = 12
        collectionViewLayout.sectionInset = NSEdgeInsets(
            top: verticalPadding,
            left: horizontalPadding,
            bottom: verticalPadding,
            right: horizontalPadding
        )
        collectionView.collectionViewLayout = collectionViewLayout
        collectionView.isSelectable = false
        collectionView.backgroundColors = [.clear]
        collectionView.delegate = self
        collectionView.register(
            ClipboardCardCollectionViewItem.self,
            forItemWithIdentifier: ClipboardCardCollectionViewItem.identifier
        )
        collectionView.registerForDraggedTypes([.openPasteClipboardItemID])

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = false
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        scrollView.documentView = collectionView
        addSubview(scrollView)
        dataSource = NSCollectionViewDiffableDataSource<Int, UUID>(
            collectionView: collectionView
        ) { [weak self] collectionView, indexPath, itemID in
            guard let self,
                  items.indices.contains(indexPath.item),
                  items[indexPath.item].id == itemID,
                  let collectionItem = collectionView.makeItem(
                    withIdentifier: ClipboardCardCollectionViewItem.identifier,
                    for: indexPath
                  ) as? ClipboardCardCollectionViewItem else {
                return NSCollectionViewItem()
            }
            let item = items[indexPath.item]
            configure(collectionItem, with: item)
            return collectionItem
        }

        emptyLabel.font = .systemFont(ofSize: 14, weight: .medium)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.setAccessibilityLabel("Clipboard collection empty state")
        addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            pinboardBar.topAnchor.constraint(equalTo: topAnchor),
            pinboardBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            pinboardBar.trailingAnchor.constraint(equalTo: trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: pinboardBar.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
        ])

        var initialSnapshot = NSDiffableDataSourceSnapshot<Int, UUID>()
        initialSnapshot.appendSections([0])
        dataSource?.apply(initialSnapshot, animatingDifferences: false)
    }

    private func configurePinboardBar() {
        pinboardBar.onSelectCollection = { [weak self] selection in
            guard let self else { return }
            self.delegate?.clipboardPanelView(self, didSelect: selection)
        }
        pinboardBar.onCreatePinboard = { [weak self] anchor in
            self?.presentCreatePinboard(containing: [], relativeTo: anchor)
        }
        pinboardBar.onEditPinboard = { [weak self] pinboard, anchor in
            self?.presentEditPinboard(pinboard, relativeTo: anchor)
        }
        pinboardBar.onDeletePinboard = { [weak self] pinboard in
            self?.confirmDeletePinboard(pinboard)
        }
        pinboardBar.onMoveItems = { [weak self] itemIDs, pinboardID in
            self?.performPinboardAction(
                .moveItems(itemIDs: itemIDs, pinboardID: pinboardID, index: nil)
            ) ?? false
        }
        pinboardBar.onMovePinboard = { [weak self] pinboardID, index in
            self?.performPinboardAction(.movePinboard(id: pinboardID, to: index)) ?? false
        }
        pinboardBar.onBeginSearch = { [weak self] in
            self?.beginSearch(initialText: nil)
        }
        pinboardBar.onSearchRequestChange = { [weak self] request in
            guard let self else { return }
            delegate?.clipboardPanelView(self, didChangeSearch: request)
        }
        pinboardBar.onFocusSearchResults = { [weak self] in
            self?.focusSearchResults()
        }
        pinboardBar.onEndSearch = { [weak self] collection in
            guard let self else { return }
            delegate?.clipboardPanelView(self, didEndSearchSelecting: collection)
        }
        pinboardBar.onRequestDismiss = { [weak self] in
            guard let self else { return }
            delegate?.clipboardPanelViewDidRequestDismiss(self)
        }
    }

    private var selectedPinboardID: UUID? {
        guard case .pinboard(let pinboardID) = collectionSelection else { return nil }
        return pinboardID
    }


    private func moveFocus(_ offset: Int, extendingSelection: Bool) {
        guard !items.isEmpty else { return }
        let currentIndex = focusedItemID.flatMap { focusedID in
            items.firstIndex(where: { $0.id == focusedID })
        } ?? (offset < 0 ? 0 : items.count - 1)
        let nextIndex: Int
        if extendingSelection {
            nextIndex = min(max(currentIndex + offset, 0), items.count - 1)
        } else {
            let candidate = currentIndex + offset
            nextIndex = ((candidate % items.count) + items.count) % items.count
        }
        focusedItemID = items[nextIndex].id
        if extendingSelection {
            let anchorID = selectionAnchorID ?? items[currentIndex].id
            selectionAnchorID = anchorID
            selectRange(from: anchorID, to: items[nextIndex].id)
        } else {
            selectionAnchorID = items[nextIndex].id
            selectedItemIDs = [items[nextIndex].id]
        }
        refreshSelection(scrollToLeading: false)
    }

    private func selectRange(from anchorID: UUID, to focusedID: UUID) {
        guard let anchorIndex = items.firstIndex(where: { $0.id == anchorID }),
              let focusedIndex = items.firstIndex(where: { $0.id == focusedID }) else { return }
        let bounds = min(anchorIndex, focusedIndex)...max(anchorIndex, focusedIndex)
        selectedItemIDs = bounds.map { items[$0].id }
    }

    private func selectAllDisplayedItems() {
        guard !items.isEmpty else { return }
        selectedItemIDs = items.map(\.id)
        focusedItemID = focusedItemID ?? items.first?.id
        selectionAnchorID = items.first?.id
        refreshSelection(scrollToLeading: false)
    }

    private func refreshSelection(scrollToLeading: Bool) {
        let selectedIDs = Set(selectedItemIDs)
        let focusedIndex = focusedItemID.flatMap { focusedID in
            items.firstIndex(where: { $0.id == focusedID })
        }
        for collectionItem in collectionView.visibleItems() {
            guard let collectionItem = collectionItem as? ClipboardCardCollectionViewItem,
                  let itemID = collectionItem.cardView.item?.id,
                  let index = items.firstIndex(where: { $0.id == itemID }) else {
                continue
            }
            collectionItem.cardView.isSelected = selectedIDs.contains(itemID)
            collectionItem.cardView.isNeighbor = focusedIndex.map {
                abs(index - $0) == 1
            } ?? false
        }
        if scrollToLeading, !items.isEmpty {
            collectionView.scrollToItems(
                at: [IndexPath(item: 0, section: 0)],
                scrollPosition: .leadingEdge
            )
        } else if !items.isEmpty {
            scrollFocusedCardIntoView()
        }
        if let focusedItem {
            delegate?.clipboardPanelView(self, didFocus: focusedItem)
        }
    }

    private func scrollFocusedCardIntoView() {
        guard let focusedItemID,
              let index = items.firstIndex(where: { $0.id == focusedItemID }),
              let attributes = collectionView.layoutAttributesForItem(
                at: IndexPath(item: index, section: 0)
              ) else { return }
        guard !collectionView.visibleRect.contains(attributes.frame) else { return }
        _ = collectionView.scrollToVisible(attributes.frame)
    }

    private func visibleCardViews() -> [ClipboardCardView] {
        collectionView.visibleItems().compactMap {
            ($0 as? ClipboardCardCollectionViewItem)?.cardView
        }
    }

    private func configureVisibleImageHighlights() {
        for card in visibleCardViews() {
            configureImageHighlightIfNeeded(for: card)
        }
    }

    private func configureImageHighlightIfNeeded(for card: ClipboardCardView) {
        guard isSearching,
              let item = card.item,
              item.contentType == .image else {
            return
        }
        card.configureImageSearchHighlight(
            query: imageHighlightQuery,
            cache: imageSearchHighlightCache,
            generation: searchDisplayGeneration
        )
    }

    private func activateFocusedItem() {
        guard let focusedItem else { return }
        delegate?.clipboardPanelView(self, didActivate: focusedItem)
    }

    private func showFocusedSearchResult() {
        guard isSearching,
              selectedItemIDs.count == 1,
              let focusedItemID,
              let result = searchResultsByItemID[focusedItemID] else { return }
        let location = result.locations.first(where: { $0 == .history })
            ?? result.locations.first
        guard let location else { return }
        delegate?.clipboardPanelView(self, didRequestShow: focusedItemID, in: location)
    }

    private func requestPlainText() {
        guard let focusedItem else { return }
        delegate?.clipboardPanelView(self, didRequestPlainTextFor: focusedItem)
    }

    private func requestQuickLook() {
        guard let focusedItem,
              let url = Self.fileURL(for: focusedItem),
              let previewItem = url as QLPreviewItem? else { return }
        let panel = QLPreviewPanel.shared()
        panel?.dataSource = Self.quickLookDataSource(previewItem)
        panel?.makeKeyAndOrderFront(nil)
    }

    private func requestDeletion() {
        let selectedItems = selectedItemsInVisibleOrder
        guard !selectedItems.isEmpty else { return }
        let requiresConfirmation = selectedItems.count != 1
            || selectedItems.contains(where: { $0.pinnedPinboardID != nil })
            || selectedPinboardID != nil
        guard requiresConfirmation else {
            deleteItems(selectedItems.map(\.id))
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete selected items?"
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        presentConfirmation(alert) { [weak self] in
            self?.deleteItems(selectedItems.map(\.id))
        }
    }

    private func deleteItems(_ itemIDs: [UUID]) {
        do {
            try delegate?.clipboardPanelView(self, didDeleteItems: itemIDs)
        } catch {
            presentOperationError(
                title: "Unable to Delete Clipboard Items",
                logPrefix: "OpenPaste clipboard item delete failed:",
                error: error
            )
        }
    }

    private func presentCreatePinboard(containing itemIDs: [UUID], relativeTo anchor: NSView) {
        let usedColors = Set(pinboards.map(\.colorIndex))
        let defaultColorIndex = Pinboard.validColorIndices.first(where: { !usedColors.contains($0) })
            ?? (pinboards.count % Pinboard.validColorIndices.count)
        presentPinboardEditor(
            name: "",
            colorIndex: defaultColorIndex,
            commitTitle: "Create",
            relativeTo: anchor
        ) { [weak self] name, colorIndex in
            guard let self else { return }
            _ = try self.delegate?.clipboardPanelView(
                self,
                perform: .create(name: name, colorIndex: colorIndex, itemIDs: itemIDs)
            )
        }
    }

    private func presentEditPinboard(_ pinboard: Pinboard, relativeTo anchor: NSView) {
        presentPinboardEditor(
            name: pinboard.name,
            colorIndex: pinboard.colorIndex,
            commitTitle: "Save",
            relativeTo: anchor
        ) { [weak self] name, colorIndex in
            guard let self else { return }
            _ = try self.delegate?.clipboardPanelView(
                self,
                perform: .update(id: pinboard.id, name: name, colorIndex: colorIndex)
            )
        }
    }

    private func presentPinboardEditor(
        name: String,
        colorIndex: Int,
        commitTitle: String,
        relativeTo anchor: NSView,
        onCommit: @escaping (String, Int) throws -> Void
    ) {
        pinboardPopover?.performClose(nil)
        let editorController = PinboardEditorViewController(
            name: name,
            colorIndex: colorIndex,
            commitTitle: commitTitle
        )
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = editorController
        editorController.onCancel = { [weak popover] in popover?.performClose(nil) }
        editorController.onCommit = { [weak popover] name, colorIndex in
            try onCommit(name, colorIndex)
            popover?.performClose(nil)
        }
        editorController.onError = { [weak self] error in self?.presentPinboardOperationError(error) }
        pinboardPopover = popover
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
    }

    private func confirmDeletePinboard(_ pinboard: Pinboard) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete “\(pinboard.name)”?"
        alert.informativeText = "The Pinboard and all its content will be deleted. This action cannot be undone."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        presentConfirmation(alert) { [weak self] in
            self?.performPinboardAction(.deletePinboard(id: pinboard.id))
        }
    }

    private func presentConfirmation(_ alert: NSAlert, confirmed: @escaping () -> Void) {
        guard let window else { return }
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            confirmed()
        }
    }

    @discardableResult
    private func performPinboardAction(_ action: ClipboardPanelPinboardAction) -> Bool {
        do {
            _ = try delegate?.clipboardPanelView(self, perform: action)
            return true
        } catch {
            presentPinboardOperationError(error)
            return false
        }
    }

    private func presentPinboardOperationError(_ error: Error) {
        presentOperationError(
            title: "Unable to Update Pinboards",
            logPrefix: "OpenPaste pinboard operation failed:",
            error: error
        )
    }

    private func presentOperationError(title: String, logPrefix: String, error: Error) {
        NSLog("\(logPrefix) \(error.localizedDescription)")
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        if let window {
            alert.beginSheetModal(for: window)
        }
    }

    private func configureAccessibilityActions(for card: ClipboardCardView, item: ClipboardItem) {
        var actions = pinboards.map { pinboard in
            NSAccessibilityCustomAction(name: "Pin to \(pinboard.name)") { [weak self] in
                guard let self else { return false }
                prepareManagementSelection(cardItemID: item.id)
                return performPinboardAction(
                    .moveItems(
                        itemIDs: selectedItemsInVisibleOrder.map(\.id),
                        pinboardID: pinboard.id,
                        index: nil
                    )
                )
            }
        }
        if item.pinnedPinboardID != nil {
            actions.append(
                NSAccessibilityCustomAction(name: "Unpin") { [weak self] in
                    guard let self else { return false }
                    prepareManagementSelection(cardItemID: item.id)
                    return performPinboardAction(
                        .unpinItems(itemIDs: selectedItemsInVisibleOrder.map(\.id))
                    )
                }
            )
        }
        card.setAccessibilityCustomActions(actions)
    }

    private func prepareManagementSelection(cardItemID: UUID) {
        guard !selectedItemIDs.contains(cardItemID) else { return }
        focusedItemID = cardItemID
        selectionAnchorID = cardItemID
        selectedItemIDs = [cardItemID]
        refreshSelection(scrollToLeading: false)
    }


    private func contextMenu(for card: ClipboardCardView) -> NSMenu? {
        guard let item = card.item else { return nil }
        if !selectedItemIDs.contains(item.id) {
            focusedItemID = item.id
            selectionAnchorID = item.id
            selectedItemIDs = [item.id]
            refreshSelection(scrollToLeading: false)
        }
        let selectedItems = selectedItemsInVisibleOrder
        let menu = NSMenu()
        if isSearching, let result = searchResultsByItemID[item.id] {
            searchLocationByMenuItem.removeAll()
            let showInItem = NSMenuItem(title: "Show in", action: nil, keyEquivalent: "")
            let showInMenu = NSMenu(title: "Show in")
            for location in result.locations {
                let title: String
                let image: NSImage?
                switch location {
                case .history:
                    title = "Show in Clipboard"
                    image = NSImage(
                        systemSymbolName: "clock.arrow.circlepath",
                        accessibilityDescription: nil
                    )
                case .pinboard(let pinboardID):
                    guard let pinboard = pinboards.first(where: { $0.id == pinboardID }) else {
                        continue
                    }
                    title = pinboard.name
                    image = PinboardColorPalette.dotImage(colorIndex: pinboard.colorIndex)
                }
                let locationItem = NSMenuItem(
                    title: title,
                    action: #selector(showSearchLocation(_:)),
                    keyEquivalent: ""
                )
                locationItem.target = self
                locationItem.image = image
                searchLocationByMenuItem[ObjectIdentifier(locationItem)] = location
                showInMenu.addItem(locationItem)
            }
            if !showInMenu.items.isEmpty {
                showInItem.submenu = showInMenu
                menu.addItem(showInItem)
                menu.addItem(.separator())
            }
        }
        let pinMenuItem = NSMenuItem(title: "Pin", action: nil, keyEquivalent: "")
        let pinMenu = NSMenu(title: "Pin")
        for pinboard in pinboards {
            let item = NSMenuItem(title: pinboard.name, action: #selector(pinSelection(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = pinboard.id.uuidString
            item.image = PinboardColorPalette.dotImage(colorIndex: pinboard.colorIndex)
            item.isEnabled = !selectedItems.allSatisfy { $0.pinnedPinboardID == pinboard.id }
            pinMenu.addItem(item)
        }
        if !pinboards.isEmpty {
            pinMenu.addItem(.separator())
        }
        let createItem = NSMenuItem(title: "Create Pinboard…", action: #selector(createPinboardFromSelection(_:)), keyEquivalent: "")
        createItem.target = self
        createItem.representedObject = card.item?.id.uuidString
        pinMenu.addItem(createItem)
        pinMenuItem.submenu = pinMenu
        menu.addItem(pinMenuItem)

        if selectedItems.contains(where: { $0.pinnedPinboardID != nil }) {
            let unpinItem = NSMenuItem(title: "Unpin", action: #selector(unpinSelection(_:)), keyEquivalent: "")
            unpinItem.target = self
            menu.addItem(unpinItem)
        }
        return menu
    }

    @objc private func showSearchLocation(_ sender: NSMenuItem) {
        guard selectedItemIDs.count == 1,
              let focusedItemID,
              let location = searchLocationByMenuItem[ObjectIdentifier(sender)] else { return }
        delegate?.clipboardPanelView(self, didRequestShow: focusedItemID, in: location)
    }

    @objc private func pinSelection(_ sender: NSMenuItem) {
        guard let rawID = sender.representedObject as? String,
              let pinboardID = UUID(uuidString: rawID) else { return }
        performPinboardAction(
            .moveItems(itemIDs: selectedItemsInVisibleOrder.map(\.id), pinboardID: pinboardID, index: nil)
        )
    }

    @objc private func createPinboardFromSelection(_ sender: NSMenuItem) {
        let menuAnchor = sender.menu?.supermenu?.items
            .compactMap { $0.view }
            .first
        let cardAnchor = focusedItemID.flatMap { representedCardView(for: $0) }
        let anchor = menuAnchor ?? cardAnchor ?? pinboardBar
        presentCreatePinboard(
            containing: selectedItemsInVisibleOrder.map(\.id),
            relativeTo: anchor
        )
    }

    @objc private func unpinSelection(_ sender: NSMenuItem) {
        performPinboardAction(.unpinItems(itemIDs: selectedItemsInVisibleOrder.map(\.id)))
    }

    private static func fileURL(for item: ClipboardItem) -> URL? {
        if case .file = item.contentType,
           let raw = String(data: item.contentData, encoding: .utf8),
           let url = URL(string: raw) {
            return url
        }
        guard let text = String(data: item.contentData, encoding: .utf8) else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openpaste-\(item.id.uuidString).txt")
        try? text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static func quickLookDataSource(_ item: QLPreviewItem) -> NSObject & QLPreviewPanelDataSource {
        SingleItemQuickLookDataSource(item: item)
    }
}

extension ClipboardPanelView: ClipboardCardViewDelegate {
    func clipboardCardView(_ card: ClipboardCardView, didClickWith event: NSEvent) {
        guard let item = card.item else { return }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers.contains(.shift) {
            let anchorID = selectionAnchorID ?? focusedItemID ?? item.id
            focusedItemID = item.id
            selectionAnchorID = anchorID
            selectRange(from: anchorID, to: item.id)
            refreshSelection(scrollToLeading: false)
            return
        }
        focusedItemID = item.id
        selectionAnchorID = item.id
        selectedItemIDs = [item.id]
        refreshSelection(scrollToLeading: false)
        delegate?.clipboardPanelView(self, didActivate: item)
    }

    func clipboardCardViewDragItems(_ card: ClipboardCardView) -> [ClipboardItem] {
        guard let item = card.item else { return [] }
        if !selectedItemIDs.contains(item.id) {
            focusedItemID = item.id
            selectionAnchorID = item.id
            selectedItemIDs = [item.id]
            refreshSelection(scrollToLeading: false)
        }
        return selectedItemsInVisibleOrder
    }

    func clipboardCardViewMenu(_ card: ClipboardCardView) -> NSMenu? {
        contextMenu(for: card)
    }
}

extension ClipboardPanelView: NSCollectionViewDelegate {
    func collectionView(
        _ collectionView: NSCollectionView,
        willDisplay item: NSCollectionViewItem,
        forRepresentedObjectAt indexPath: IndexPath
    ) {
        guard let item = item as? ClipboardCardCollectionViewItem,
              let itemID = item.cardView.item?.id else { return }
        let focusedIndex = focusedItemID.flatMap { focusedID in
            items.firstIndex(where: { $0.id == focusedID })
        }
        item.cardView.isSelected = selectedItemIDs.contains(itemID)
        item.cardView.isNeighbor = focusedIndex.map {
            abs(indexPath.item - $0) == 1
        } ?? false
        configureImageHighlightIfNeeded(for: item.cardView)

    }
    func normalizedReorderInsertionIndex(
        moving itemIDs: [UUID],
        proposedIndex: Int
    ) -> Int {
        let movedIDs = Set(itemIDs)
        let rawInsertionIndex = min(max(proposedIndex, 0), items.count)
        let removedBeforeInsertion = items.prefix(rawInsertionIndex).count {
            movedIDs.contains($0.id)
        }
        return rawInsertionIndex - removedBeforeInsertion
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        validateDrop draggingInfo: any NSDraggingInfo,
        proposedIndexPath proposedDropIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
        dropOperation proposedDropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>
    ) -> NSDragOperation {
        guard allowsCollectionReordering,
              !draggedClipboardItemIDs(from: draggingInfo.draggingPasteboard).isEmpty else {
            return []
        }
        proposedDropOperation.pointee = .before
        return .move
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        acceptDrop draggingInfo: any NSDraggingInfo,
        indexPath: IndexPath,
        dropOperation: NSCollectionView.DropOperation
    ) -> Bool {
        guard allowsCollectionReordering,
              let pinboardID = selectedPinboardID else { return false }
        let itemIDs = draggedClipboardItemIDs(from: draggingInfo.draggingPasteboard)
        guard !itemIDs.isEmpty else { return false }
        let insertionIndex = normalizedReorderInsertionIndex(
            moving: itemIDs,
            proposedIndex: indexPath.item
        )
        return performPinboardAction(
            .moveItems(
                itemIDs: itemIDs,
                pinboardID: pinboardID,
                index: insertionIndex
            )
        )
    }
}

private final class SingleItemQuickLookDataSource: NSObject, QLPreviewPanelDataSource {
    private let item: QLPreviewItem

    init(item: QLPreviewItem) {
        self.item = item
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { 1 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        item
    }
}


private final class TextCardEditor: NSView {
    var onCommit: ((String) -> Void)?
    var onCancel: (() -> Void)?
    private let textView = NSTextView()

    init(frame frameRect: NSRect, text: String) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        layer?.borderWidth = 1
        textView.frame = bounds.insetBy(dx: 8, dy: 8)
        textView.autoresizingMask = [.width, .height]
        textView.string = text
        addSubview(textView)
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(textView)
        textView.selectAll(nil)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
        } else if event.keyCode == 36 && event.modifierFlags.contains(.command) {
            onCommit?(textView.string)
        } else {
            super.keyDown(with: event)
        }
    }
}

private func draggedClipboardItemIDs(from pasteboard: NSPasteboard) -> [UUID] {
    let identifiers = pasteboard.pasteboardItems?.compactMap { item -> UUID? in
        item.string(forType: .openPasteClipboardItemID).flatMap(UUID.init(uuidString:))
    } ?? []
    var seen = Set<UUID>()
    return identifiers.filter { seen.insert($0).inserted }
}
