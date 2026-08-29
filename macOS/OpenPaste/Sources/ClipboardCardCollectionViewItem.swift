import AppKit
import OpenPasteCore

/// Owns one reusable clipboard card while it is represented by the collection view.
@MainActor
final class ClipboardCardCollectionViewItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("ClipboardCardCollectionViewItem")

    let cardView = ClipboardCardView(frame: .zero)

    override func loadView() {
        view = cardView
    }

    func configure(
        item: ClipboardItem,
        presentation: ClipboardCardPresentation,
        generation: UInt64,
        delegate: any ClipboardCardViewDelegate
    ) {
        cardView.delegate = delegate
        cardView.configure(
            item: item,
            presentation: presentation,
            generation: generation
        )
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cardView.delegate = nil
        cardView.prepareForReuse()
    }
}
