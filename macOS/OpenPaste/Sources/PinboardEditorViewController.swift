import AppKit
import OpenPasteCore

@MainActor
final class PinboardEditorViewController: NSViewController, NSTextFieldDelegate {
    var onCancel: (() -> Void)?
    var onCommit: ((String, Int) throws -> Void)?
    var onError: ((Error) -> Void)?

    private let initialName: String
    private let commitTitle: String
    private let nameField = NSTextField()
    private let duplicateLabel = NSTextField(labelWithString: "A pinboard with this name already exists.")
    private let commitButton = NSButton()
    private var swatchButtons: [PinboardColorSwatchButton] = []
    private var selectedColorIndex: Int

    init(name: String = "", colorIndex: Int, commitTitle: String) {
        initialName = name
        selectedColorIndex = colorIndex
        self.commitTitle = commitTitle
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 280, height: 176)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let rootView = NSView()
        rootView.translatesAutoresizingMaskIntoConstraints = false

        nameField.stringValue = initialName
        nameField.placeholderString = "Pinboard Name"
        nameField.font = .systemFont(ofSize: 13)
        nameField.delegate = self
        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.setAccessibilityLabel("Pinboard name")
        rootView.addSubview(nameField)

        let swatchRows = (0..<2).map { rowIndex in
            (0..<6).map { columnIndex -> NSView in
                let colorIndex = rowIndex * 6 + columnIndex
                let button = PinboardColorSwatchButton(colorIndex: colorIndex)
                button.target = self
                button.action = #selector(selectColor(_:))
                button.isColorSelected = colorIndex == selectedColorIndex
                swatchButtons.append(button)
                return button
            }
        }
        let swatchGrid = NSGridView(views: swatchRows)
        swatchGrid.rowSpacing = 8
        swatchGrid.columnSpacing = 12
        swatchGrid.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(swatchGrid)

        duplicateLabel.font = .systemFont(ofSize: 11)
        duplicateLabel.textColor = .systemRed
        duplicateLabel.maximumNumberOfLines = 2
        duplicateLabel.isHidden = true
        duplicateLabel.translatesAutoresizingMaskIntoConstraints = false
        duplicateLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        rootView.addSubview(duplicateLabel)

        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancelButton.bezelStyle = .rounded
        cancelButton.setAccessibilityLabel("Cancel pinboard changes")

        commitButton.title = commitTitle
        commitButton.target = self
        commitButton.action = #selector(commit)
        commitButton.bezelStyle = .rounded
        commitButton.keyEquivalent = "\r"
        commitButton.setAccessibilityLabel(commitTitle == "Create" ? "Create pinboard" : "Save pinboard")

        let buttonRow = NSStackView(views: [cancelButton, commitButton])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.distribution = .fillEqually
        buttonRow.spacing = 8
        buttonRow.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(buttonRow)

        NSLayoutConstraint.activate([
            nameField.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 16),
            nameField.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 16),
            nameField.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -16),
            nameField.heightAnchor.constraint(equalToConstant: 26),

            swatchGrid.topAnchor.constraint(equalTo: nameField.bottomAnchor, constant: 12),
            swatchGrid.centerXAnchor.constraint(equalTo: rootView.centerXAnchor),

            duplicateLabel.topAnchor.constraint(equalTo: swatchGrid.bottomAnchor, constant: 8),
            duplicateLabel.leadingAnchor.constraint(equalTo: nameField.leadingAnchor),
            duplicateLabel.trailingAnchor.constraint(equalTo: nameField.trailingAnchor),

            buttonRow.topAnchor.constraint(greaterThanOrEqualTo: duplicateLabel.bottomAnchor, constant: 8),
            buttonRow.leadingAnchor.constraint(equalTo: nameField.leadingAnchor),
            buttonRow.trailingAnchor.constraint(equalTo: nameField.trailingAnchor),
            buttonRow.bottomAnchor.constraint(equalTo: rootView.bottomAnchor, constant: -14),
            buttonRow.heightAnchor.constraint(equalToConstant: 28),
        ])
        view = rootView
        refreshCommitAvailability()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(nameField)
        nameField.selectText(nil)
    }

    func controlTextDidChange(_ notification: Notification) {
        duplicateLabel.isHidden = true
        refreshCommitAvailability()
    }

    @objc private func selectColor(_ sender: PinboardColorSwatchButton) {
        selectedColorIndex = sender.colorIndex
        for button in swatchButtons {
            button.isColorSelected = button.colorIndex == selectedColorIndex
        }
    }

    @objc private func cancel() {
        onCancel?()
    }

    @objc private func commit() {
        do {
            try onCommit?(nameField.stringValue, selectedColorIndex)
        } catch SQLiteStorageError.duplicatePinboardName {
            duplicateLabel.isHidden = false
            nameField.selectText(nil)
        } catch {
            onError?(error)
        }
    }

    private func refreshCommitAvailability() {
        commitButton.isEnabled = !nameField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
    }
}

private final class PinboardColorSwatchButton: NSButton {
    let colorIndex: Int
    var isColorSelected = false {
        didSet { refreshAppearance() }
    }

    init(colorIndex: Int) {
        self.colorIndex = colorIndex
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        isBordered = false
        image = PinboardColorPalette.dotImage(colorIndex: colorIndex, diameter: 18)
        imagePosition = .imageOnly
        toolTip = PinboardColorPalette.name(at: colorIndex)
        setAccessibilityLabel("\(PinboardColorPalette.name(at: colorIndex)) pinboard color")
        widthAnchor.constraint(equalToConstant: 28).isActive = true
        heightAnchor.constraint(equalToConstant: 28).isActive = true
        refreshAppearance()
    }

    required init?(coder: NSCoder) { nil }

    private func refreshAppearance() {
        layer?.cornerRadius = 7
        layer?.borderWidth = isColorSelected ? 2 : 0
        layer?.borderColor = PinboardColorPalette.color(at: colorIndex).cgColor
        layer?.backgroundColor = isColorSelected
            ? PinboardColorPalette.color(at: colorIndex).withAlphaComponent(0.12).cgColor
            : NSColor.clear.cgColor
        setAccessibilityValue(isColorSelected ? "Selected" : "Not selected")
    }
}
