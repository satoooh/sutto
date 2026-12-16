import AppKit
import QuartzCore

private final class ModeSegmentAccessibilityElement: NSAccessibilityElement {
    private weak var owner: SuttoModeControl?
    private let index: Int

    init(owner: SuttoModeControl, index: Int) {
        self.owner = owner
        self.index = index
        super.init()
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .radioButton
    }

    override func accessibilityParent() -> Any? {
        owner
    }

    override func accessibilityTitle() -> String? {
        let owner = self.owner
        let idx = self.index
        return MainActor.assumeIsolated {
            owner?.accessibilityTitle(forSegment: idx)
        }
    }

    override func accessibilityHelp() -> String? {
        let owner = self.owner
        let idx = self.index
        return MainActor.assumeIsolated {
            owner?.accessibilityHelp(forSegment: idx)
        }
    }

    override func accessibilityValue() -> Any? {
        let owner = self.owner
        let idx = self.index
        let val: Int = MainActor.assumeIsolated {
            guard let owner else { return 0 }
            return owner.selectedSegment == idx ? 1 : 0
        }
        return val
    }

    override func accessibilityFrame() -> NSRect {
        let owner = self.owner
        let idx = self.index
        return MainActor.assumeIsolated {
            owner?.accessibilityScreenFrame(forSegment: idx) ?? .zero
        }
    }

    override func accessibilityPerformPress() -> Bool {
        let owner = self.owner
        let idx = self.index
        return MainActor.assumeIsolated {
            owner?.activateSegmentFromAccessibility(idx) ?? false
        }
    }
}

/// Tactile macOS capsule mode switcher built with Apple macOS HIG + Emil Kowalski's interaction rules:
/// - Optically balanced 12 pt SF Symbol triad shifting from `.regular` -> `.semibold` weight when active inside a 26 pt continuous capsule.
/// - Pointer clicks: subtle scale(0.965) press feedback + interruptible `CASpringAnimation` (`stiffness 420, damping 32`).
/// - Keyboard shortcuts (`⌘R` / `⇧⌘R`), Arrow / Space / Return keys, and VoiceOver AXPress: 0 ms instant state snap (never animate keyboard/AT actions).
/// - Origin-aware keycap tooltip with 420 ms initial delay and 0 ms instant handoff between adjacent segments.
/// - Exposed VoiceOver `.radioGroup` + `.radioButton` accessibility hierarchy and native exterior focus ring.
/// - Respects macOS Reduce Motion and Increase Contrast.
@MainActor
public final class SuttoModeControl: NSView {
    public struct SegmentSpec {
        let title: String
        let inactiveSymbolName: String
        let activeSymbolName: String
        let shortcutHint: String
        let accessibilityTitle: String
    }

    /// Called when a segment is activated. Parameters: `(selectedIndex, isPointerInteraction)`.
    /// Returns true if the mode transition was accepted by the state machine.
    public var onSelectSegment: ((Int, Bool) -> Bool)?
    /// Returns the active shortcut badge for hovering a segment given the current mode (or nil if no single-key transition).
    public var shortcutHintProvider: ((Int) -> String?)?
    public private(set) var selectedSegment: Int = 0

    private let specs: [SegmentSpec]
    private var segmentWidths: [CGFloat] = []
    private var segmentRects: [NSRect] = []
    private var hoveredSegment: Int?
    private var pressedSegment: Int?
    private var suppressedTooltipSegment: Int?

    private let trackLayer = CALayer()
    private let hoverLayer = CALayer()
    private let pillLayer = CALayer()
    private var segmentContentLayers: [CALayer] = []
    private var iconLayers: [CALayer] = []
    private var trackingArea: NSTrackingArea?
    private var accessibilityItems: [ModeSegmentAccessibilityElement] = []
    private let tooltipPopover = SuttoTooltipPopover()

    private var cachedIconThemeIsDark: Bool?
    private var cachedIconSelectedSegment: Int?
    private var cachedIconScale: CGFloat?
    private var isWritingQuiet = false
    private var isPointerInside = false

    private let trackPadding: CGFloat = 2.0
    private let segmentGap: CGFloat = 2.0
    private let preferredHeight: CGFloat = 26.0
    private let compactSegmentWidth: CGFloat = 28.0
    private let iconSize: CGFloat = 13.0

    public init(specs: [SegmentSpec]) {
        self.specs = specs
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setupLayers()
        computeIntrinsicSegmentWidths()
        let initialSize = intrinsicContentSize
        frame = NSRect(origin: .zero, size: initialSize)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: preferredHeight).isActive = true
        widthAnchor.constraint(equalToConstant: initialSize.width).isActive = true
        layoutLayers(for: bounds.size, animated: false)
        accessibilityItems = (0..<specs.count).map { ModeSegmentAccessibilityElement(owner: self, index: $0) }
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            tooltipPopover.teardown()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    public override var intrinsicContentSize: NSSize {
        let contentW = segmentWidths.reduce(0, +) + CGFloat(max(0, segmentWidths.count - 1)) * segmentGap
        let totalW = contentW + trackPadding * 2
        return NSSize(width: totalW, height: preferredHeight)
    }

    public override var focusRingType: NSFocusRingType {
        get { .exterior }
        set {}
    }

    public override var focusRingMaskBounds: NSRect {
        trackLayer.frame.isEmpty ? bounds : trackLayer.frame
    }

    public override func drawFocusRingMask() {
        let rect = focusRingMaskBounds
        NSBezierPath(roundedRect: rect, xRadius: rect.height * 0.5, yRadius: rect.height * 0.5).fill()
    }

    public override var acceptsFirstResponder: Bool {
        true
    }

    public override var canBecomeKeyView: Bool {
        true
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public override func isAccessibilityElement() -> Bool {
        true
    }

    public override func accessibilityRole() -> NSAccessibility.Role? {
        .radioGroup
    }

    public override func accessibilityLabel() -> String? {
        L10n.tr("toolbar.mode.label", fallback: "View Mode")
    }

    public override func accessibilityChildren() -> [Any]? {
        accessibilityItems
    }

    public override func accessibilitySelectedChildren() -> [Any]? {
        guard selectedSegment >= 0, selectedSegment < accessibilityItems.count else { return [] }
        return [accessibilityItems[selectedSegment]]
    }

    fileprivate func resolvedShortcutHint(forSegment index: Int) -> String? {
        guard index >= 0, index < specs.count else { return nil }
        if let provider = shortcutHintProvider {
            let hint = provider(index)
            return (hint?.isEmpty == false) ? hint : nil
        }
        return specs[index].shortcutHint.isEmpty ? nil : specs[index].shortcutHint
    }

    fileprivate func accessibilityTitle(forSegment index: Int) -> String {
        guard index >= 0, index < specs.count else { return "" }
        return specs[index].accessibilityTitle
    }

    fileprivate func accessibilityHelp(forSegment index: Int) -> String? {
        resolvedShortcutHint(forSegment: index)
    }

    fileprivate func accessibilityScreenFrame(forSegment index: Int) -> NSRect {
        guard index >= 0, index < segmentRects.count, window != nil else { return .zero }
        return NSAccessibility.screenRect(fromView: self, rect: segmentRects[index])
    }

    fileprivate func activateSegmentFromAccessibility(_ index: Int) -> Bool {
        triggerSelection(index, isPointer: false)
    }

    public func dismissTooltipImmediately() {
        tooltipPopover.hide(immediate: true)
    }

    /// Gently fades the compact mode pill while actively writing in Edit mode so attention
    /// stays on the prose; hovering, focusing, or switching modes restores full opacity.
    public func setWritingQuietMode(_ quiet: Bool, animated: Bool) {
        guard isWritingQuiet != quiet else { return }
        isWritingQuiet = quiet
        applyQuietOpacity(animated: animated)
    }

    private func applyQuietOpacity(animated: Bool) {
        let shouldDim = isWritingQuiet && !isPointerInside && (window?.firstResponder !== self)
        let dimAlpha: CGFloat = SuttoTheme.shouldIncreaseContrast ? 0.55 : 0.24
        let target: CGFloat = shouldDim ? dimAlpha : 1.0
        if animated && !SuttoTheme.shouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = shouldDim ? 0.42 : 0.14
                ctx.timingFunction = SuttoTheme.easeOutTimingFunction
                self.animator().alphaValue = target
            }
        } else {
            alphaValue = target
        }
    }

    public override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            applyQuietOpacity(animated: true)
        }
        return ok
    }

    public override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok {
            applyQuietOpacity(animated: true)
        }
        return ok
    }

    public override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    public func setSelectedSegment(_ index: Int, animated: Bool) {
        guard index >= 0, index < specs.count else { return }
        let previousSegment = selectedSegment
        let changed = (index != previousSegment)
        selectedSegment = index
        if !animated {
            tooltipPopover.hide(immediate: true)
        }
        let shouldAnimate = animated && changed && !SuttoTheme.shouldReduceMotion
        updatePillPosition(animated: shouldAnimate)
        updateSegmentColors(animated: shouldAnimate)
        if changed {
            NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
            NSAccessibility.post(element: self, notification: .valueChanged)
            if previousSegment >= 0 && previousSegment < accessibilityItems.count {
                NSAccessibility.post(element: accessibilityItems[previousSegment], notification: .valueChanged)
            }
            if index >= 0 && index < accessibilityItems.count {
                NSAccessibility.post(element: accessibilityItems[index], notification: .valueChanged)
            }
        }
    }

    private func triggerSelection(_ index: Int, isPointer: Bool) -> Bool {
        guard index >= 0, index < specs.count else { return false }
        let accepted = onSelectSegment?(index, isPointer) ?? true
        if accepted && selectedSegment != index {
            setSelectedSegment(index, animated: isPointer)
        }
        return accepted
    }

    private func setupLayers() {
        guard let root = layer else { return }
        root.masksToBounds = false

        trackLayer.cornerCurve = .continuous
        trackLayer.borderWidth = 0.5
        root.addSublayer(trackLayer)

        hoverLayer.cornerCurve = .continuous
        hoverLayer.opacity = 0
        root.addSublayer(hoverLayer)

        pillLayer.cornerCurve = .continuous
        pillLayer.borderWidth = 0.5
        pillLayer.shadowOpacity = 0.12
        pillLayer.shadowRadius = 2.6
        pillLayer.shadowOffset = CGSize(width: 0, height: -0.75)
        root.addSublayer(pillLayer)

        let scale = NSScreen.main?.backingScaleFactor ?? 2.0

        for _ in specs {
            let content = CALayer()
            content.anchorPoint = CGPoint(x: 0.5, y: 0.5)

            let iconLayer = CALayer()
            iconLayer.contentsGravity = .resizeAspect
            iconLayer.contentsScale = scale
            content.addSublayer(iconLayer)

            root.addSublayer(content)
            segmentContentLayers.append(content)
            iconLayers.append(iconLayer)
        }
    }

    private func computeIntrinsicSegmentWidths() {
        segmentWidths = specs.map { _ in compactSegmentWidth }
    }

    private func layoutLayers(for size: NSSize, animated: Bool) {
        let effectiveH = max(20.0, size.height > 0 ? size.height : preferredHeight)
        let segH = max(16.0, effectiveH - trackPadding * 2)

        var rects: [NSRect] = []
        var cursorX = trackPadding
        for w in segmentWidths {
            rects.append(NSRect(x: cursorX, y: trackPadding, width: w, height: segH))
            cursorX += w + segmentGap
        }
        segmentRects = rects

        let totalW = (rects.last?.maxX ?? size.width) + trackPadding

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.frame = NSRect(x: 0, y: 0, width: totalW, height: effectiveH)
        trackLayer.cornerRadius = effectiveH * 0.5
        pillLayer.cornerRadius = segH * 0.5
        hoverLayer.cornerRadius = segH * 0.5

        for i in 0..<specs.count {
            let rect = rects[i]
            let content = segmentContentLayers[i]
            content.bounds = CGRect(origin: .zero, size: rect.size)
            content.position = CGPoint(x: rect.midX, y: rect.midY)

            iconLayers[i].frame = CGRect(
                x: floor((rect.width - iconSize) * 0.5),
                y: floor((rect.height - iconSize) * 0.5),
                width: iconSize,
                height: iconSize
            )
        }
        CATransaction.commit()

        updateAppearanceColors()
        updatePillPosition(animated: animated)
    }

    public override func layout() {
        super.layout()
        layoutLayers(for: bounds.size, animated: false)
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        for i in 0..<iconLayers.count {
            iconLayers[i].contentsScale = scale
        }
        cachedIconScale = nil
        updateAppearanceColors()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        cachedIconThemeIsDark = nil
        updateAppearanceColors()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    public func refreshAccessibilityTheme() {
        cachedIconThemeIsDark = nil
        updateAppearanceColors()
        applyQuietOpacity(animated: false)
    }

    private func updateAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            trackLayer.backgroundColor = SuttoTheme.segmentedTrack.cgColor
            trackLayer.borderColor = SuttoTheme.hairlineSeparator.cgColor
            hoverLayer.backgroundColor = SuttoTheme.segmentedHoverFill.cgColor
            pillLayer.backgroundColor = SuttoTheme.segmentedPill.cgColor
            pillLayer.borderColor = SuttoTheme.segmentedPillBorder.cgColor
            pillLayer.shadowColor = NSColor.black.cgColor
            pillLayer.shadowOpacity = effectiveAppearance.isDarkAppearance ? 0.34 : 0.11
            CATransaction.commit()
            updateSegmentColors(animated: false)
        }
    }

    private func updateSegmentColors(animated: Bool) {
        let isDark = effectiveAppearance.isDarkAppearance
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        if cachedIconThemeIsDark == isDark && cachedIconSelectedSegment == selectedSegment && cachedIconScale == scale {
            return
        }
        cachedIconThemeIsDark = isDark
        cachedIconSelectedSegment = selectedSegment
        cachedIconScale = scale

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let activeColor = SuttoTheme.primaryInk
            let inactiveColor = SuttoTheme.secondaryInk

            CATransaction.begin()
            if animated {
                CATransaction.setAnimationDuration(0.16)
                CATransaction.setAnimationTimingFunction(SuttoTheme.easeOutTimingFunction)
            } else {
                CATransaction.setDisableActions(true)
            }

            let inactiveConfig = NSImage.SymbolConfiguration(pointSize: 13.0, weight: .regular)
            let activeConfig = NSImage.SymbolConfiguration(pointSize: 13.0, weight: .semibold)

            for i in 0..<specs.count {
                let isSelected = (i == selectedSegment)
                let color = isSelected ? activeColor : inactiveColor
                let symName = isSelected ? specs[i].activeSymbolName : specs[i].inactiveSymbolName
                let symConfig = isSelected ? activeConfig : inactiveConfig

                if let img = NSImage(systemSymbolName: symName, accessibilityDescription: specs[i].accessibilityTitle)?
                    .withSymbolConfiguration(symConfig)
                {
                    iconLayers[i].contents = tintedCGImage(from: img, color: color, scale: scale)
                }
            }
            CATransaction.commit()
        }
    }

    private func tintedCGImage(from image: NSImage, color: NSColor, scale: CGFloat) -> CGImage? {
        let px = max(16, Int(ceil(iconSize * scale)))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: px,
            pixelsHigh: px,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = NSSize(width: iconSize, height: iconSize)
        NSGraphicsContext.saveGraphicsState()
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        let drawRect: NSRect
        if image.size.width > 0 && image.size.height > 0 {
            let ratio = min(iconSize / image.size.width, iconSize / image.size.height)
            let fitW = image.size.width * ratio
            let fitH = image.size.height * ratio
            drawRect = NSRect(
                x: (iconSize - fitW) * 0.5,
                y: (iconSize - fitH) * 0.5,
                width: fitW,
                height: fitH
            )
        } else {
            drawRect = NSRect(origin: .zero, size: rep.size)
        }
        image.draw(in: drawRect)
        color.set()
        drawRect.fill(using: .sourceAtop)
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }

    private func updatePillPosition(animated: Bool) {
        guard selectedSegment < segmentRects.count else { return }
        let target = segmentRects[selectedSegment]
        let targetPos = CGPoint(x: target.midX, y: target.midY)
        let targetBounds = CGRect(origin: .zero, size: target.size)

        if animated && !SuttoTheme.shouldReduceMotion && pillLayer.bounds.width > 0 {
            let fromPos = pillLayer.presentation()?.position ?? pillLayer.position
            let fromBounds = pillLayer.presentation()?.bounds ?? pillLayer.bounds

            pillLayer.removeAnimation(forKey: "suttoPillSpringPos")
            pillLayer.removeAnimation(forKey: "suttoPillSpringBounds")

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pillLayer.bounds = targetBounds
            pillLayer.position = targetPos
            CATransaction.commit()

            let posSpring = CASpringAnimation(keyPath: "position")
            posSpring.mass = 0.82
            posSpring.stiffness = 420
            posSpring.damping = 32
            posSpring.fromValue = NSValue(point: fromPos)
            posSpring.toValue = NSValue(point: targetPos)
            posSpring.duration = posSpring.settlingDuration

            let boundsSpring = CASpringAnimation(keyPath: "bounds")
            boundsSpring.mass = 0.82
            boundsSpring.stiffness = 420
            boundsSpring.damping = 32
            boundsSpring.fromValue = NSValue(rect: fromBounds)
            boundsSpring.toValue = NSValue(rect: targetBounds)
            boundsSpring.duration = boundsSpring.settlingDuration

            pillLayer.add(posSpring, forKey: "suttoPillSpringPos")
            pillLayer.add(boundsSpring, forKey: "suttoPillSpringBounds")
        } else {
            pillLayer.removeAllAnimations()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pillLayer.bounds = targetBounds
            pillLayer.position = targetPos
            CATransaction.commit()
        }
    }

    private func updateHoverIndicator() {
        guard let idx = hoveredSegment, idx != selectedSegment, idx < segmentRects.count else {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.14)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            hoverLayer.opacity = 0
            CATransaction.commit()
            return
        }
        let target = segmentRects[idx]
        let wasHidden = hoverLayer.opacity < 0.01
        CATransaction.begin()
        if wasHidden || SuttoTheme.shouldReduceMotion {
            CATransaction.setDisableActions(true)
            hoverLayer.frame = target
            CATransaction.commit()

            CATransaction.begin()
            CATransaction.setAnimationDuration(0.14)
            CATransaction.setAnimationTimingFunction(SuttoTheme.easeOutTimingFunction)
            hoverLayer.opacity = 1
            CATransaction.commit()
        } else {
            CATransaction.setAnimationDuration(0.15)
            CATransaction.setAnimationTimingFunction(SuttoTheme.easeOutTimingFunction)
            hoverLayer.frame = target
            hoverLayer.opacity = 1
            CATransaction.commit()
        }
    }

    private func updateTooltipForHoveredSegment() {
        guard let idx = hoveredSegment,
              idx >= 0, idx < specs.count,
              idx < segmentRects.count,
              suppressedTooltipSegment != idx,
              let win = window,
              NSApp.isActive,
              (win.isKeyWindow || win.styleMask.contains(.fullScreen))
        else {
            tooltipPopover.hide(immediate: false)
            return
        }
        let spec = specs[idx]
        let shortcut = resolvedShortcutHint(forSegment: idx)
        tooltipPopover.show(
            title: spec.title,
            shortcut: shortcut,
            anchorRectProvider: { [weak self] in
                guard let self, idx < self.segmentRects.count, let currentWin = self.window else {
                    return nil
                }
                let rectInWin = self.convert(self.segmentRects[idx], to: nil)
                return currentWin.convertToScreen(rectInWin)
            },
            parentWindow: win
        )
    }

    private func applyPressScale(segment: Int?, pressed: Bool) {
        guard let idx = segment, idx < segmentContentLayers.count else { return }
        let content = segmentContentLayers[idx]
        let targetScale: CGFloat = (pressed && !SuttoTheme.shouldReduceMotion) ? 0.965 : 1.0
        CATransaction.begin()
        CATransaction.setAnimationDuration(pressed ? 0.11 : 0.16)
        CATransaction.setAnimationTimingFunction(SuttoTheme.easeOutTimingFunction)
        content.transform = CATransform3DMakeScale(targetScale, targetScale, 1.0)
        CATransaction.commit()
    }

    private func segmentIndex(at point: NSPoint) -> Int? {
        for (idx, rect) in segmentRects.enumerated() {
            if rect.insetBy(dx: -1, dy: -trackPadding).contains(point) {
                return idx
            }
        }
        return nil
    }

    public override func keyDown(with event: NSEvent) {
        tooltipPopover.hide(immediate: true)
        switch event.keyCode {
        case 123: // Left arrow
            _ = triggerSelection(max(0, selectedSegment - 1), isPointer: false)
        case 124: // Right arrow
            _ = triggerSelection(min(specs.count - 1, selectedSegment + 1), isPointer: false)
        case 49, 36: // Space or Return cycles
            _ = triggerSelection((selectedSegment + 1) % specs.count, isPointer: false)
        default:
            super.keyDown(with: event)
        }
    }

    public override func mouseEntered(with event: NSEvent) {
        isPointerInside = true
        applyQuietOpacity(animated: true)
        mouseMoved(with: event)
    }

    public override func mouseMoved(with event: NSEvent) {
        if !isPointerInside {
            isPointerInside = true
            applyQuietOpacity(animated: true)
        }
        let pt = convert(event.locationInWindow, from: nil)
        let idx = segmentIndex(at: pt)
        if idx != suppressedTooltipSegment {
            suppressedTooltipSegment = nil
        }
        if idx != hoveredSegment {
            hoveredSegment = idx
            updateHoverIndicator()
            updateTooltipForHoveredSegment()
        }
    }

    public override func mouseExited(with event: NSEvent) {
        isPointerInside = false
        hoveredSegment = nil
        suppressedTooltipSegment = nil
        updateHoverIndicator()
        tooltipPopover.hide(immediate: false)
        applyQuietOpacity(animated: true)
    }

    public override func mouseDown(with event: NSEvent) {
        tooltipPopover.hide(immediate: true)
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = segmentIndex(at: pt) else { return }
        suppressedTooltipSegment = idx
        pressedSegment = idx
        applyPressScale(segment: idx, pressed: true)
        defer {
            applyPressScale(segment: idx, pressed: false)
            pressedSegment = nil
        }

        guard let win = window else { return }
        while true {
            guard let nextEvent = win.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else { break }
            let loc = convert(nextEvent.locationInWindow, from: nil)
            let inside = segmentIndex(at: loc) == idx
            if nextEvent.type == .leftMouseDragged {
                applyPressScale(segment: idx, pressed: inside)
            } else if nextEvent.type == .leftMouseUp {
                if inside {
                    hoveredSegment = nil
                    updateHoverIndicator()
                    _ = triggerSelection(idx, isPointer: true)
                }
                break
            }
        }
    }
}
