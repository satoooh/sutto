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

/// Tactile macOS capsule mode switcher built with Emil Kowalski's interaction rules:
/// - Pointer clicks: subtle scale(0.965) press feedback + interruptible 180ms ease-out pill glide.
/// - Keyboard shortcuts (⌘R / ⇧⌘R): 0ms instant state snap (never animate high-frequency keyboard actions).
/// - Full VoiceOver radio-group accessibility and Full Keyboard Access support.
/// - Respects macOS Reduce Motion.
@MainActor
public final class SuttoModeControl: NSView {
    public struct SegmentSpec {
        let title: String
        let symbolName: String
        let accessibilityTitle: String
    }

    /// Returns true if the mode transition was accepted by the state machine.
    public var onSelectSegment: ((Int) -> Bool)?
    public private(set) var selectedSegment: Int = 0

    private let specs: [SegmentSpec]
    private var segmentWidths: [CGFloat] = []
    private var segmentRects: [NSRect] = []
    private var hoveredSegment: Int?
    private var pressedSegment: Int?

    private let trackLayer = CALayer()
    private let hoverLayer = CALayer()
    private let pillLayer = CALayer()
    private var segmentContentLayers: [CALayer] = []
    private var iconLayers: [CALayer] = []
    private var labelLayers: [CATextLayer] = []
    private var trackingArea: NSTrackingArea?
    private var accessibilityItems: [ModeSegmentAccessibilityElement] = []

    private var cachedIconThemeIsDark: Bool?
    private var cachedIconSelectedSegment: Int?

    private let trackPadding: CGFloat = 2.0
    private let preferredHeight: CGFloat = 24.0
    private let horizontalTextPadding: CGFloat = 9.0
    private let iconSize: CGFloat = 12.0
    private let iconTextGap: CGFloat = 4.5

    public init(specs: [SegmentSpec]) {
        self.specs = specs
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setupLayers()
        computeIntrinsicSegmentWidths()
        let initialSize = intrinsicContentSize
        frame = NSRect(origin: .zero, size: initialSize)
        layoutLayers(for: bounds.size, animated: false)
        accessibilityItems = (0..<specs.count).map { ModeSegmentAccessibilityElement(owner: self, index: $0) }
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var intrinsicContentSize: NSSize {
        let contentW = segmentWidths.reduce(0, +) + CGFloat(max(0, segmentWidths.count - 1))
        let totalW = contentW + trackPadding * 2
        return NSSize(width: totalW, height: preferredHeight)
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
        false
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

    fileprivate func accessibilityTitle(forSegment index: Int) -> String {
        guard index >= 0, index < specs.count else { return "" }
        return specs[index].accessibilityTitle
    }

    fileprivate func accessibilityScreenFrame(forSegment index: Int) -> NSRect {
        guard index >= 0, index < segmentRects.count, window != nil else { return .zero }
        return NSAccessibility.screenRect(fromView: self, rect: segmentRects[index])
    }

    fileprivate func activateSegmentFromAccessibility(_ index: Int) -> Bool {
        triggerSelection(index, animated: false)
    }

    public func setSelectedSegment(_ index: Int, animated: Bool) {
        guard index >= 0, index < specs.count else { return }
        let changed = (index != selectedSegment)
        selectedSegment = index
        let shouldAnimate = animated && changed && !SuttoTheme.shouldReduceMotion
        updatePillPosition(animated: shouldAnimate)
        updateSegmentColors(animated: shouldAnimate)
        if changed {
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
    }

    private func triggerSelection(_ index: Int, animated: Bool) -> Bool {
        guard index >= 0, index < specs.count else { return false }
        let accepted = onSelectSegment?(index) ?? true
        if accepted {
            setSelectedSegment(index, animated: animated)
        }
        return accepted
    }

    private func setupLayers() {
        guard let root = layer else { return }
        root.masksToBounds = false

        trackLayer.cornerRadius = 6.5
        trackLayer.cornerCurve = .continuous
        root.addSublayer(trackLayer)

        hoverLayer.cornerRadius = 5.0
        hoverLayer.cornerCurve = .continuous
        hoverLayer.opacity = 0
        root.addSublayer(hoverLayer)

        pillLayer.cornerRadius = 5.0
        pillLayer.cornerCurve = .continuous
        pillLayer.borderWidth = 0.5
        pillLayer.shadowOpacity = 0.10
        pillLayer.shadowRadius = 1.8
        pillLayer.shadowOffset = CGSize(width: 0, height: -0.5)
        root.addSublayer(pillLayer)

        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0

        for spec in specs {
            let content = CALayer()
            content.anchorPoint = CGPoint(x: 0.5, y: 0.5)

            let iconLayer = CALayer()
            iconLayer.contentsGravity = .resizeAspect
            iconLayer.contentsScale = scale
            content.addSublayer(iconLayer)

            let textLayer = CATextLayer()
            textLayer.string = spec.title
            textLayer.font = font
            textLayer.fontSize = 11.5
            textLayer.alignmentMode = .left
            textLayer.contentsScale = scale
            textLayer.isWrapped = false
            content.addSublayer(textLayer)

            root.addSublayer(content)
            segmentContentLayers.append(content)
            iconLayers.append(iconLayer)
            labelLayers.append(textLayer)
        }
    }

    private func computeIntrinsicSegmentWidths() {
        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        segmentWidths = specs.map { spec in
            let textSize = (spec.title as NSString).size(withAttributes: [.font: font])
            return max(62, ceil(horizontalTextPadding * 2 + iconSize + iconTextGap + textSize.width))
        }
    }

    private func layoutLayers(for size: NSSize, animated: Bool) {
        let effectiveH = max(18.0, size.height > 0 ? size.height : preferredHeight)
        let segH = max(14.0, effectiveH - trackPadding * 2)
        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)

        var rects: [NSRect] = []
        var cursorX = trackPadding
        for w in segmentWidths {
            rects.append(NSRect(x: cursorX, y: trackPadding, width: w, height: segH))
            cursorX += w + 1.0
        }
        segmentRects = rects

        let totalW = (rects.last?.maxX ?? size.width) + trackPadding

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.frame = NSRect(x: 0, y: 0, width: totalW, height: effectiveH)

        for i in 0..<specs.count {
            let rect = rects[i]
            let content = segmentContentLayers[i]
            content.bounds = CGRect(origin: .zero, size: rect.size)
            content.position = CGPoint(x: rect.midX, y: rect.midY)

            let textSize = (specs[i].title as NSString).size(withAttributes: [.font: font])
            let groupW = iconSize + iconTextGap + ceil(textSize.width)
            let startX = floor((rect.width - groupW) * 0.5)

            iconLayers[i].frame = CGRect(
                x: startX,
                y: floor((rect.height - iconSize) * 0.5),
                width: iconSize,
                height: iconSize
            )
            let textH = ceil(textSize.height)
            labelLayers[i].frame = CGRect(
                x: startX + iconSize + iconTextGap,
                y: floor((rect.height - textH) * 0.5) - 0.5,
                width: ceil(textSize.width) + 2,
                height: textH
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
        for i in 0..<labelLayers.count {
            labelLayers[i].contentsScale = scale
            iconLayers[i].contentsScale = scale
        }
        cachedIconThemeIsDark = nil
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

    private func updateAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            trackLayer.backgroundColor = SuttoTheme.segmentedTrack.cgColor
            hoverLayer.backgroundColor = SuttoTheme.segmentedHoverFill.cgColor
            pillLayer.backgroundColor = SuttoTheme.segmentedPill.cgColor
            pillLayer.borderColor = SuttoTheme.segmentedPillBorder.cgColor
            pillLayer.shadowColor = NSColor.black.cgColor
            pillLayer.shadowOpacity = effectiveAppearance.isDarkAppearance ? 0.30 : 0.10
            CATransaction.commit()
            updateSegmentColors(animated: false)
        }
    }

    private func updateSegmentColors(animated: Bool) {
        let isDark = effectiveAppearance.isDarkAppearance
        if cachedIconThemeIsDark == isDark && cachedIconSelectedSegment == selectedSegment {
            return
        }
        cachedIconThemeIsDark = isDark
        cachedIconSelectedSegment = selectedSegment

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

            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 11.0, weight: .medium)
            for i in 0..<specs.count {
                let isSelected = (i == selectedSegment)
                let color = isSelected ? activeColor : inactiveColor
                labelLayers[i].foregroundColor = color.cgColor
                if let img = NSImage(systemSymbolName: specs[i].symbolName, accessibilityDescription: specs[i].accessibilityTitle)?
                    .withSymbolConfiguration(symbolConfig)
                {
                    iconLayers[i].contents = tintedCGImage(from: img, color: color)
                }
            }
            CATransaction.commit()
        }
    }

    private func tintedCGImage(from image: NSImage, color: NSColor) -> CGImage? {
        let size = NSSize(width: iconSize, height: iconSize)
        let rendered = NSImage(size: size, flipped: false) { rect in
            image.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        return rendered.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private func updatePillPosition(animated: Bool) {
        guard selectedSegment < segmentRects.count else { return }
        let target = segmentRects[selectedSegment]
        CATransaction.begin()
        if animated && !SuttoTheme.shouldReduceMotion {
            CATransaction.setAnimationDuration(0.18)
            CATransaction.setAnimationTimingFunction(SuttoTheme.easeOutTimingFunction)
        } else {
            CATransaction.setDisableActions(true)
        }
        pillLayer.frame = target
        CATransaction.commit()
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
        switch event.keyCode {
        case 123: // Left arrow
            _ = triggerSelection(max(0, selectedSegment - 1), animated: false)
        case 124: // Right arrow
            _ = triggerSelection(min(specs.count - 1, selectedSegment + 1), animated: false)
        case 49, 36: // Space or Return cycles
            _ = triggerSelection((selectedSegment + 1) % specs.count, animated: false)
        default:
            super.keyDown(with: event)
        }
    }

    public override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let idx = segmentIndex(at: pt)
        if idx != hoveredSegment {
            hoveredSegment = idx
            updateHoverIndicator()
        }
    }

    public override func mouseExited(with event: NSEvent) {
        hoveredSegment = nil
        updateHoverIndicator()
    }

    public override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = segmentIndex(at: pt) else { return }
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
                    _ = triggerSelection(idx, animated: true)
                }
                break
            }
        }
    }
}
