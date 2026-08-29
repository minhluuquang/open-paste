import AppKit

/// Draws one full-width Search filter choice with separate active and keyboard-focus states.
@MainActor
final class ClipboardSearchFilterPaletteRow: NSButton {
  var isKeyboardFocused = false {
    didSet {
      guard isKeyboardFocused != oldValue else { return }
      needsDisplay = true
    }
  }

  override var state: NSControl.StateValue {
    didSet {
      needsDisplay = true
      setAccessibilityValue(state == .on ? "Selected" : "Not selected")
    }
  }

  override var isHighlighted: Bool {
    didSet { needsDisplay = true }
  }

  private let rowImageView = NSImageView()
  private let rowTitleLabel = NSTextField(labelWithString: "")
  private var isPointerHovered = false
  private var hoverTrackingArea: NSTrackingArea?

  init(
    title: String,
    image: NSImage?,
    target: AnyObject?,
    action: Selector?
  ) {
    super.init(frame: .zero)
    self.title = title
    self.target = target
    self.action = action
    setButtonType(.pushOnPushOff)
    isBordered = false
    bezelStyle = .inline
    focusRingType = .none
    wantsLayer = true
    layer?.cornerRadius = 10
    translatesAutoresizingMaskIntoConstraints = false

    rowImageView.image = image
    rowImageView.imageScaling = .scaleProportionallyDown
    rowImageView.contentTintColor = .secondaryLabelColor
    rowImageView.translatesAutoresizingMaskIntoConstraints = false
    rowImageView.setAccessibilityElement(false)

    rowTitleLabel.stringValue = title
    rowTitleLabel.font = .systemFont(ofSize: 14, weight: .regular)
    rowTitleLabel.textColor = .labelColor
    rowTitleLabel.lineBreakMode = .byTruncatingTail
    rowTitleLabel.translatesAutoresizingMaskIntoConstraints = false
    rowTitleLabel.setAccessibilityElement(false)

    addSubview(rowImageView)
    addSubview(rowTitleLabel)

    var constraints = [
      heightAnchor.constraint(equalToConstant: 36),
      rowTitleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
      rowTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
    ]
    if image == nil {
      rowImageView.isHidden = true
      constraints.append(rowTitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12))
    } else {
      constraints.append(contentsOf: [
        rowImageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
        rowImageView.centerYAnchor.constraint(equalTo: centerYAnchor),
        rowImageView.widthAnchor.constraint(equalToConstant: 16),
        rowImageView.heightAnchor.constraint(equalToConstant: 16),
        rowTitleLabel.leadingAnchor.constraint(equalTo: rowImageView.trailingAnchor, constant: 10),
      ])
    }
    NSLayoutConstraint.activate(constraints)
  }

  required init?(coder: NSCoder) { nil }

  override func hitTest(_ point: NSPoint) -> NSView? {
    bounds.contains(point) ? self : nil
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverTrackingArea {
      removeTrackingArea(hoverTrackingArea)
    }
    let hoverTrackingArea = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self
    )
    addTrackingArea(hoverTrackingArea)
    self.hoverTrackingArea = hoverTrackingArea
  }

  override func mouseEntered(with event: NSEvent) {
    isPointerHovered = true
    needsDisplay = true
  }

  override func mouseExited(with event: NSEvent) {
    isPointerHovered = false
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    let backgroundColor: NSColor?
    if isKeyboardFocused || isPointerHovered || isHighlighted {
      backgroundColor = .labelColor.withAlphaComponent(0.10)
    } else if state == .on {
      backgroundColor = .controlAccentColor.withAlphaComponent(0.16)
    } else {
      backgroundColor = nil
    }
    backgroundColor?.setFill()
    if backgroundColor != nil {
      NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
    }
  }
}

/// Keeps grouped Search filter sections ordered from the visual top of a scroll view.
final class ClipboardSearchFilterDocumentView: NSView {
  override var isFlipped: Bool { true }
}
