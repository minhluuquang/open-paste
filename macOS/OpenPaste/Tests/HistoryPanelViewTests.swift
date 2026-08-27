import AppKit
import OpenPasteCore
@testable import OpenPaste
import Testing

@MainActor
struct HistoryPanelViewTests {
    @Test func escapeRequestsPanelDismissal() {
        let view = HistoryPanelView(frame: NSRect(x: 0, y: 0, width: 240, height: 180))
        let delegate = HistoryPanelDelegateSpy()
        view.delegate = delegate
        let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false,
            keyCode: 53
        )
        #expect(event != nil)
        guard let event else { return }

        view.keyDown(with: event)

        #expect(delegate.didRequestDismiss)
    }

    @Test func showingPanelMakesHistoryViewFirstResponder() {
        let controller = PanelWindowController()

        controller.showPanel()

        #expect(controller.window?.firstResponder === controller.panelView)
        #expect(controller.window != nil)
        #expect(NSScreen.main != nil)
        if let window = controller.window, let screen = NSScreen.main {
            #expect(abs(window.frame.width - screen.visibleFrame.width) < 0.5)
            #expect(abs(window.frame.minY - screen.visibleFrame.minY) < 0.5)
            #expect(window.isOpaque)
            #expect(window.contentView?.layer != nil)
            #expect(!(window.contentView is NSVisualEffectView))
        }
        controller.dismissPanel()
    }

    @Test func arrowNavigationWrapsAroundCarousel() {
        let view = HistoryPanelView(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
        let items = makeItems(count: 3)
        view.update(items: items)

        view.select(itemID: items[2].id)
        view.moveSelection(1)
        #expect(view.selectedItem?.id == items[0].id)

        view.moveSelection(-1)
        #expect(view.selectedItem?.id == items[2].id)
    }

    @Test func refreshingCarouselKeepsOneArrangedCardPerItem() {
        let view = HistoryPanelView(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
        view.update(items: makeItems(count: 4))
        view.update(items: makeItems(count: 2))

        let stackView = view.subviews
            .compactMap { $0 as? NSScrollView }
            .first?.documentView?.subviews
            .compactMap { $0 as? NSStackView }
            .first
        #expect(stackView?.arrangedSubviews.count == 2)
    }

    @Test func carouselCardFramesDoNotOverlapAfterLayout() {
        let view = HistoryPanelView(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
        view.update(items: makeItems(count: 4))
        view.layoutSubtreeIfNeeded()

        let stackView = view.subviews
            .compactMap { $0 as? NSScrollView }
            .first?.documentView?.subviews
            .compactMap { $0 as? NSStackView }
            .first
        let frames = stackView?.arrangedSubviews.map(\.frame) ?? []
        #expect(frames.count == 4)
        #expect(zip(frames, frames.dropFirst()).allSatisfy { previous, next in
            previous.maxX <= next.minX
        })
    }

    private func makeItems(count: Int) -> [ClipboardItem] {
        (0..<count).map { index in
            ClipboardItem(
                contentType: .text,
                contentData: Data("carousel-\(index)".utf8),
                createdAt: Date(timeIntervalSince1970: TimeInterval(index)),
                deviceID: "test"
            )
        }
    }
}

private final class HistoryPanelDelegateSpy: HistoryPanelViewDelegate {
    var didRequestDismiss = false

    func historyPanelView(_ view: HistoryPanelView, didSelect item: ClipboardItem) {}

    func historyPanelView(_ view: HistoryPanelView, didActivate item: ClipboardItem) {}

    func historyPanelView(_ view: HistoryPanelView, didRequestPlainTextFor item: ClipboardItem) {}

    func historyPanelView(_ view: HistoryPanelView, didDelete item: ClipboardItem) {}

    func historyPanelView(_ view: HistoryPanelView, didQuickSelectIndex index: Int) {}

    func historyPanelView(_ view: HistoryPanelView, didCommitEdited item: ClipboardItem) {}

    func historyPanelViewDidRequestDismiss(_ view: HistoryPanelView) {
        didRequestDismiss = true
    }
}
