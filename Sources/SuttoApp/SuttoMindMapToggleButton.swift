import AppKit
import QuartzCore

@MainActor
final class SuttoMindMapToggleButton: NSView {
    var onToggle: (() -> Void)?
    private(set) var isSelected = false

    private let trackLayer = CALayer()
    private let hoverLayer = CALayer()
    private let iconLayer = CALayer()
    private var trackingArea: NSTrackingArea?
    private let tooltipPopover = SuttoTooltipPopover()
    private var isHovered = false
    private var isWritingQuiet = false
    private var suppressedTooltip = false
    private var cachedDark: Bool?
    private var cachedSelected: Bool?
    private var cachedScale: CGFloat?

    private let buttonW: CGFloat = 28.0
    private let buttonH: CGFloat = 26.0
    private let iconSize: CGFloat = 13.0

    override init(frame frameRect: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 26))
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: buttonW).isActive = true
        heightAnchor.constraint(equalToConstant: buttonH).isActive = true
        setupLayers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            tooltipPopover.teardown()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override var intrinsicContentSize: NSSize { NSSize(width: buttonW, height: buttonH) }
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var focusRingType: NSFocusRingType {
        get { .exterior }
        set {}
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: buttonH * 0.5, yRadius: buttonH * 0.5).fill()
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
    override func accessibilityLabel() -> String? {
        L10n.tr("toolbar.mindMap.tooltip", fallback: "Mind Map View")
    }
    override func accessibilityHelp() -> String? { "⇧⌘M" }
    override func accessibilityValue() -> Any? { isSelected ? 1 : 0 }
    override func accessibilityPerformPress() -> Bool {
        onToggle?()
        return true
    }

    func setSelected(_ selected: Bool, animated: Bool) {
        guard isSelected != selected else { return }
        isSelected = selected
        cachedSelected = nil
        updateAppearanceColors(animated: animated && !SuttoTheme.shouldReduceMotion)
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    func setWritingQuietMode(_ quiet: Bool, animated: Bool) {
        guard isWritingQuiet != quiet else { return }
        isWritingQuiet = quiet
        applyWritingQuietOpacity(isQuiet: isWritingQuiet, isHovered: isHovered, animated: animated)
    }

    func dismissTooltipImmediately() {
        tooltipPopover.hide(immediate: true)
    }

    func refreshAccessibilityTheme() {
        cachedDark = nil
        updateAppearanceColors(animated: false)
        applyWritingQuietOpacity(isQuiet: isWritingQuiet, isHovered: isHovered, animated: false)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        iconLayer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        cachedScale = nil
        updateAppearanceColors(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        cachedDark = nil
        updateAppearanceColors(animated: false)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { applyWritingQuietOpacity(isQuiet: isWritingQuiet, isHovered: isHovered, animated: true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { applyWritingQuietOpacity(isQuiet: isWritingQuiet, isHovered: isHovered, animated: true) }
        return ok
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 || event.keyCode == 36 {
            tooltipPopover.hide(immediate: true)
            onToggle?()
            return
        }
        super.keyDown(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyWritingQuietOpacity(isQuiet: isWritingQuiet, isHovered: isHovered, animated: true)
        updateHoverLayer()
        showTooltipIfAllowed()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        suppressedTooltip = false
        updateHoverLayer()
        tooltipPopover.hide(immediate: false)
        applyWritingQuietOpacity(isQuiet: isWritingQuiet, isHovered: isHovered, animated: true)
    }

    override func mouseDown(with event: NSEvent) {
        tooltipPopover.hide(immediate: true)
        suppressedTooltip = true
        applyPressScale(true)
        defer { applyPressScale(false) }

        guard let win = window else { return }
        while true {
            guard let nextEvent = win.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else { break }
            let loc = convert(nextEvent.locationInWindow, from: nil)
            let inside = bounds.contains(loc)
            if nextEvent.type == .leftMouseDragged {
                applyPressScale(inside)
            } else if nextEvent.type == .leftMouseUp {
                if inside {
                    onToggle?()
                }
                break
            }
        }
    }

    private func setupLayers() {
        guard let root = layer else { return }
        root.masksToBounds = false

        trackLayer.frame = NSRect(x: 0, y: 0, width: buttonW, height: buttonH)
        trackLayer.cornerRadius = buttonH * 0.5
        trackLayer.cornerCurve = .continuous
        trackLayer.borderWidth = 0.5
        root.addSublayer(trackLayer)

        hoverLayer.frame = NSRect(x: 2, y: 2, width: buttonW - 4, height: buttonH - 4)
        hoverLayer.cornerRadius = (buttonH - 4) * 0.5
        hoverLayer.cornerCurve = .continuous
        hoverLayer.opacity = 0
        root.addSublayer(hoverLayer)

        iconLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        iconLayer.bounds = CGRect(x: 0, y: 0, width: iconSize, height: iconSize)
        iconLayer.position = CGPoint(x: buttonW * 0.5, y: buttonH * 0.5)
        iconLayer.contentsGravity = .resizeAspect
        iconLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        root.addSublayer(iconLayer)

        updateAppearanceColors(animated: false)
    }

    private func updateHoverLayer() {
        let show = isHovered && !isSelected
        CATransaction.begin()
        CATransaction.setAnimationDuration(SuttoTheme.shouldReduceMotion ? 0.0 : 0.14)
        CATransaction.setAnimationTimingFunction(SuttoTheme.easeOutTimingFunction)
        hoverLayer.opacity = show ? 1.0 : 0.0
        CATransaction.commit()
    }

    private func applyPressScale(_ pressed: Bool) {
        let s: CGFloat = (pressed && !SuttoTheme.shouldReduceMotion) ? 0.94 : 1.0
        CATransaction.begin()
        CATransaction.setAnimationDuration(pressed ? 0.10 : 0.15)
        CATransaction.setAnimationTimingFunction(SuttoTheme.easeOutTimingFunction)
        iconLayer.transform = CATransform3DMakeScale(s, s, 1.0)
        CATransaction.commit()
    }

    private func showTooltipIfAllowed() {
        guard isHovered,
              !suppressedTooltip,
              let win = window,
              NSApp.isActive,
              (win.isKeyWindow || win.styleMask.contains(.fullScreen))
        else { return }
        tooltipPopover.show(
            title: L10n.tr("toolbar.mindMap.tooltip", fallback: "Mind Map View"),
            shortcut: "⇧⌘M",
            anchorRectProvider: { [weak self] in
                guard let self, let curWin = self.window else { return nil }
                return curWin.convertToScreen(self.convert(self.bounds, to: nil))
            },
            parentWindow: win
        )
    }

    private func updateAppearanceColors(animated: Bool) {
        let isDark = effectiveAppearance.isDarkAppearance
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            if animated {
                CATransaction.setAnimationDuration(0.16)
                CATransaction.setAnimationTimingFunction(SuttoTheme.easeOutTimingFunction)
            } else {
                CATransaction.setDisableActions(true)
            }
            hoverLayer.backgroundColor = SuttoTheme.segmentedHoverFill.cgColor
            if isSelected {
                trackLayer.backgroundColor = SuttoTheme.segmentedPill.cgColor
                trackLayer.borderColor = SuttoTheme.segmentedPillBorder.cgColor
                trackLayer.shadowColor = NSColor.black.cgColor
                trackLayer.shadowOpacity = isDark ? 0.34 : 0.11
                trackLayer.shadowRadius = 2.6
                trackLayer.shadowOffset = CGSize(width: 0, height: -0.75)
            } else {
                trackLayer.backgroundColor = SuttoTheme.segmentedTrack.cgColor
                trackLayer.borderColor = SuttoTheme.hairlineSeparator.cgColor
                trackLayer.shadowOpacity = 0.0
            }
            CATransaction.commit()

            if cachedDark != isDark || cachedSelected != isSelected || cachedScale != scale {
                cachedDark = isDark
                cachedSelected = isSelected
                cachedScale = scale
                iconLayer.contents = SuttoTheme.renderTintedSymbol(
                    name: "flowchart",
                    fallbackName: "arrow.triangle.branch",
                    pointSize: 12.5,
                    weight: isSelected ? .semibold : .regular,
                    color: isSelected ? SuttoTheme.accentTint : SuttoTheme.secondaryInk,
                    iconSize: iconSize,
                    scale: scale
                )
            }
        }
    }
}
