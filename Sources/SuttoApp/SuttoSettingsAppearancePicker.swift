import AppKit
import QuartzCore
import SuttoCore

// MARK: - Visual Theme Picker (macOS System Settings Style)

@MainActor
final class AppearancePickerView: NSView {
    var onSelect: ((AppearancePreference) -> Void)?

    var selectedPreference: AppearancePreference = .system {
        didSet {
            let changed = (oldValue != selectedPreference)
            for (pref, card) in cards {
                card.isSelected = (pref == selectedPreference)
            }
            if changed {
                NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
                NSAccessibility.post(element: self, notification: .valueChanged)
                if let prev = cards[oldValue] {
                    NSAccessibility.post(element: prev, notification: .valueChanged)
                }
                if let cur = cards[selectedPreference] {
                    NSAccessibility.post(element: cur, notification: .valueChanged)
                }
            }
        }
    }

    override func accessibilitySelectedChildren() -> [Any]? {
        guard let selected = cards[selectedPreference] else { return [] }
        return [selected]
    }

    override func accessibilityValue() -> Any? {
        cards[selectedPreference]?.accessibilityLabel()
    }

    var cardsByPreference: [AppearancePreference: NSControl] {
        cards
    }

    func card(for preference: AppearancePreference) -> NSControl {
        cards[preference]!
    }

    private var cards: [AppearancePreference: ThemeOptionCard] = [:]
    private let orderedPreferences: [AppearancePreference] = [.system, .light, .dark]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.required, for: .vertical)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(L10n.tr("settings.appearance.label", fallback: "Appearance"))

        let titles: [AppearancePreference: String] = [
            .system: L10n.tr("settings.appearance.system", fallback: "System"),
            .light: L10n.tr("settings.appearance.light", fallback: "Light"),
            .dark: L10n.tr("settings.appearance.dark", fallback: "Dark")
        ]

        var orderedCards: [ThemeOptionCard] = []
        for pref in orderedPreferences {
            let card = ThemeOptionCard(preference: pref, title: titles[pref] ?? pref.rawValue)
            card.target = self
            card.action = #selector(cardSelected(_:))
            card.onArrowNavigate = { [weak self] delta in
                self?.moveSelection(by: delta)
            }
            cards[pref] = card
            orderedCards.append(card)
            addSubview(card)
        }

        // Equal-width horizontal chain with explicit 14pt outer padding and 14pt inter-card spacing.
        var constraints: [NSLayoutConstraint] = [
            heightAnchor.constraint(greaterThanOrEqualToConstant: 128)
        ]
        for (idx, card) in orderedCards.enumerated() {
            constraints.append(contentsOf: [
                card.topAnchor.constraint(equalTo: topAnchor, constant: 14),
                card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
                card.heightAnchor.constraint(equalToConstant: 102)
            ])
            if idx == 0 {
                constraints.append(card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14))
            } else {
                let prev = orderedCards[idx - 1]
                constraints.append(card.leadingAnchor.constraint(equalTo: prev.trailingAnchor, constant: 14))
                constraints.append(card.widthAnchor.constraint(equalTo: prev.widthAnchor))
            }
            if idx == orderedCards.count - 1 {
                constraints.append(card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14))
            }
        }
        NSLayoutConstraint.activate(constraints)
        setAccessibilityChildren(orderedCards)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func cardSelected(_ sender: ThemeOptionCard) {
        // Keep focus synchronized when keyboard focus is already inside the radio group
        if let fr = window?.firstResponder as? ThemeOptionCard, fr !== sender {
            window?.makeFirstResponder(sender)
        }
        selectedPreference = sender.preference
        onSelect?(sender.preference)
    }

    private func moveSelection(by delta: Int) {
        let basePref: AppearancePreference
        if let focused = window?.firstResponder as? ThemeOptionCard {
            basePref = focused.preference
        } else {
            basePref = selectedPreference
        }
        guard let idx = orderedPreferences.firstIndex(of: basePref) else { return }
        let nextIdx = (idx + delta + orderedPreferences.count) % orderedPreferences.count
        let nextPref = orderedPreferences[nextIdx]
        selectedPreference = nextPref
        if let card = cards[nextPref] {
            window?.makeFirstResponder(card)
        }
        onSelect?(nextPref)
    }
}

@MainActor
private final class ThemeOptionCard: NSControl {
    let preference: AppearancePreference
    var onArrowNavigate: ((Int) -> Void)?

    var isSelected: Bool = false {
        didSet {
            guard oldValue != isSelected else { return }
            updateVisualState(animated: window?.isVisible == true)
        }
    }

    private let previewFrameView = NSView()
    private let thumbnailView: ThemePreviewThumbnailView
    private let titleLabel: NSTextField
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    init(preference: AppearancePreference, title: String) {
        self.preference = preference
        self.thumbnailView = ThemePreviewThumbnailView(preference: preference)
        self.titleLabel = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        setContentCompressionResistancePriority(.required, for: .vertical)

        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(title)

        previewFrameView.translatesAutoresizingMaskIntoConstraints = false
        previewFrameView.wantsLayer = true
        previewFrameView.layer?.cornerRadius = 10

        thumbnailView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailView.wantsLayer = true
        thumbnailView.layer?.cornerRadius = 7
        thumbnailView.layer?.masksToBounds = true

        previewFrameView.addSubview(thumbnailView)
        NSLayoutConstraint.activate([
            thumbnailView.topAnchor.constraint(equalTo: previewFrameView.topAnchor, constant: 3),
            thumbnailView.bottomAnchor.constraint(equalTo: previewFrameView.bottomAnchor, constant: -3),
            thumbnailView.leadingAnchor.constraint(equalTo: previewFrameView.leadingAnchor, constant: 3),
            thumbnailView.trailingAnchor.constraint(equalTo: previewFrameView.trailingAnchor, constant: -3)
        ])

        titleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        titleLabel.alignment = .center
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(previewFrameView)
        addSubview(titleLabel)

        NSLayoutConstraint.activate([
            previewFrameView.topAnchor.constraint(equalTo: topAnchor),
            previewFrameView.leadingAnchor.constraint(equalTo: leadingAnchor),
            previewFrameView.trailingAnchor.constraint(equalTo: trailingAnchor),
            previewFrameView.heightAnchor.constraint(equalToConstant: 78),

            titleLabel.topAnchor.constraint(equalTo: previewFrameView.bottomAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2),
            titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        updateVisualState(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, isEnabled else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateVisualState(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateVisualState(animated: true)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        var wasInside = true
        applyPressTransform(pressed: true)

        var releasedInside = false
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let pt = convert(next.locationInWindow, from: nil)
            let inside = bounds.contains(pt)
            if next.type == .leftMouseDragged {
                if wasInside != inside {
                    wasInside = inside
                    applyPressTransform(pressed: inside)
                }
            } else if next.type == .leftMouseUp {
                releasedInside = inside
                break
            }
        }

        applyPressTransform(pressed: false)
        if releasedInside {
            performClick(self)
        }
    }

    override func performClick(_ sender: Any?) {
        guard isEnabled else { return }
        sendAction(action, to: target)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49, 36, 76: // Space, Return, Enter
            performClick(self)
        case 123, 126: // Left / Up arrow
            onArrowNavigate?(-1)
        case 124, 125: // Right / Down arrow
            onArrowNavigate?(1)
        default:
            super.keyDown(with: event)
        }
    }

    override func accessibilityValue() -> Any? {
        isSelected ? 1 : 0
    }

    override func accessibilityPerformPress() -> Bool {
        performClick(self)
        return true
    }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: previewFrameView.frame, xRadius: 10, yRadius: 10).fill()
    }

    override var focusRingMaskBounds: NSRect {
        previewFrameView.frame
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateVisualState(animated: false)
        thumbnailView.needsDisplay = true
    }

    private func animateLayerProperty(
        _ layer: CALayer,
        keyPath: String,
        from fromValue: Any?,
        to toValue: Any?,
        duration: CFTimeInterval,
        key: String
    ) {
        layer.add(
            CABasicAnimation.suttoEaseOut(keyPath: keyPath, from: fromValue, to: toValue, duration: duration),
            forKey: key
        )
    }

    private func applyPressTransform(pressed: Bool) {
        guard let layer = previewFrameView.layer else { return }
        if SuttoTheme.shouldReduceMotion {
            layer.transform = CATransform3DIdentity
            return
        }
        // Center-anchored subtle tactile press (Emil Kowalski micro-interaction)
        let bounds = previewFrameView.bounds
        let scale: CGFloat = pressed ? 0.97 : 1.0
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, bounds.midX, bounds.midY, 0)
        t = CATransform3DScale(t, scale, scale, 1.0)
        t = CATransform3DTranslate(t, -bounds.midX, -bounds.midY, 0)

        let from = layer.presentation()?.transform ?? layer.transform
        layer.transform = t
        animateLayerProperty(layer, keyPath: "transform", from: from, to: t, duration: pressed ? 0.08 : 0.16, key: "suttoPressScale")
    }

    private func updateVisualState(animated: Bool) {
        guard let frameLayer = previewFrameView.layer else { return }
        let dark = effectiveAppearance.isDarkAppearance
        let highContrast = SuttoTheme.shouldIncreaseContrast

        var targetBorderColor: CGColor = NSColor.separatorColor.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isSelected {
                targetBorderColor = NSColor.controlAccentColor.cgColor
            } else if isHovered {
                targetBorderColor = dark
                    ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.28).cgColor
                    : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.22).cgColor
            } else {
                targetBorderColor = dark
                    ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: highContrast ? 0.22 : 0.08).cgColor
                    : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: highContrast ? 0.20 : 0.08).cgColor
            }
        }
        let targetBorderWidth: CGFloat = isSelected ? 2.5 : 1.0

        if animated && !SuttoTheme.shouldReduceMotion {
            animateLayerProperty(
                frameLayer,
                keyPath: "borderColor",
                from: frameLayer.presentation()?.borderColor ?? frameLayer.borderColor,
                to: targetBorderColor,
                duration: 0.16,
                key: "suttoSelectionRingColor"
            )
            animateLayerProperty(
                frameLayer,
                keyPath: "borderWidth",
                from: frameLayer.presentation()?.borderWidth ?? frameLayer.borderWidth,
                to: targetBorderWidth,
                duration: 0.16,
                key: "suttoSelectionRingWidth"
            )
        }

        frameLayer.borderColor = targetBorderColor
        frameLayer.borderWidth = targetBorderWidth

        titleLabel.font = .systemFont(ofSize: 12, weight: isSelected ? .semibold : .regular)
        titleLabel.textColor = isSelected ? .labelColor : .secondaryLabelColor
    }
}

/// Crisp vector-drawn miniature Sutto document preview rendered inside each theme card.
@MainActor
private final class ThemePreviewThumbnailView: NSView {
    private let preference: AppearancePreference

    init(preference: AppearancePreference) {
        self.preference = preference
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let rect = bounds

        switch preference {
        case .light:
            drawMiniatureWindow(in: ctx, rect: rect, dark: false)
        case .dark:
            drawMiniatureWindow(in: ctx, rect: rect, dark: true)
        case .system:
            let midX = floor(rect.midX)
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: 0, width: midX, height: rect.height))
            drawMiniatureWindow(in: ctx, rect: rect, dark: false)
            ctx.restoreGState()

            ctx.saveGState()
            ctx.clip(to: CGRect(x: midX, y: 0, width: rect.width - midX, height: rect.height))
            drawMiniatureWindow(in: ctx, rect: rect, dark: true)
            ctx.restoreGState()

            // Crisp split seam between Light and Dark halves
            ctx.setFillColor(NSColor(srgbRed: 0.5, green: 0.5, blue: 0.54, alpha: 0.35).cgColor)
            ctx.fill(CGRect(x: midX - 0.5, y: 0, width: 1, height: rect.height))
        }

        // Subtle inner edge hairline so white Light card stands out on white surface
        let borderPath = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 6.5, yRadius: 6.5)
        borderPath.lineWidth = 1.0
        NSColor(srgbRed: 0, green: 0, blue: 0, alpha: preference == .dark ? 0.35 : 0.10).setStroke()
        borderPath.stroke()
    }

    private func fillRoundedRect(_ rect: CGRect, radius: CGFloat, color: NSColor, in ctx: CGContext) {
        ctx.setFillColor(color.cgColor)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.fillPath()
    }

    private func drawMiniatureWindow(in ctx: CGContext, rect: CGRect, dark: Bool) {
        let bg = dark
            ? NSColor(srgbRed: 0.118, green: 0.118, blue: 0.122, alpha: 1.0)
            : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        let titleBarBg = dark
            ? NSColor(srgbRed: 0.160, green: 0.160, blue: 0.168, alpha: 1.0)
            : NSColor(srgbRed: 0.960, green: 0.960, blue: 0.968, alpha: 1.0)
        let sep = dark
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.08)
            : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.07)
        let headingAccent = dark
            ? NSColor(srgbRed: 0.392, green: 0.710, blue: 1.0, alpha: 0.95)
            : NSColor(srgbRed: 0.0, green: 0.440, blue: 0.880, alpha: 0.90)
        let linePrimary = dark
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.24)
            : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.18)
        let lineSecondary = dark
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.13)
            : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.10)
        let codeBlockBg = dark
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.06)
            : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.045)

        // Canvas & miniature title bar
        ctx.setFillColor(bg.cgColor)
        ctx.fill(rect)

        let barH: CGFloat = 17
        ctx.setFillColor(titleBarBg.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: rect.width, height: barH))
        ctx.setFillColor(sep.cgColor)
        ctx.fill(CGRect(x: 0, y: barH - 0.5, width: rect.width, height: 0.5))

        // Miniature traffic-light dots
        let dotColors: [NSColor] = [
            NSColor(srgbRed: 1.0, green: 0.37, blue: 0.34, alpha: 0.85),
            NSColor(srgbRed: 1.0, green: 0.74, blue: 0.18, alpha: 0.85),
            NSColor(srgbRed: 0.15, green: 0.79, blue: 0.25, alpha: 0.85)
        ]
        for (i, color) in dotColors.enumerated() {
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: CGRect(x: 7 + CGFloat(i) * 7, y: 6.5, width: 4.5, height: 4.5))
        }

        // Miniature mode pill on right of titlebar
        fillRoundedRect(CGRect(x: rect.width - 34, y: 4.5, width: 27, height: 8), radius: 4, color: lineSecondary, in: ctx)

        // Miniature Markdown document body
        let contentX: CGFloat = 14
        let contentW = rect.width - 28

        fillRoundedRect(CGRect(x: contentX, y: barH + 10, width: contentW * 0.46, height: 5.5), radius: 2.5, color: headingAccent, in: ctx)
        fillRoundedRect(CGRect(x: contentX, y: barH + 21, width: contentW * 0.88, height: 3.5), radius: 1.75, color: linePrimary, in: ctx)
        fillRoundedRect(CGRect(x: contentX, y: barH + 28, width: contentW * 0.72, height: 3.5), radius: 1.75, color: lineSecondary, in: ctx)
        fillRoundedRect(CGRect(x: contentX, y: barH + 37, width: contentW * 0.92, height: 15), radius: 3.5, color: codeBlockBg, in: ctx)
        fillRoundedRect(CGRect(x: contentX + 6, y: barH + 42.5, width: contentW * 0.44, height: 3), radius: 1.5, color: linePrimary, in: ctx)
    }
}
