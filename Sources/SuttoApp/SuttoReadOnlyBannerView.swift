import AppKit
import SuttoCore

/// Compact, Apple HIG frosted banner shown ONLY when inspecting a non-UTF-8 file in read-only mode.
/// Allows switching the display encoding live and saving a separate UTF-8 copy without modifying the original file.
@MainActor
final class SuttoReadOnlyBannerView: NSView {
    static let barHeight: CGFloat = 36.0

    var onSelectEncoding: ((FallbackTextEncoding) -> Void)?
    var onSaveUTF8Copy: (() -> Void)?

    private let effectView = NSVisualEffectView()
    private let hairlineView = NSView()
    private let lockIcon = NSImageView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let encodingPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let saveCopyButton = NSButton(title: "", target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isHidden = true
        wantsLayer = true
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        effectView.material = .headerView
        effectView.blendingMode = .withinWindow
        effectView.state = .active
        effectView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effectView)

        hairlineView.wantsLayer = true
        hairlineView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hairlineView)

        lockIcon.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)
        lockIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        lockIcon.contentTintColor = .secondaryLabelColor
        lockIcon.setAccessibilityElement(false)
        lockIcon.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.stringValue = L10n.tr(
            "readonly.banner.message",
            fallback: "Read-only (non-UTF-8) — original file is not modified."
        )
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        encodingPopup.controlSize = .small
        encodingPopup.font = .systemFont(ofSize: 11.5)
        for enc in FallbackTextEncoding.allCases {
            encodingPopup.addItem(withTitle: enc.displayName)
            encodingPopup.lastItem?.representedObject = enc.rawValue
        }
        encodingPopup.target = self
        encodingPopup.action = #selector(encodingChanged)
        encodingPopup.setAccessibilityLabel(L10n.tr("readonly.banner.encoding", fallback: "Text Encoding"))
        encodingPopup.translatesAutoresizingMaskIntoConstraints = false

        saveCopyButton.title = L10n.tr("readonly.banner.saveCopy", fallback: "Save UTF-8 Copy…")
        saveCopyButton.bezelStyle = .rounded
        saveCopyButton.controlSize = .small
        saveCopyButton.target = self
        saveCopyButton.action = #selector(saveCopyClicked)
        saveCopyButton.translatesAutoresizingMaskIntoConstraints = false

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [lockIcon, statusLabel, spacer, encodingPopup, saveCopyButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(stack)

        NSLayoutConstraint.activate([
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),

            hairlineView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hairlineView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hairlineView.bottomAnchor.constraint(equalTo: bottomAnchor),
            hairlineView.heightAnchor.constraint(equalToConstant: 1),

            stack.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -14),
            stack.centerYAnchor.constraint(equalTo: effectView.centerYAnchor)
        ])

        updateAppearanceColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearanceColors()
    }

    func updateAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            hairlineView.layer?.backgroundColor = SuttoTheme.hairlineSeparator.cgColor
        }
    }

    func configure(encoding: FallbackTextEncoding?) {
        guard let encoding else {
            isHidden = true
            return
        }
        if let idx = FallbackTextEncoding.allCases.firstIndex(of: encoding) {
            encodingPopup.selectItem(at: idx)
        }
        updateAppearanceColors()
        isHidden = false
    }

    @objc private func encodingChanged() {
        guard let raw = encodingPopup.selectedItem?.representedObject as? String,
              let enc = FallbackTextEncoding(rawValue: raw)
        else { return }
        onSelectEncoding?(enc)
    }

    @objc private func saveCopyClicked() {
        onSaveUTF8Copy?()
    }
}
