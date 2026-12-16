import AppKit

/// Compact zero-animation floating Go to Line overlay (`⌘L`).
/// Mounted inside the document window so it works cleanly in fullscreen and preserves focus on cancel.
@MainActor
final class SuttoGoToLineOverlayView: NSView, NSTextFieldDelegate {
    var onJumpToLine: ((Int) -> Void)?
    var onDismissFallbackFocus: (() -> Void)?

    private let backdropButton = NSButton()
    private let shadowContainer = NSView()
    private let cardView = NSVisualEffectView()
    private let lineField = NSTextField()
    private let hintLabel = NSTextField(labelWithString: "")
    private var maxLineCount: Int = 1
    private weak var previousFirstResponder: NSResponder?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        isHidden = true
        wantsLayer = true
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        backdropButton.title = ""
        backdropButton.isBordered = false
        backdropButton.isTransparent = true
        backdropButton.setAccessibilityElement(false)
        backdropButton.target = self
        backdropButton.action = #selector(backdropClicked)
        backdropButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdropButton)

        shadowContainer.wantsLayer = true
        shadowContainer.layer?.masksToBounds = false
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
        shadow.shadowBlurRadius = 20
        shadow.shadowOffset = NSSize(width: 0, height: -6)
        shadowContainer.shadow = shadow
        shadowContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(shadowContainer)

        cardView.material = .hudWindow
        cardView.blendingMode = .withinWindow
        cardView.state = .active
        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = 11
        cardView.layer?.cornerCurve = .continuous
        cardView.layer?.borderWidth = 1
        cardView.layer?.masksToBounds = true
        cardView.translatesAutoresizingMaskIntoConstraints = false
        shadowContainer.addSubview(cardView)

        let iconView = NSImageView()
        iconView.image = NSImage(systemSymbolName: "arrow.right.to.line", accessibilityDescription: nil)
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        iconView.contentTintColor = .secondaryLabelColor
        iconView.setAccessibilityElement(false)
        iconView.translatesAutoresizingMaskIntoConstraints = false

        lineField.isBezeled = false
        lineField.drawsBackground = false
        lineField.focusRingType = .none
        lineField.font = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        lineField.delegate = self
        lineField.translatesAutoresizingMaskIntoConstraints = false

        hintLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        hintLabel.textColor = .tertiaryLabelColor
        hintLabel.alignment = .right
        hintLabel.setContentHuggingPriority(.required, for: .horizontal)
        hintLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

        let row = NSStackView(views: [iconView, lineField, hintLabel])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(row)

        NSLayoutConstraint.activate([
            backdropButton.topAnchor.constraint(equalTo: topAnchor),
            backdropButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdropButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdropButton.bottomAnchor.constraint(equalTo: bottomAnchor),

            shadowContainer.centerXAnchor.constraint(equalTo: centerXAnchor),
            shadowContainer.topAnchor.constraint(equalTo: topAnchor, constant: 64),
            shadowContainer.widthAnchor.constraint(equalToConstant: 268),
            shadowContainer.heightAnchor.constraint(equalToConstant: 44),

            cardView.topAnchor.constraint(equalTo: shadowContainer.topAnchor),
            cardView.leadingAnchor.constraint(equalTo: shadowContainer.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: shadowContainer.trailingAnchor),
            cardView.bottomAnchor.constraint(equalTo: shadowContainer.bottomAnchor),

            row.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -14),
            row.centerYAnchor.constraint(equalTo: cardView.centerYAnchor)
        ])

        updateAppearanceColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearanceColors()
    }

    func updateAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            cardView.layer?.borderColor = SuttoTheme.hairlineSeparator.cgColor
        }
    }

    func present(currentLine: Int, totalLines: Int, preservedResponder: NSResponder? = nil) {
        if let preservedResponder {
            previousFirstResponder = preservedResponder
        } else {
            let current = window?.firstResponder
            if let fieldEditor = current as? NSTextView, fieldEditor.isFieldEditor,
               fieldEditor.delegate as AnyObject? === lineField
            {
                // Keep existing prior responder when re-presenting
            } else {
                previousFirstResponder = current
            }
        }
        maxLineCount = max(1, totalLines)
        lineField.stringValue = ""
        let placeholder = L10n.format("gotoline.placeholder", fallback: "Go to line (1–%d)…", maxLineCount)
        lineField.placeholderString = placeholder
        lineField.setAccessibilityLabel(placeholder)
        hintLabel.stringValue = "L\(max(1, currentLine))/\(maxLineCount)"
        updateAppearanceColors()
        layer?.opacity = 1
        isHidden = false
        window?.makeFirstResponder(lineField)
    }

    @discardableResult
    func dismiss(restoreFocus: Bool = true) -> NSResponder? {
        let prior = previousFirstResponder
        guard !isHidden else { return prior }
        isHidden = true
        previousFirstResponder = nil
        if restoreFocus {
            if let prior, let win = window, win.makeFirstResponder(prior) {
                return prior
            }
            onDismissFallbackFocus?()
        }
        return prior
    }

    func commitTextForTesting(_ input: String) -> Int? {
        lineField.stringValue = input
        return Self.parseClampedZeroBasedLine(from: input, maxLineCount: maxLineCount)
    }

    func dispatchCommandForTesting(_ selector: Selector, text: String? = nil) -> Bool {
        if let text {
            lineField.stringValue = text
        }
        guard let editor = lineField.currentEditor() as? NSTextView else {
            return control(lineField, textView: NSTextView(), doCommandBy: selector)
        }
        return control(lineField, textView: editor, doCommandBy: selector)
    }

    @objc private func backdropClicked() {
        dismiss(restoreFocus: true)
    }

    /// Normalizes full-width digits (Japanese IME) to ASCII, rejects negative/non-numeric strings,
    /// clamps arbitrary-length positive integers to `maxLineCount`, and returns a 0-based line index.
    static func parseClampedZeroBasedLine(from raw: String, maxLineCount: Int) -> Int? {
        let halfWidth = raw.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? raw
        let trimmed = halfWidth.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.allSatisfy({ $0.isASCII && $0.isNumber })
        else { return nil }
        let upper = max(1, maxLineCount)
        if let oneBased = Int(trimmed) {
            return min(max(1, oneBased), upper) - 1
        }
        // Positive digit string exceeded Int.max -> clamp cleanly to the final line
        return upper - 1
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            dismiss(restoreFocus: true)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if let zeroBased = Self.parseClampedZeroBasedLine(from: lineField.stringValue, maxLineCount: maxLineCount) {
                let prior = dismiss(restoreFocus: false)
                onJumpToLine?(zeroBased)
                // If jump target did not take focus (e.g. Preview-only mode), restore prior responder cleanly
                if let win = window, win.firstResponder === win || win.firstResponder == nil, let prior {
                    _ = win.makeFirstResponder(prior)
                }
            } else {
                dismiss(restoreFocus: true)
            }
            return true
        default:
            return false
        }
    }
}
