import AppKit
import QuartzCore
import SuttoCore

/// Floating Apple HIG find bar for Markdown Preview (`⌘F`, `⌘G`, `⇧⌘G`, `Esc`).
/// Mounted top-right inside the document window below the melting header so it never adds a permanent chrome bar.
@MainActor
final class SuttoPreviewFindBar: NSView, NSTextFieldDelegate {
    var onQueryChanged: ((String) -> Void)?
    var onFindNext: (() -> Void)?
    var onFindPrevious: (() -> Void)?
    var onDismiss: (() -> Void)?

    private let backgroundView = NSVisualEffectView()
    private let searchField = NSTextField()
    private let countLabel = NSTextField(labelWithString: "")
    private let prevButton = NSButton()
    private let nextButton = NSButton()
    private let closeButton = NSButton()
    private weak var previousFirstResponder: NSResponder?

    var currentQuery: String {
        searchField.stringValue
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        isHidden = true
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.masksToBounds = false
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
        shadow.shadowBlurRadius = 16
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        self.shadow = shadow

        backgroundView.material = .hudWindow
        backgroundView.blendingMode = .withinWindow
        backgroundView.state = .active
        backgroundView.wantsLayer = true
        backgroundView.layer?.cornerRadius = 10
        backgroundView.layer?.cornerCurve = .continuous
        backgroundView.layer?.borderWidth = 1
        backgroundView.layer?.masksToBounds = true
        backgroundView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backgroundView)

        let iconView = NSImageView()
        iconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        iconView.contentTintColor = .secondaryLabelColor
        iconView.translatesAutoresizingMaskIntoConstraints = false

        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 13, weight: .regular)
        searchField.placeholderString = L10n.tr("find.preview.placeholder", fallback: "Find in Preview…")
        searchField.setAccessibilityLabel(L10n.tr("find.preview.placeholder", fallback: "Find in Preview…"))
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        configureNavButton(prevButton, symbol: "chevron.up", tooltip: L10n.tr("menu.edit.findPrevious", fallback: "Find Previous"), action: #selector(prevClicked))
        configureNavButton(nextButton, symbol: "chevron.down", tooltip: L10n.tr("menu.edit.findNext", fallback: "Find Next"), action: #selector(nextClicked))
        configureNavButton(closeButton, symbol: "xmark", tooltip: L10n.tr("find.preview.close", fallback: "Close Find"), action: #selector(closeClicked))

        let stack = NSStackView(views: [iconView, searchField, countLabel, prevButton, nextButton, closeButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        backgroundView.addSubview(stack)

        NSLayoutConstraint.activate([
            backgroundView.topAnchor.constraint(equalTo: topAnchor),
            backgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),

            stack.leadingAnchor.constraint(equalTo: backgroundView.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: backgroundView.trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: backgroundView.centerYAnchor),

            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            prevButton.widthAnchor.constraint(equalToConstant: 22),
            prevButton.heightAnchor.constraint(equalToConstant: 22),
            nextButton.widthAnchor.constraint(equalToConstant: 22),
            nextButton.heightAnchor.constraint(equalToConstant: 22),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22)
        ])

        updateAppearanceColors()
    }

    private func configureNavButton(_ button: NSButton, symbol: String, tooltip: String, action: Selector) {
        button.bezelStyle = .texturedRounded
        button.isBordered = false
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = tooltip
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    func updateAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            backgroundView.layer?.borderColor = SuttoTheme.hairlineSeparator.cgColor
        }
    }

    func present() {
        if isHidden {
            previousFirstResponder = window?.firstResponder
            isHidden = false
            updateAppearanceColors()
            if !SuttoTheme.shouldReduceMotion {
                backgroundView.layer?.opacity = 0
                let anim = CABasicAnimation(keyPath: "opacity")
                anim.fromValue = Float(0.0)
                anim.toValue = Float(1.0)
                anim.duration = 0.14
                anim.timingFunction = SuttoTheme.easeOutTimingFunction
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                backgroundView.layer?.opacity = 1
                CATransaction.commit()
                backgroundView.layer?.add(anim, forKey: "findBarEnter")
            } else {
                backgroundView.layer?.opacity = 1
            }
        }
        window?.makeFirstResponder(searchField)
        searchField.selectText(nil)
        if !searchField.stringValue.isEmpty {
            onQueryChanged?(searchField.stringValue)
        }
    }

    func dismiss(notify: Bool = true) {
        guard !isHidden else { return }
        let searchHadFocus: Bool = {
            guard let fr = window?.firstResponder else { return false }
            if fr === searchField { return true }
            if let tv = fr as? NSTextView, tv.delegate as AnyObject? === searchField { return true }
            return false
        }()
        isHidden = true
        countLabel.stringValue = ""
        let prior = previousFirstResponder
        previousFirstResponder = nil
        if searchHadFocus, let prior {
            window?.makeFirstResponder(prior)
        }
        if notify {
            onDismiss?()
        }
    }

    func updateMatchCount(current: Int, total: Int, capped: Bool = false) {
        guard !searchField.stringValue.isEmpty else {
            countLabel.stringValue = ""
            prevButton.isEnabled = false
            nextButton.isEnabled = false
            return
        }
        if total <= 0 {
            countLabel.stringValue = "0/0"
            prevButton.isEnabled = false
            nextButton.isEnabled = false
        } else {
            countLabel.stringValue = capped ? "\(current)/\(total)+" : "\(current)/\(total)"
            prevButton.isEnabled = true
            nextButton.isEnabled = true
        }
    }

    @objc private func prevClicked() {
        onFindPrevious?()
    }

    @objc private func nextClicked() {
        onFindNext?()
    }

    @objc private func closeClicked() {
        dismiss(notify: true)
    }

    func controlTextDidChange(_ obj: Notification) {
        onQueryChanged?(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            dismiss(notify: true)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                onFindPrevious?()
            } else {
                onFindNext?()
            }
            return true
        default:
            return false
        }
    }
}
