import AppKit

// MARK: - Section & Inset Card Views (Zero NSBox — explicit Auto Layout chains)

@MainActor
final class SettingsSectionView: NSView {
    init(title: String, card: NSView) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let header = NSTextField(labelWithString: title)
        header.font = .systemFont(ofSize: 12, weight: .semibold)
        header.textColor = .secondaryLabelColor
        header.translatesAutoresizingMaskIntoConstraints = false
        header.setContentCompressionResistancePriority(.required, for: .vertical)

        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        addSubview(card)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            header.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),

            card.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
final class SettingsCardView: NSView {
    init(rows: [NSView], dividerLeadingInset: CGFloat) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        setContentCompressionResistancePriority(.required, for: .vertical)

        var previous: NSView?
        for (index, row) in rows.enumerated() {
            if index > 0, let prev = previous {
                let divider = SettingsHairlineView()
                addSubview(divider)
                NSLayoutConstraint.activate([
                    divider.topAnchor.constraint(equalTo: prev.bottomAnchor),
                    divider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: dividerLeadingInset),
                    divider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
                    divider.heightAnchor.constraint(equalToConstant: 1)
                ])
                previous = divider
            }

            row.translatesAutoresizingMaskIntoConstraints = false
            row.setContentCompressionResistancePriority(.required, for: .vertical)
            addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: leadingAnchor),
                row.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
            if let prev = previous {
                row.topAnchor.constraint(equalTo: prev.bottomAnchor).isActive = true
            } else {
                row.topAnchor.constraint(equalTo: topAnchor).isActive = true
            }
            previous = row
        }

        if let last = previous {
            last.bottomAnchor.constraint(equalTo: bottomAnchor).isActive = true
        }
        applyCardAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        applyCardAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private func applyCardAppearance() {
        guard let layer else { return }
        let dark = effectiveAppearance.isDarkAppearance
        let highContrast = SuttoTheme.shouldIncreaseContrast
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.cornerRadius = 10
            layer.masksToBounds = false
            layer.borderWidth = highContrast ? 1.0 : 0.75
            if dark {
                layer.backgroundColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.045).cgColor
                layer.borderColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: highContrast ? 0.28 : 0.10).cgColor
            } else {
                layer.backgroundColor = NSColor.white.cgColor
                layer.borderColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: highContrast ? 0.24 : 0.08).cgColor
            }
        }
    }
}

@MainActor
private final class SettingsHairlineView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = SuttoTheme.hairlineSeparator.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
final class SettingsIconBadge: NSView {
    private let tint: NSColor
    private let imageView = NSImageView()

    init(symbolName: String, tint: NSColor) {
        self.tint = tint
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        imageView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        imageView.contentTintColor = tint
        imageView.setAccessibilityElement(false)
        imageView.translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(false)
        addSubview(imageView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 26),
            heightAnchor.constraint(equalToConstant: 26),
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        applyBadgeAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        applyBadgeAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private func applyBadgeAppearance() {
        guard let layer else { return }
        let dark = effectiveAppearance.isDarkAppearance
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.cornerRadius = 6
            layer.backgroundColor = tint.withAlphaComponent(dark ? 0.18 : 0.12).cgColor
        }
    }
}

// MARK: - Unified Settings Row & Hint Row

@MainActor
final class SettingsRowView: NSView {
    static func makeSwitch() -> NSSwitch {
        let control = NSSwitch()
        control.controlSize = .small
        control.translatesAutoresizingMaskIntoConstraints = false
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .vertical)
        return control
    }

    static func toggle(
        icon: SettingsIconBadge? = nil,
        title: String,
        subtitle: String? = nil,
        toggleSwitch: NSSwitch
    ) -> SettingsRowView {
        let subLabel: NSTextField? = if let subtitle, !subtitle.isEmpty {
            makeSubtitleLabel(subtitle)
        } else {
            nil
        }
        toggleSwitch.setAccessibilityLabel(title)
        return SettingsRowView(
            icon: icon,
            title: title,
            wrapsTitle: true,
            subtitleLabel: subLabel,
            trailingControl: toggleSwitch,
            trailingGap: 16,
            verticalPad: subtitle == nil ? 10 : 11,
            minHeight: subtitle == nil ? 38 : 48,
            flexibleGap: false
        )
    }

    static func action(
        icon: SettingsIconBadge? = nil,
        title: String,
        subtitleLabel: NSTextField,
        button: NSButton
    ) -> SettingsRowView {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .vertical)
        return SettingsRowView(
            icon: icon,
            title: title,
            wrapsTitle: false,
            subtitleLabel: subtitleLabel,
            trailingControl: button,
            trailingGap: 14,
            verticalPad: 11,
            minHeight: 50,
            flexibleGap: false
        )
    }

    static func segmented(title: String, control: NSSegmentedControl) -> SettingsRowView {
        control.setAccessibilityLabel(title)
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        return SettingsRowView(
            icon: nil,
            title: title,
            wrapsTitle: false,
            subtitleLabel: nil,
            trailingControl: control,
            trailingGap: 12,
            verticalPad: 0,
            minHeight: 40,
            flexibleGap: true
        )
    }

    private static func makeSubtitleLabel(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11.5)
        label.textColor = .secondaryLabelColor
        label.identifier = SuttoSettingsWindowController.bodyLabelIdentifier
        return label
    }

    private init(
        icon: SettingsIconBadge?,
        title: String,
        wrapsTitle: Bool,
        subtitleLabel: NSTextField?,
        trailingControl: NSView,
        trailingGap: CGFloat,
        verticalPad: CGFloat,
        minHeight: CGFloat,
        flexibleGap: Bool
    ) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.required, for: .vertical)

        let titleLabel = wrapsTitle
            ? NSTextField(wrappingLabelWithString: title)
            : NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .regular)
        titleLabel.textColor = .labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(trailingControl)

        if flexibleGap {
            titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            addSubview(titleLabel)
            NSLayoutConstraint.activate([
                heightAnchor.constraint(greaterThanOrEqualToConstant: minHeight),
                titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
                titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
                trailingControl.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
                trailingControl.centerYAnchor.constraint(equalTo: centerYAnchor),
                trailingControl.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: trailingGap),
                trailingControl.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8),
                bottomAnchor.constraint(greaterThanOrEqualTo: trailingControl.bottomAnchor, constant: 8)
            ])
            return
        }

        let textContainer = NSView()
        textContainer.translatesAutoresizingMaskIntoConstraints = false
        textContainer.setContentCompressionResistancePriority(.required, for: .vertical)

        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        if wrapsTitle {
            titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        textContainer.addSubview(titleLabel)

        var textConstraints: [NSLayoutConstraint] = [
            titleLabel.topAnchor.constraint(equalTo: textContainer.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: textContainer.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: textContainer.trailingAnchor)
        ]

        if let subtitleLabel {
            subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
            subtitleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
            subtitleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
            subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            textContainer.addSubview(subtitleLabel)
            textConstraints.append(contentsOf: [
                subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
                subtitleLabel.leadingAnchor.constraint(equalTo: textContainer.leadingAnchor),
                subtitleLabel.trailingAnchor.constraint(equalTo: textContainer.trailingAnchor),
                subtitleLabel.bottomAnchor.constraint(equalTo: textContainer.bottomAnchor)
            ])
        } else {
            textConstraints.append(titleLabel.bottomAnchor.constraint(equalTo: textContainer.bottomAnchor))
        }
        NSLayoutConstraint.activate(textConstraints)

        addSubview(textContainer)

        var constraints: [NSLayoutConstraint] = [
            textContainer.topAnchor.constraint(equalTo: topAnchor, constant: verticalPad),
            textContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -verticalPad),
            textContainer.trailingAnchor.constraint(equalTo: trailingControl.leadingAnchor, constant: -trailingGap),

            trailingControl.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            trailingControl.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailingControl.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8),
            trailingControl.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8),
            heightAnchor.constraint(greaterThanOrEqualToConstant: minHeight)
        ]

        if let icon {
            addSubview(icon)
            constraints.append(contentsOf: [
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                textContainer.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10)
            ])
        } else {
            constraints.append(textContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14))
        }
        NSLayoutConstraint.activate(constraints)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
final class SettingsHintRow: NSView {
    init(text: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.required, for: .vertical)

        let label = NSTextField(labelWithString: text)
        label.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.isSelectable = true
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.required, for: .vertical)

        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Custom NSWindow for Settings supporting keyboard-first ⌘1 / ⌘2 / ⌘3 tab navigation.
@MainActor
final class SettingsWindow: NSWindow {
    var onTabShortcut: ((Int) -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Ignore Caps Lock / NumPad flags so ⌘1–⌘3 keep working regardless of lock state
        let relevantFlags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if relevantFlags == .command, let chars = event.charactersIgnoringModifiers {
            switch chars {
            case "1":
                onTabShortcut?(0)
                return true
            case "2":
                onTabShortcut?(1)
                return true
            case "3":
                onTabShortcut?(2)
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}
