import AppKit
import SuttoCore

private extension NSToolbarItem.Identifier {
    static let suttoModeSwitcher = NSToolbarItem.Identifier("sutto.toolbar.modeSwitcher")
    static let suttoMindMapToggle = NSToolbarItem.Identifier("sutto.toolbar.mindMapToggle")
}

private enum PipelineCommand: Sendable {
    case activate(snapshot: String, generation: UInt64, settings: ExtensionSettings, isComposingIME: Bool, forceFullRefresh: Bool)
    case enqueueDelta(EditDelta)
    case resyncSnapshot(snapshot: String, generation: UInt64)
    case setIMEComposing(Bool)
    case updateSettings(ExtensionSettings)
    case deactivate
}

private final class SuttoSplitView: NSSplitView {
    private let dividerHoverLock = NSLock()
    nonisolated(unsafe) private var _dividerHoveredSnapshot = false
    nonisolated(unsafe) private var _resolvedHairlineColor: NSColor = NSColor.separatorColor
    nonisolated(unsafe) private var _resolvedHoverColor: NSColor = NSColor.controlAccentColor.withAlphaComponent(0.55)
    private var isDividerHovered = false {
        didSet {
            dividerHoverLock.lock()
            _dividerHoveredSnapshot = isDividerHovered
            dividerHoverLock.unlock()
        }
    }
    private var dividerTrackingArea: NSTrackingArea?
    private let gripLayer = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        gripLayer.cornerRadius = 2.0
        gripLayer.cornerCurve = .continuous
        gripLayer.opacity = 0
        gripLayer.zPosition = 50
        layer?.addSublayer(gripLayer)
        refreshDividerColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func refreshDividerColors() {
        var hairline = NSColor.separatorColor
        var hover = NSColor.controlAccentColor.withAlphaComponent(0.55)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            hairline = SuttoTheme.hairlineSeparator.usingColorSpace(.sRGB) ?? SuttoTheme.hairlineSeparator
            hover = SuttoTheme.accentTint.withAlphaComponent(0.55).usingColorSpace(.sRGB) ?? SuttoTheme.accentTint.withAlphaComponent(0.55)
        }
        dividerHoverLock.lock()
        _resolvedHairlineColor = hairline
        _resolvedHoverColor = hover
        dividerHoverLock.unlock()
        needsDisplay = true
    }

    nonisolated override var dividerThickness: CGFloat { 1.0 }

    nonisolated override var dividerColor: NSColor {
        dividerHoverLock.lock()
        let color = _dividerHoveredSnapshot ? _resolvedHoverColor : _resolvedHairlineColor
        dividerHoverLock.unlock()
        return color
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = dividerTrackingArea {
            removeTrackingArea(existing)
            dividerTrackingArea = nil
        }
        let bothVisible = arrangedSubviews.count == 2
            && !arrangedSubviews[0].isHidden
            && !arrangedSubviews[1].isHidden
        guard bothVisible else {
            if isDividerHovered {
                isDividerHovered = false
                setGripVisible(false)
                needsDisplay = true
            }
            return
        }
        let divX = arrangedSubviews[0].frame.maxX
        let hitRect = NSRect(x: max(0, divX - 4), y: 0, width: 9, height: bounds.height)
        let area = NSTrackingArea(
            rect: hitRect,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        dividerTrackingArea = area
        positionGrip(atDividerX: divX)
    }

    override func mouseEntered(with event: NSEvent) {
        isDividerHovered = true
        setGripVisible(true)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isDividerHovered = false
        setGripVisible(false)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let bothVisible = arrangedSubviews.count == 2
            && !arrangedSubviews[0].isHidden
            && !arrangedSubviews[1].isHidden
        if event.clickCount == 2, bothVisible {
            let pt = convert(event.locationInWindow, from: nil)
            let divX = arrangedSubviews[0].frame.maxX
            if abs(pt.x - divX) <= 6 {
                let half = floor(bounds.width * 0.5)
                if half > 100 {
                    setPosition(half, ofDividerAt: 0)
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
                    updateTrackingAreas()
                    return
                }
            }
        }
        super.mouseDown(with: event)
        updateTrackingAreas()
    }

    private func positionGrip(atDividerX divX: CGFloat) {
        let gripW: CGFloat = 4.0
        let gripH: CGFloat = 32.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gripLayer.frame = CGRect(
            x: divX + 0.5 - gripW * 0.5,
            y: floor((bounds.height - gripH) * 0.5),
            width: gripW,
            height: gripH
        )
        effectiveAppearance.performAsCurrentDrawingAppearance {
            gripLayer.backgroundColor = SuttoTheme.accentTint.withAlphaComponent(0.85).cgColor
        }
        CATransaction.commit()
    }

    private func setGripVisible(_ visible: Bool) {
        if arrangedSubviews.count == 2 {
            positionGrip(atDividerX: arrangedSubviews[0].frame.maxX)
        }
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = gripLayer.presentation()?.opacity ?? gripLayer.opacity
        anim.toValue = Float(visible ? 0.9 : 0.0)
        anim.duration = visible ? 0.15 : 0.12
        anim.timingFunction = SuttoTheme.easeOutTimingFunction
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gripLayer.opacity = visible ? 0.9 : 0.0
        CATransaction.commit()
        gripLayer.add(anim, forKey: "suttoGripFade")
    }
}

private final class DropHighlightOverlayView: NSView {
    private let pillEffectView = NSVisualEffectView()
    private let iconView = NSImageView()
    private let labelField = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 2
        layer?.opacity = 0

        pillEffectView.material = .hudWindow
        pillEffectView.blendingMode = .withinWindow
        pillEffectView.state = .active
        pillEffectView.wantsLayer = true
        pillEffectView.layer?.cornerRadius = 17
        pillEffectView.layer?.cornerCurve = .continuous
        pillEffectView.layer?.borderWidth = 1
        pillEffectView.layer?.masksToBounds = true
        pillEffectView.translatesAutoresizingMaskIntoConstraints = false

        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        iconView.contentTintColor = SuttoTheme.accentTint
        iconView.translatesAutoresizingMaskIntoConstraints = false

        labelField.font = .systemFont(ofSize: 13, weight: .medium)
        labelField.textColor = .labelColor
        labelField.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [iconView, labelField])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        pillEffectView.addSubview(stack)
        addSubview(pillEffectView)

        NSLayoutConstraint.activate([
            pillEffectView.centerXAnchor.constraint(equalTo: centerXAnchor),
            pillEffectView.topAnchor.constraint(equalTo: topAnchor, constant: 48),
            pillEffectView.heightAnchor.constraint(equalToConstant: 34),
            stack.leadingAnchor.constraint(equalTo: pillEffectView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: pillEffectView.trailingAnchor, constant: -14),
            stack.centerYAnchor.constraint(equalTo: pillEffectView.centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateIntent(_ intent: EditorDropIntent) {
        let symbolName: String
        let text: String
        switch intent {
        case .openDocuments(let count):
            symbolName = "doc.text"
            text = count == 1
                ? L10n.tr("drop.openFile", fallback: "Open File")
                : L10n.format("drop.openFiles", fallback: "Open %d Files", count)
        case .insertImages(let count):
            symbolName = "photo"
            text = count == 1
                ? L10n.tr("drop.insertImage", fallback: "Insert Image")
                : L10n.format("drop.insertImages", fallback: "Insert %d Images", count)
        case .insertVideos(let count):
            symbolName = "film"
            text = count == 1
                ? L10n.tr("drop.attachVideo", fallback: "Attach Video")
                : L10n.format("drop.attachVideos", fallback: "Attach %d Videos", count)
        case .insertMedia(let count):
            symbolName = "photo.on.rectangle.angled"
            text = L10n.format("drop.insertMedia", fallback: "Insert %d Media Items", count)
        case .insertMediaAndOpenDocuments(let mediaCount, let docCount):
            symbolName = "photo.on.rectangle.angled"
            text = L10n.format(
                "drop.insertMediaAndOpenFiles",
                fallback: "Insert %d Media, Open %d Files",
                mediaCount,
                docCount
            )
        }
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        labelField.stringValue = text
    }

    func updateAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = SuttoTheme.accentTint.withAlphaComponent(0.65).cgColor
            layer?.backgroundColor = SuttoTheme.accentTint.withAlphaComponent(0.05).cgColor
            pillEffectView.layer?.borderColor = SuttoTheme.hairlineSeparator.cgColor
        }
        iconView.contentTintColor = SuttoTheme.accentTint
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

@MainActor
private final class SuttoMindMapToggleButton: NSView {
    var onToggle: (() -> Void)?
    private(set) var isSelected = false

    private let trackLayer = CALayer()
    private let hoverLayer = CALayer()
    private let iconLayer = CALayer()
    private var trackingArea: NSTrackingArea?
    private let tooltipPopover = SuttoTooltipPopover()
    private var isHovered = false
    private var isPressed = false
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
        applyQuietOpacity(animated: animated)
    }

    func dismissTooltipImmediately() {
        tooltipPopover.hide(immediate: true)
    }

    func refreshAccessibilityTheme() {
        cachedDark = nil
        updateAppearanceColors(animated: false)
        applyQuietOpacity(animated: false)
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
        if ok { applyQuietOpacity(animated: true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { applyQuietOpacity(animated: true) }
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
        applyQuietOpacity(animated: true)
        updateHoverLayer()
        showTooltipIfAllowed()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        suppressedTooltip = false
        updateHoverLayer()
        tooltipPopover.hide(immediate: false)
        applyQuietOpacity(animated: true)
    }

    override func mouseDown(with event: NSEvent) {
        tooltipPopover.hide(immediate: true)
        suppressedTooltip = true
        isPressed = true
        applyPressScale(true)
        defer {
            isPressed = false
            applyPressScale(false)
        }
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

    private func applyQuietOpacity(animated: Bool) {
        let shouldDim = isWritingQuiet && !isHovered && (window?.firstResponder !== self)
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
                let cfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: isSelected ? .semibold : .regular)
                let sym = NSImage(systemSymbolName: "flowchart", accessibilityDescription: nil)
                    ?? NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: nil)
                if let img = sym?.withSymbolConfiguration(cfg) {
                    let tint = isSelected ? SuttoTheme.accentTint : SuttoTheme.secondaryInk
                    iconLayer.contents = renderTintedIcon(img, color: tint, scale: scale)
                }
            }
        }
    }

    private func renderTintedIcon(_ image: NSImage, color: NSColor, scale: CGFloat) -> CGImage? {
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
        ) else { return nil }
        rep.size = NSSize(width: iconSize, height: iconSize)
        NSGraphicsContext.saveGraphicsState()
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        let ratio = min(iconSize / max(1, image.size.width), iconSize / max(1, image.size.height))
        let w = image.size.width * ratio
        let h = image.size.height * ratio
        let rect = NSRect(x: (iconSize - w) * 0.5, y: (iconSize - h) * 0.5, width: w, height: h)
        image.draw(in: rect)
        color.set()
        rect.fill(using: .sourceAtop)
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }
}

@MainActor
public final class SuttoWindowController: NSWindowController, NSTextViewDelegate, NSWindowDelegate, NSToolbarDelegate, NSSplitViewDelegate, NSMenuItemValidation {
    public let textView: SuttoTextView
    public let markdownPreview: MarkdownPreviewController

    private let splitView: SuttoSplitView
    private let editorScrollView: NSScrollView
    private let previewHostView: NSView
    private var plainTextReadView: PlainTextReadView?
    private let modeControl: SuttoModeControl
    private let mindMapButton = SuttoMindMapToggleButton()
    private let meltingHeaderView: SuttoMeltingHeaderView
    private var readOnlyBannerView: SuttoReadOnlyBannerView?
    private let zoomPillView: SuttoZoomPillView
    private let previewFindBar: SuttoPreviewFindBar
    private let outlineOverlayView: SuttoOutlineOverlayView
    private var goToLineOverlayView: SuttoGoToLineOverlayView?
    private let dropOverlayView: DropHighlightOverlayView
    private let exportController = SuttoExportController()
    private var previewScrollOffsetY: CGFloat = 0

    private let pipeline: PreviewPipeline
    private let commandContinuation: AsyncStream<PipelineCommand>.Continuation
    private var commandConsumerTask: Task<Void, Never>?

    private var modeStateMachine = DisplayModeStateMachine()
    private var scrollSyncState = ScrollSyncState()
    private var previewInterpretation: PreviewInterpretation
    private var previewPresentation: PreviewPresentation = .document
    private var userOverrodePreviewInterpretation = false
    private var documentGeneration: UInt64 = 1
    private var lastSentMindMapGeneration: UInt64 = 0
    private var lastSentMindMapTitle: String = ""

    private var savedSelectedRanges: [NSValue] = [NSValue(range: NSRange(location: 0, length: 0))]
    private var savedSelectionAffinity: NSSelectionAffinity = .downstream
    private var lastEditorScrollOriginY: CGFloat = 0
    private var isProgrammaticEditorLoad = false
    private var isComposingIME = false
    private var plainTextNeedsResyncAfterIME = false
    private var pendingGoToLineAfterIME = false
    private var pendingFragmentJump: String?
    private var currentSettings: ExtensionSettings
    private let preferencesStore = AppPreferencesStore()
    private var allowedDroppedMediaURLs: Set<URL> = []
    private let observerBag = ObserverBag()

    public init(document: SuttoDocument) {
        let contentRect = NSRect(x: 0, y: 0, width: 920, height: 680)
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 520, height: 360)
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unifiedCompact
        window.backgroundColor = SuttoTheme.canvasBackground
        window.isRestorable = false
        window.center()

        let splitView = SuttoSplitView(frame: contentRect)
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.autoresizingMask = [.width, .height]
        splitView.wantsLayer = true

        let editorScrollView = NSScrollView(frame: contentRect)
        editorScrollView.hasVerticalScroller = true
        editorScrollView.hasHorizontalScroller = false
        editorScrollView.autohidesScrollers = true
        editorScrollView.scrollerStyle = .overlay
        editorScrollView.automaticallyAdjustsContentInsets = false
        editorScrollView.borderType = .noBorder
        editorScrollView.autoresizingMask = [.width, .height]
        editorScrollView.drawsBackground = true
        editorScrollView.backgroundColor = SuttoTheme.canvasBackground
        editorScrollView.contentView.postsBoundsChangedNotifications = true

        let textView = SuttoTextView.makeTextKit2Editor(frame: contentRect)
        editorScrollView.documentView = textView

        let previewHostView = NSView(frame: contentRect)
        previewHostView.autoresizingMask = [.width, .height]
        previewHostView.wantsLayer = true

        splitView.addArrangedSubview(editorScrollView)
        splitView.addArrangedSubview(previewHostView)
        previewHostView.isHidden = true

        let rootContainer = NSView(frame: contentRect)
        rootContainer.autoresizingMask = [.width, .height]
        splitView.frame = rootContainer.bounds
        rootContainer.addSubview(splitView)

        let meltingHeaderView = SuttoMeltingHeaderView(frame: NSRect(x: 0, y: contentRect.height - 40, width: contentRect.width, height: 40))
        rootContainer.addSubview(meltingHeaderView)

        let zoomPillView = SuttoZoomPillView(frame: NSRect(x: (contentRect.width - 440) * 0.5, y: contentRect.height - 84, width: 440, height: 36))
        zoomPillView.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin]
        rootContainer.addSubview(zoomPillView)

        let previewFindBar = SuttoPreviewFindBar(frame: NSRect(x: contentRect.width - 328, y: contentRect.height - 82, width: 312, height: 36))
        previewFindBar.autoresizingMask = [.minXMargin, .minYMargin]
        rootContainer.addSubview(previewFindBar)

        let outlineOverlayView = SuttoOutlineOverlayView(frame: contentRect)
        rootContainer.addSubview(outlineOverlayView)

        let dropOverlayView = DropHighlightOverlayView(frame: contentRect.insetBy(dx: 8, dy: 8))
        rootContainer.addSubview(dropOverlayView)

        window.contentView = rootContainer

        let modeControl = SuttoModeControl(specs: [
            .init(
                title: L10n.tr("toolbar.mode.edit", fallback: "Edit"),
                inactiveSymbolName: "square.and.pencil",
                activeSymbolName: "square.and.pencil",
                shortcutHint: "⌘R",
                accessibilityTitle: L10n.tr("toolbar.mode.edit", fallback: "Edit")
            ),
            .init(
                title: L10n.tr("toolbar.mode.split", fallback: "Split"),
                inactiveSymbolName: "rectangle.split.2x1",
                activeSymbolName: "rectangle.split.2x1",
                shortcutHint: "⇧⌘R",
                accessibilityTitle: L10n.tr("toolbar.mode.split", fallback: "Split")
            ),
            .init(
                title: L10n.tr("toolbar.mode.preview", fallback: "Preview"),
                inactiveSymbolName: "eye",
                activeSymbolName: "eye",
                shortcutHint: "⌘R",
                accessibilityTitle: L10n.tr("toolbar.mode.preview", fallback: "Preview")
            )
        ])

        let pipeline = PreviewPipeline(documentID: document.documentID)
        let (stream, continuation) = AsyncStream<PipelineCommand>.makeStream()

        self.splitView = splitView
        self.editorScrollView = editorScrollView
        self.textView = textView
        self.previewHostView = previewHostView
        self.modeControl = modeControl
        self.meltingHeaderView = meltingHeaderView
        self.zoomPillView = zoomPillView
        self.previewFindBar = previewFindBar
        self.outlineOverlayView = outlineOverlayView
        self.dropOverlayView = dropOverlayView
        self.markdownPreview = MarkdownPreviewController(documentID: document.documentID)
        self.pipeline = pipeline
        self.commandContinuation = continuation
        self.previewInterpretation = document.documentFormat.defaultPreviewInterpretation
        self.currentSettings = ExtensionSettingsStore().load()

        super.init(window: window)

        window.delegate = self
        splitView.delegate = self
        modeControl.onSelectSegment = { [weak self] index, isPointer in
            self?.modeSegmentChanged(index, isPointer: isPointer) ?? false
        }
        modeControl.shortcutHintProvider = { [weak self] index in
            guard let self else { return nil }
            switch (self.modeStateMachine.mode, index) {
            case (.editor, 1), (.preview, 1):
                return "⇧⌘R"
            case (.editor, 2):
                return "⌘R"
            case (.preview, 0):
                return "⌘R"
            case (.split(let prev), 0):
                return prev == .editor ? "⇧⌘R" : nil
            case (.split, 2):
                return "⌘R"
            default:
                return nil
            }
        }

        let toolbar = NSToolbar(identifier: "SuttoMinimalToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.showsBaselineSeparator = false
        window.toolbar = toolbar
        mindMapButton.onToggle = { [weak self] in
            self?.toggleMindMapView(nil)
        }
        syncMindMapToolbarVisibility()
        updateHeaderChromeGeometry()

        textView.delegate = self
        textView.onCompositionEnded = { [weak self] in
            guard let self else { return }
            self.isComposingIME = false
            self.flushPlainTextAfterIMEIfNeeded()
            (self.document as? SuttoDocument)?.handleIMECompositionEnded()
            if self.modeStateMachine.commitIMEComposition() {
                self.applyDisplayModeTransition()
            }
            if self.pendingGoToLineAfterIME {
                self.pendingGoToLineAfterIME = false
                self.showGoToLine(nil)
            }
            if let fragment = self.pendingFragmentJump, !self.modeStateMachine.mode.showsPreview || !self.markdownPreview.renderedBlocks.isEmpty {
                self.pendingFragmentJump = nil
                self.jumpToHeadingFragment(fragment)
            }
        }
        textView.onIMEStateChanged = { [weak self] composing in
            guard let self else { return }
            self.isComposingIME = composing
            if !composing {
                self.flushPlainTextAfterIMEIfNeeded()
            }
            self.commandContinuation.yield(.setIMEComposing(composing))
        }
        textView.onZoomChanged = { [weak self] fontSize in
            guard let self else { return }
            self.markdownPreview.updateZoom(scale: self.textView.zoomScale)
            if let plain = self.plainTextReadView, !plain.isHidden {
                if self.isComposingIME || self.textView.hasMarkedText() {
                    self.plainTextNeedsResyncAfterIME = true
                } else {
                    plain.setText(self.editorText, fontSize: fontSize)
                }
            }
        }
        textView.onDropIntentChanged = { [weak self] intent in
            self?.setDropIntent(intent)
        }
        textView.onMediaDropped = { [weak self] urls, dropIndex in
            self?.handleMediaDropped(urls, insertionIndex: dropIndex)
        }
        textView.onClipboardImagePasted = { [weak self] pngData, replacementRange in
            self?.handleClipboardImagePasted(pngData, replacementRange: replacementRange)
        }
        textView.onFilesDropped = { urls in
            for url in urls {
                NSDocumentController.shared.openDocument(
                    withContentsOf: url,
                    display: true
                ) { _, _, error in
                    if let error {
                        Task { @MainActor in
                            NSApp.presentError(error)
                        }
                    }
                }
            }
        }

        markdownPreview.onUserManualScroll = { [weak self] _ in
            self?.scrollSyncState.userScrolledPreviewManually()
        }
        markdownPreview.onScrollOffsetChanged = { [weak self] scrollY in
            guard let self else { return }
            self.previewScrollOffsetY = scrollY
            self.updateMeltingHeaderOpacity()
        }
        markdownPreview.onToggleTask = { [weak self] generation, blockIndex, blockHash, relUTF16, checked in
            self?.handlePreviewTaskToggle(
                generation: generation,
                blockIndex: blockIndex,
                blockHash: blockHash,
                relUTF16: relUTF16,
                checked: checked
            )
        }
        markdownPreview.onJumpToBlock = { [weak self] generation, blockIndex in
            self?.jumpFromPreviewToBlock(generation: generation, blockIndex: blockIndex)
        }
        markdownPreview.onJumpToLine = { [weak self] lineStart, utf16Start in
            self?.jumpFromPreviewToLine(lineStart: lineStart, utf16Start: utf16Start)
        }
        markdownPreview.onFindCountUpdated = { [weak self] cur, total, capped in
            self?.previewFindBar.updateMatchCount(current: cur, total: total, capped: capped)
        }
        markdownPreview.onOpenRelativeMarkdown = { [weak self] resolved in
            self?.openRelativeMarkdownLink(resolved)
        }

        outlineOverlayView.onSelectHeading = { [weak self] heading in
            self?.jumpToOutlineHeading(heading)
        }
        outlineOverlayView.onDismiss = { [weak self] in
            guard let self else { return }
            if self.modeStateMachine.mode.showsEditor {
                self.window?.makeFirstResponder(self.textView)
            }
        }

        previewFindBar.onQueryChanged = { [weak self] query in
            guard let self else { return }
            self.markdownPreview.findInPreview(query: query) { [weak self] cur, total, capped in
                self?.previewFindBar.updateMatchCount(current: cur, total: total, capped: capped)
            }
        }
        previewFindBar.onFindNext = { [weak self] in
            guard let self else { return }
            self.markdownPreview.stepFindInPreview(delta: 1) { [weak self] cur, total, capped in
                self?.previewFindBar.updateMatchCount(current: cur, total: total, capped: capped)
            }
        }
        previewFindBar.onFindPrevious = { [weak self] in
            guard let self else { return }
            self.markdownPreview.stepFindInPreview(delta: -1) { [weak self] cur, total, capped in
                self?.previewFindBar.updateMatchCount(current: cur, total: total, capped: capped)
            }
        }
        previewFindBar.onDismiss = { [weak self] in
            self?.markdownPreview.clearFindInPreview()
            self?.updateHeaderChromeGeometry()
        }

        commandConsumerTask = Task { [weak self] in
            await pipeline.setOutputHandler { [weak self] output in
                Task { @MainActor [weak self] in
                    self?.handlePipelineOutput(output)
                }
            }
            for await cmd in stream {
                switch cmd {
                case .activate(let snapshot, let generation, let settings, let isComposing, let forceFull):
                    await pipeline.activate(
                        snapshot: snapshot,
                        generation: generation,
                        settings: settings,
                        isComposingIME: isComposing,
                        forceFullRefresh: forceFull
                    )
                case .enqueueDelta(let delta):
                    let ok = await pipeline.enqueueDelta(delta)
                    if !ok {
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            self.commandContinuation.yield(
                                .resyncSnapshot(snapshot: self.editorText, generation: self.documentGeneration)
                            )
                        }
                    }
                case .resyncSnapshot(let snapshot, let generation):
                    await pipeline.resyncSnapshot(snapshot, generation: generation)
                case .setIMEComposing(let composing):
                    await pipeline.setIMEComposing(composing)
                case .updateSettings(let settings):
                    await pipeline.updateSettings(settings)
                case .deactivate:
                    await pipeline.deactivate()
                }
            }
        }

        observerBag.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: editorScrollView.contentView
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleEditorScrolled()
            }
        }

        observerBag.addObserver(
            forName: AppDelegate.extensionSettingsDidChangeNotification
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reloadExtensionSettings()
            }
        }

        observerBag.addObserver(
            forName: AppDelegate.appPreferencesDidChangeNotification
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.syncPreviewMediaContext()
                self.syncEditorMarkdownBehavior()
                let appearance = self.window?.effectiveAppearance ?? NSApp.effectiveAppearance
                self.markdownPreview.updateAppearance(
                    isDark: self.isWindowDarkMode,
                    accentHex: SuttoTheme.accentHexCSS(for: appearance)
                )
                self.updateSurfaceColorsForAppearance()
            }
        }

        observerBag.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            center: NSWorkspace.shared.notificationCenter
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateSurfaceColorsForAppearance()
            }
        }

        observerBag.addObserver(
            forName: NSColor.systemColorsDidChangeNotification
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let appearance = self.window?.effectiveAppearance ?? NSApp.effectiveAppearance
                self.markdownPreview.updateAppearance(
                    isDark: self.isWindowDarkMode,
                    accentHex: SuttoTheme.accentHexCSS(for: appearance)
                )
                self.updateSurfaceColorsForAppearance()
            }
        }

        observerBag.store(window.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let appearance = self.window?.effectiveAppearance ?? NSApp.effectiveAppearance
                self.markdownPreview.updateAppearance(
                    isDark: self.isWindowDarkMode,
                    accentHex: SuttoTheme.accentHexCSS(for: appearance)
                )
                self.updateSurfaceColorsForAppearance()
            }
        })
        observerBag.store(window.observe(\.contentLayoutRect, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.updateHeaderChromeGeometry()
            }
        })
        syncPreviewMediaContext()
        syncEditorMarkdownBehavior()
        updateSurfaceColorsForAppearance()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public var currentDisplayMode: DisplayMode {
        modeStateMachine.mode
    }

    public var editorText: String {
        textView.string
    }

    public var plainTextPreviewText: String? {
        plainTextReadView?.textView.string
    }

    public var isWindowDarkMode: Bool {
        guard let appearance = window?.effectiveAppearance ?? NSApp.effectiveAppearance as NSAppearance? else {
            return false
        }
        return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    public func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        (document as? NSDocument)?.undoManager
    }

    public func windowDidResize(_ notification: Notification) {
        updateHeaderChromeGeometry()
    }

    public func windowDidResignKey(_ notification: Notification) {
        modeControl.dismissTooltipImmediately()
        mindMapButton.dismissTooltipImmediately()
    }

    public func windowWillClose(_ notification: Notification) {
        modeControl.dismissTooltipImmediately()
        mindMapButton.dismissTooltipImmediately()
        zoomPillView.hideImmediately()
        previewFindBar.dismiss(notify: false)
        outlineOverlayView.dismiss(notify: false)
        goToLineOverlayView?.dismiss(restoreFocus: false)
        textView.onEditDelta = nil
        allowedDroppedMediaURLs.removeAll()
        observerBag.invalidateAll()
        markdownPreview.cleanupOnClose()
        commandContinuation.yield(.deactivate)
        commandContinuation.finish()
        commandConsumerTask?.cancel()
    }

    public func loadInitialText(_ text: String) {
        isProgrammaticEditorLoad = true
        textView.setPlainStringPreservingAttributes(text)
        let zeroRange = [NSValue(range: NSRange(location: 0, length: 0))]
        textView.setSelectedRanges(zeroRange, affinity: .downstream, stillSelecting: false)
        savedSelectedRanges = zeroRange
        savedSelectionAffinity = .downstream
        isProgrammaticEditorLoad = false

        if let doc = document as? SuttoDocument, !userOverrodePreviewInterpretation {
            previewInterpretation = doc.documentFormat.defaultPreviewInterpretation
        }
        syncPreviewMediaContext()
        syncEditorMarkdownBehavior()
        syncMindMapToolbarVisibility()
        documentGeneration &+= 1

        if modeStateMachine.mode.showsPreview {
            refreshActivePreview(forceFullRefresh: true)
        }
    }

    public func applyExternalCleanReload(_ text: String) {
        let savedOrigin = editorScrollView.contentView.bounds.origin
        let priorRanges = textView.selectedRanges
        let priorAffinity = textView.selectionAffinity

        isProgrammaticEditorLoad = true
        textView.setPlainStringPreservingAttributes(text)
        let ns = textView.string as NSString
        let maxLen = ns.length
        var snapped: [NSRange] = []
        for val in priorRanges {
            let r = val.rangeValue
            var loc = max(0, min(r.location, maxLen))
            var end = max(loc, min(r.location + r.length, maxLen))
            if loc < maxLen {
                let seq = ns.rangeOfComposedCharacterSequence(at: loc)
                if loc > seq.location {
                    loc = seq.location
                }
            }
            if end > loc && end < maxLen {
                let seq = ns.rangeOfComposedCharacterSequence(at: end)
                if end > seq.location {
                    end = min(maxLen, seq.location + seq.length)
                }
            }
            let candidate = NSRange(location: loc, length: max(0, end - loc))
            if let last = snapped.last {
                let lastEnd = last.location + last.length
                if candidate.location <= lastEnd {
                    let mergedEnd = max(lastEnd, candidate.location + candidate.length)
                    snapped[snapped.count - 1] = NSRange(location: last.location, length: mergedEnd - last.location)
                    continue
                }
            }
            snapped.append(candidate)
        }
        let clampedValues = snapped.map { NSValue(range: $0) }
        if !clampedValues.isEmpty {
            textView.setSelectedRanges(clampedValues, affinity: priorAffinity, stillSelecting: false)
            savedSelectedRanges = clampedValues
            savedSelectionAffinity = priorAffinity
        }
        editorScrollView.contentView.scroll(to: savedOrigin)
        editorScrollView.reflectScrolledClipView(editorScrollView.contentView)
        isProgrammaticEditorLoad = false

        documentGeneration &+= 1
        if modeStateMachine.mode.showsPreview {
            if previewInterpretation == .markdown && markdownPreview.lastAppliedGeneration != 0 {
                commandContinuation.yield(.resyncSnapshot(snapshot: editorText, generation: documentGeneration))
            } else {
                refreshActivePreview(forceFullRefresh: true)
            }
        }
    }

    public func documentFormatDidUpdate(_ format: DocumentFileFormat) {
        syncPreviewMediaContext()
        syncEditorMarkdownBehavior()
        syncMindMapToolbarVisibility()
        guard !userOverrodePreviewInterpretation else { return }
        let next = format.defaultPreviewInterpretation
        guard next != previewInterpretation else { return }
        previewInterpretation = next
        if next == .plainText && previewPresentation == .mindmap {
            previewPresentation = .document
            mindMapButton.setSelected(false, animated: false)
            markdownPreview.setMindMapMode(active: false, treeJSON: nil)
        }
        syncEditorMarkdownBehavior()
        syncMindMapToolbarVisibility()
        if modeStateMachine.mode.showsPreview {
            refreshActivePreview(forceFullRefresh: true)
        }
    }

    private func syncEditorMarkdownBehavior() {
        let isMarkdownPreview = (previewInterpretation == .markdown)
        let isMarkdownFormat = (document as? SuttoDocument)?.documentFormat != .plainText
        let prefs = preferencesStore.load()
        textView.isMarkdownSyntaxHighlightingEnabled = isMarkdownPreview && prefs.syntaxHighlightingEnabled
        textView.isSmartMarkdownEditingEnabled = isMarkdownFormat
        textView.editorFontStyle = prefs.editorFontStyle
        textView.editorLineWidth = prefs.editorLineWidth
        textView.tabWidth = prefs.tabWidth
        textView.wrapLinesEnabled = prefs.wrapLinesEnabled
        markdownPreview.updateColumnWidth(maxPx: prefs.editorLineWidth.previewColumnMaxPx)
    }

    private func ensureReadOnlyBannerView() -> SuttoReadOnlyBannerView? {
        if let existing = readOnlyBannerView {
            return existing
        }
        guard let root = window?.contentView else { return nil }
        let titleH = currentTitlebarHeight
        let banner = SuttoReadOnlyBannerView(frame: NSRect(
            x: 0,
            y: root.bounds.height - titleH - SuttoReadOnlyBannerView.barHeight,
            width: root.bounds.width,
            height: SuttoReadOnlyBannerView.barHeight
        ))
        banner.onSelectEncoding = { [weak self] encoding in
            (self?.document as? SuttoDocument)?.switchReadOnlyEncoding(to: encoding)
        }
        banner.onSaveUTF8Copy = { [weak self] in
            (self?.document as? SuttoDocument)?.saveUTF8Copy(nil)
        }
        root.addSubview(banner, positioned: .above, relativeTo: meltingHeaderView)
        readOnlyBannerView = banner
        return banner
    }

    private func ensureGoToLineOverlayView() -> SuttoGoToLineOverlayView? {
        if let existing = goToLineOverlayView {
            return existing
        }
        guard let root = window?.contentView else { return nil }
        let overlay = SuttoGoToLineOverlayView(frame: root.bounds)
        overlay.onJumpToLine = { [weak self] zeroBasedLine in
            self?.jumpToSourceLineFromOverlay(zeroBasedLine)
        }
        overlay.onDismissFallbackFocus = { [weak self] in
            guard let self else { return }
            if self.modeStateMachine.mode.showsEditor {
                self.window?.makeFirstResponder(self.textView)
            }
        }
        root.addSubview(overlay, positioned: .above, relativeTo: outlineOverlayView)
        goToLineOverlayView = overlay
        return overlay
    }

    public func applyReadOnlyEncodingState(_ encoding: FallbackTextEncoding?) {
        let isReadOnly = (encoding != nil)
        textView.isEditable = !isReadOnly
        markdownPreview.setReadOnly(isReadOnly)
        if let encoding {
            ensureReadOnlyBannerView()?.configure(encoding: encoding)
        } else {
            readOnlyBannerView?.configure(encoding: nil)
        }
        updateHeaderChromeGeometry()
    }

    @IBAction public func toggleWrapLines(_ sender: Any?) {
        var prefs = preferencesStore.load()
        prefs.wrapLinesEnabled.toggle()
        preferencesStore.save(prefs)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
    }

    public func syncPreviewMediaContext() {
        let docDir = (document as? SuttoDocument)?.fileURL?.deletingLastPathComponent()
        let remoteEnabled = preferencesStore.load().loadRemoteMediaEnabled
        markdownPreview.updateMediaContext(
            documentDirectory: docDir,
            allowedDroppedURLs: allowedDroppedMediaURLs,
            loadRemoteMediaEnabled: remoteEnabled
        )
    }

    public func handleMediaDropped(_ urls: [URL], insertionIndex: Int? = nil) {
        guard !urls.isEmpty else { return }
        for url in urls {
            let canonical = url.resolvingSymlinksInPath().standardizedFileURL
            allowedDroppedMediaURLs.insert(canonical)
        }
        let docURL = (document as? SuttoDocument)?.fileURL
        let snippet = MediaAttachmentPolicy.markdownSnippet(for: urls, relativeTo: docURL)
        guard !snippet.isEmpty else { return }

        syncPreviewMediaContext()

        let currentNS = textView.string as NSString
        let targetIndex = min(insertionIndex ?? textView.selectedRange().location, currentNS.length)
        var wrapped = snippet
        if targetIndex > 0 && currentNS.character(at: targetIndex - 1) != 0x0A {
            wrapped = "\n" + wrapped
        }
        if targetIndex < currentNS.length && currentNS.character(at: targetIndex) != 0x0A {
            wrapped += "\n"
        }
        textView.insertText(wrapped, replacementRange: NSRange(location: targetIndex, length: 0))
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }

    public func handleClipboardImagePasted(_ pngData: Data, replacementRange: NSRange? = nil) {
        let docURL = (document as? SuttoDocument)?.fileURL
        do {
            let result = try ClipboardImagePolicy.savePNGData(pngData, forDocumentURL: docURL)
            let canonical = result.savedURL.resolvingSymlinksInPath().standardizedFileURL
            allowedDroppedMediaURLs.insert(canonical)
            syncPreviewMediaContext()

            let currentNS = textView.string as NSString
            let rawRange = replacementRange ?? textView.selectedRange()
            let safeLoc = max(0, min(rawRange.location, currentNS.length))
            let safeLen = max(0, min(rawRange.length, currentNS.length - safeLoc))
            let targetRange = NSRange(location: safeLoc, length: safeLen)
            let targetEnd = safeLoc + safeLen

            var wrapped = result.markdownSnippet
            if safeLoc > 0 && currentNS.character(at: safeLoc - 1) != 0x0A {
                wrapped = "\n" + wrapped
            }
            if targetEnd < currentNS.length && currentNS.character(at: targetEnd) != 0x0A {
                wrapped += "\n"
            }
            textView.breakUndoCoalescing()
            textView.insertText(wrapped, replacementRange: targetRange)
            textView.breakUndoCoalescing()
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        } catch {
            NSApp.presentError(error)
        }
    }

    public func applyMigratedUntitledImages(updatedText: String, migratedURLs: [URL]) {
        for url in migratedURLs {
            allowedDroppedMediaURLs.insert(url.resolvingSymlinksInPath().standardizedFileURL)
        }
        let savedOrigin = editorScrollView.contentView.bounds.origin
        let priorRanges = textView.selectedRanges
        let priorAffinity = textView.selectionAffinity

        isProgrammaticEditorLoad = true
        textView.setPlainStringPreservingAttributes(updatedText)
        let maxLen = (textView.string as NSString).length
        let clamped: [NSValue] = priorRanges.map { val in
            let r = val.rangeValue
            let loc = min(r.location, maxLen)
            let len = min(r.length, maxLen - loc)
            return NSValue(range: NSRange(location: loc, length: len))
        }
        if !clamped.isEmpty {
            textView.setSelectedRanges(clamped, affinity: priorAffinity, stillSelecting: false)
        }
        editorScrollView.contentView.scroll(to: savedOrigin)
        editorScrollView.reflectScrolledClipView(editorScrollView.contentView)
        isProgrammaticEditorLoad = false

        documentGeneration &+= 1
        syncPreviewMediaContext()
        if modeStateMachine.mode.showsPreview {
            refreshActivePreview(forceFullRefresh: true)
        }
    }

    private func makeExportSnapshot() -> SuttoExportController.ExportSnapshot {
        let doc = document as? SuttoDocument
        let title = doc?.displayName ?? L10n.tr("doc.untitled", fallback: "Untitled")
        let isMarkdown = (previewInterpretation == .markdown)
        // Use the live WKWebView ONLY when preview is actively showing the exact current generation & settings
        let canUseLivePreview = modeStateMachine.mode.showsPreview
            && isMarkdown
            && markdownPreview.isWebViewReady
            && markdownPreview.lastAppliedGeneration == documentGeneration
            && markdownPreview.lastAppliedSettings == currentSettings
        return SuttoExportController.ExportSnapshot(
            title: title,
            markdown: editorText,
            isMarkdown: isMarkdown,
            fontSize: textView.currentFontSize,
            settings: currentSettings,
            livePreviewWebView: canUseLivePreview ? markdownPreview.webView : nil,
            livePreviewGeneration: canUseLivePreview ? documentGeneration : nil,
            documentDirectory: doc?.fileURL?.deletingLastPathComponent(),
            allowedDroppedURLs: allowedDroppedMediaURLs,
            previewPresentation: previewPresentation,
            documentTitle: currentMindMapFallbackTitle()
        )
    }

    public func generateExportPDFDataForTesting() async -> Data? {
        await exportController.generatePDFData(snapshot: makeExportSnapshot())
    }

    public override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeFirstResponder(textView)
    }

    public func textDidChange(_ notification: Notification) {
        guard !isProgrammaticEditorLoad else { return }
        if textView.onEditDelta == nil {
            documentGeneration &+= 1
        }
        if modeStateMachine.mode == .editor {
            modeControl.setWritingQuietMode(true, animated: true)
            mindMapButton.setWritingQuietMode(true, animated: true)
        }
        if let doc = document as? SuttoDocument {
            doc.editorTextDidChange()
        }
    }

    @IBAction public func togglePreview(_ sender: Any?) {
        if modeStateMachine.handle(.togglePreview, isComposingIME: textView.hasMarkedText()) {
            applyDisplayModeTransition(animatedControl: false)
        }
    }

    @IBAction public func toggleSplitView(_ sender: Any?) {
        if modeStateMachine.handle(.toggleSplit, isComposingIME: textView.hasMarkedText()) {
            applyDisplayModeTransition(animatedControl: false)
        }
    }

    @IBAction public func togglePreviewAsMarkdown(_ sender: Any?) {
        userOverrodePreviewInterpretation = true
        previewInterpretation = (previewInterpretation == .markdown) ? .plainText : .markdown
        if previewInterpretation == .plainText {
            if previewPresentation == .mindmap {
                previewPresentation = .document
                mindMapButton.setSelected(false, animated: false)
                markdownPreview.setMindMapMode(active: false, treeJSON: nil)
            }
            previewFindBar.dismiss(notify: false)
            markdownPreview.clearFindInPreview()
            updateHeaderChromeGeometry()
        }
        syncEditorMarkdownBehavior()
        syncMindMapToolbarVisibility()
        if modeStateMachine.mode.showsPreview {
            refreshActivePreview(forceFullRefresh: true)
        }
    }

    @IBAction public func toggleMindMapView(_ sender: Any?) {
        guard previewInterpretation == .markdown,
              MarkdownPreviewController.hasBundledExtensionsDirectory()
        else {
            return
        }
        if !currentSettings.markmapEnabled {
            let store = ExtensionSettingsStore()
            var updated = store.load()
            updated.markmapEnabled = true
            store.save(updated)
            currentSettings = updated
            NotificationCenter.default.post(name: AppDelegate.extensionSettingsDidChangeNotification, object: nil)
            syncMindMapToolbarVisibility()
        }

        previewPresentation = (previewPresentation == .mindmap) ? .document : .mindmap
        mindMapButton.setSelected(previewPresentation == .mindmap, animated: true)

        if previewPresentation == .mindmap {
            previewFindBar.dismiss(notify: false)
            markdownPreview.clearFindInPreview()
            updateHeaderChromeGeometry()
            lastSentMindMapGeneration = 0
            if !modeStateMachine.mode.showsPreview {
                if modeStateMachine.handle(.togglePreview, isComposingIME: textView.hasMarkedText()) {
                    applyDisplayModeTransition(animatedControl: false)
                }
            } else {
                pushMindMapPresentationIfNeeded(force: true)
            }
        } else {
            markdownPreview.setMindMapMode(active: false, treeJSON: nil)
            if modeStateMachine.mode.showsPreview {
                scrollSyncState.reset()
                syncPreviewScroll(toSourceLine: textView.viewportTopSourceLine())
            }
        }
        updateMeltingHeaderOpacity()
    }

    @IBAction public func showQuickOutline(_ sender: Any?) {
        goToLineOverlayView?.dismiss(restoreFocus: false)
        if !outlineOverlayView.isHidden {
            outlineOverlayView.dismiss(notify: true)
            return
        }
        guard previewInterpretation == .markdown, !textView.hasMarkedText() else { return }
        let headings = MarkdownOutlineExtractor.extractHeadings(from: editorText)
        let currentLine = modeStateMachine.mode.showsEditor ? textView.caretSourceLine() : 0
        outlineOverlayView.present(headings: headings, currentLine: currentLine)
    }

    @IBAction public func showGoToLine(_ sender: Any?) {
        outlineOverlayView.dismiss(notify: false)
        if let overlay = goToLineOverlayView, !overlay.isHidden {
            overlay.dismiss(restoreFocus: true)
            return
        }
        if textView.hasMarkedText() {
            pendingGoToLineAfterIME = true
            return
        }
        let currentLine = textView.caretSourceLine() + 1
        let totalLines = textView.totalSourceLineCount()
        ensureGoToLineOverlayView()?.present(currentLine: currentLine, totalLines: totalLines)
    }

    public func showStatusNotice(_ message: String, durationSeconds: TimeInterval = 2.0) {
        zoomPillView.showMessage(message, durationSeconds: durationSeconds)
    }

    public func commitGoToLineForTesting(_ input: String) -> Int? {
        guard let overlay = ensureGoToLineOverlayView() else { return nil }
        let totalLines = textView.totalSourceLineCount()
        overlay.present(currentLine: textView.caretSourceLine() + 1, totalLines: totalLines)
        guard let zeroBased = overlay.commitTextForTesting(input) else {
            overlay.dismiss(restoreFocus: false)
            return nil
        }
        overlay.dismiss(restoreFocus: false)
        jumpToSourceLineFromOverlay(zeroBased)
        return zeroBased
    }

    public func testGoToLineEscapePreservesResponder() -> Bool {
        guard let overlay = ensureGoToLineOverlayView() else { return false }
        let prior = window?.firstResponder
        overlay.present(currentLine: 1, totalLines: textView.totalSourceLineCount())
        _ = overlay.dispatchCommandForTesting(#selector(NSResponder.cancelOperation(_:)))
        return overlay.isHidden && window?.firstResponder === prior
    }

    private func updateSavedSelectionFromEditor() {
        savedSelectedRanges = textView.selectedRanges
        savedSelectionAffinity = textView.selectionAffinity
    }

    private func jumpToSourceLineFromOverlay(_ zeroBasedLine: Int) {
        textView.jumpToSourceLine(zeroBasedLine)
        updateSavedSelectionFromEditor()
        if modeStateMachine.mode.showsEditor {
            window?.makeFirstResponder(textView)
        }
        if modeStateMachine.mode.showsPreview {
            scrollSyncState.reset()
            syncPreviewScroll(toSourceLine: zeroBasedLine)
        }
    }

    public func jumpToHeadingFragment(_ fragment: String) {
        if textView.hasMarkedText() {
            pendingFragmentJump = fragment
            return
        }
        guard let target = MarkdownRenderer.findHeadingTarget(
            matchingFragment: fragment,
            in: editorText,
            settings: currentSettings,
            decodePercentEncoding: false
        ) else {
            return
        }
        textView.jumpToUTF16Offset(target.utf16Start)
        updateSavedSelectionFromEditor()
        if modeStateMachine.mode.showsPreview {
            if markdownPreview.renderedBlocks.isEmpty {
                pendingFragmentJump = fragment
            } else {
                scrollSyncState.reset()
                syncPreviewScroll(toSourceLine: target.lineStart)
            }
        }
    }

    private func openRelativeMarkdownLink(_ resolved: MediaAttachmentPolicy.ResolvedRelativeMarkdownLink) {
        guard resolved.verifyCurrentFileIdentity() else { return }
        NSDocumentController.shared.openDocument(
            withContentsOf: resolved.fileURL,
            display: true
        ) { doc, _, error in
            Task { @MainActor in
                if let error {
                    NSApp.presentError(error)
                    return
                }
                if let fragment = resolved.fragment,
                   let suttoDoc = doc as? SuttoDocument,
                   let wc = suttoDoc.windowControllers.first as? SuttoWindowController
                {
                    wc.jumpToHeadingFragment(fragment)
                }
            }
        }
    }

    private func jumpToOutlineHeading(_ heading: MarkdownHeadingItem) {
        textView.jumpToUTF16Offset(heading.utf16Start)
        updateSavedSelectionFromEditor()
        if modeStateMachine.mode.showsEditor {
            window?.makeFirstResponder(textView)
        }
        if modeStateMachine.mode.showsPreview {
            scrollSyncState.reset()
            syncPreviewScroll(toSourceLine: heading.lineStart)
        }
    }

    private func jumpFromPreviewToBlock(generation: UInt64, blockIndex: Int) {
        guard generation == documentGeneration,
              generation == markdownPreview.lastAppliedGeneration,
              modeStateMachine.mode.showsPreview,
              previewInterpretation == .markdown,
              !textView.hasMarkedText(),
              blockIndex >= 0,
              blockIndex < markdownPreview.appliedBlocks.count
        else { return }

        let targetOffset = markdownPreview.appliedBlocks[blockIndex].utf16Start
        if modeStateMachine.mode == .preview {
            if modeStateMachine.handle(.togglePreview, isComposingIME: false) {
                applyDisplayModeTransition(animatedControl: false, restoreEditorFocus: true)
            }
        }
        textView.jumpToUTF16Offset(targetOffset)
        window?.makeFirstResponder(textView)
    }

    private func jumpFromPreviewToLine(lineStart: Int, utf16Start: Int) {
        guard modeStateMachine.mode.showsPreview,
              previewInterpretation == .markdown,
              !textView.hasMarkedText()
        else { return }

        if modeStateMachine.mode == .preview {
            if modeStateMachine.handle(.togglePreview, isComposingIME: false) {
                applyDisplayModeTransition(animatedControl: false, restoreEditorFocus: true)
            }
        }
        let ns = textView.string as NSString
        if utf16Start > 0 && utf16Start <= ns.length {
            textView.jumpToUTF16Offset(utf16Start)
        } else if lineStart >= 0 {
            textView.jumpToSourceLine(lineStart)
        } else {
            textView.jumpToUTF16Offset(0)
        }
        window?.makeFirstResponder(textView)
    }

    private func handlePreviewTaskToggle(
        generation: UInt64,
        blockIndex: Int,
        blockHash: String,
        relUTF16: Int,
        checked: Bool
    ) {
        func rollbackCheckbox() {
            markdownPreview.syncCheckbox(blockIndex: blockIndex, relUTF16: relUTF16, checked: !checked)
        }

        guard generation == documentGeneration,
              generation == markdownPreview.lastAppliedGeneration,
              modeStateMachine.mode.showsPreview,
              previewInterpretation == .markdown,
              !textView.hasMarkedText(),
              blockIndex >= 0,
              blockIndex < markdownPreview.appliedBlocks.count
        else {
            rollbackCheckbox()
            return
        }

        let block = markdownPreview.appliedBlocks[blockIndex]
        guard String(block.contentHash, radix: 16) == blockHash else {
            rollbackCheckbox()
            return
        }

        let ns = textView.string as NSString
        guard let edit = MarkdownTaskToggler.toggleTask(
            in: ns,
            blockUTF16Start: block.utf16Start,
            blockUTF16End: block.utf16End,
            relativeUTF16: relUTF16,
            desiredChecked: checked
        ) else {
            rollbackCheckbox()
            return
        }

        let priorRanges = textView.selectedRanges
        let priorAffinity = textView.selectionAffinity
        if textView.shouldChangeText(in: edit.replacementRange, replacementString: edit.replacementText) {
            if let contentStorage = textView.textContentStorage, let storage = contentStorage.textStorage {
                contentStorage.performEditingTransaction {
                    storage.replaceCharacters(in: edit.replacementRange, with: edit.replacementText)
                }
            } else {
                textView.textStorage?.replaceCharacters(in: edit.replacementRange, with: edit.replacementText)
            }
            textView.didChangeText()
            textView.setSelectedRanges(priorRanges, affinity: priorAffinity, stillSelecting: false)
            savedSelectedRanges = priorRanges
            savedSelectionAffinity = priorAffinity
        } else {
            rollbackCheckbox()
        }
    }

    private func modeSegmentChanged(_ selectedIndex: Int, isPointer: Bool) -> Bool {
        let target: DisplayMode
        switch selectedIndex {
        case 0:
            target = .editor
        case 1:
            let prev: SingleDisplayMode = modeStateMachine.mode == .preview ? .preview : .editor
            target = .split(previousSingle: prev)
        default:
            target = .preview
        }
        if modeStateMachine.handle(.selectMode(target), isComposingIME: textView.hasMarkedText()) {
            applyDisplayModeTransition(animatedControl: isPointer, restoreEditorFocus: isPointer)
            return true
        }
        return false
    }

    @IBAction public func zoomIn(_ sender: Any?) {
        textView.zoomIn()
        zoomPillView.showZoomScale(textView.zoomScale)
    }

    @IBAction public func zoomOut(_ sender: Any?) {
        textView.zoomOut()
        zoomPillView.showZoomScale(textView.zoomScale)
    }

    @IBAction public func resetZoom(_ sender: Any?) {
        textView.resetZoom()
        zoomPillView.showZoomScale(textView.zoomScale)
    }

    @IBAction public func showDocumentStats(_ sender: Any?) {
        let stats = DocumentStats.compute(for: editorText)
        let summary = L10n.format(
            "stats.pill.summary",
            fallback: "%ld chars · %ld words · %ld lines · %ld min read",
            stats.charactersExcludingNewlines,
            stats.words,
            stats.lines,
            stats.estimatedReadingMinutes
        )
        zoomPillView.showMessage(summary, durationSeconds: 4.0)
    }

    @IBAction public func copyAsRichText(_ sender: Any?) {
        copyAsRichText(to: .general)
    }

    public func copyAsRichText(to pasteboard: NSPasteboard) {
        let source = activeMarkdownExportSelectionOrFull()
        exportController.copyAsRichText(markdown: source, settings: currentSettings, pasteboard: pasteboard)
        zoomPillView.showMessage(L10n.tr("status.copiedRichText", fallback: "Copied as Rich Text"), durationSeconds: 1.5)
    }

    @IBAction public func copyAsHTML(_ sender: Any?) {
        copyAsHTML(to: .general)
    }

    public func copyAsHTML(to pasteboard: NSPasteboard) {
        let source = activeMarkdownExportSelectionOrFull()
        exportController.copyAsHTML(markdown: source, settings: currentSettings, pasteboard: pasteboard)
        zoomPillView.showMessage(L10n.tr("status.copiedHTML", fallback: "Copied as HTML"), durationSeconds: 1.5)
    }

    @IBAction public func exportAsPDF(_ sender: Any?) {
        guard let window else { return }
        let doc = document as? SuttoDocument
        let rawName = doc?.fileURL?.deletingPathExtension().lastPathComponent
            ?? doc?.defaultDraftName()
            ?? L10n.tr("doc.untitled", fallback: "Untitled")
        exportController.exportPDF(
            window: window,
            suggestedBaseName: rawName,
            snapshotProvider: { [weak self] in
                guard let self else {
                    return SuttoExportController.ExportSnapshot(
                        title: rawName,
                        markdown: "",
                        isMarkdown: true,
                        fontSize: SuttoTextView.defaultFontSize,
                        settings: .defaults,
                        livePreviewWebView: nil,
                        livePreviewGeneration: nil,
                        documentDirectory: nil,
                        allowedDroppedURLs: []
                    )
                }
                return self.makeExportSnapshot()
            }
        ) { [weak self] ok in
            if ok {
                self?.zoomPillView.showMessage(L10n.tr("status.exportedPDF", fallback: "Exported PDF"), durationSeconds: 1.8)
            }
        }
    }

    @IBAction public func printDocument(_ sender: Any?) {
        guard let window else { return }
        let snap = makeExportSnapshot()
        exportController.printDocument(
            window: window,
            markdown: snap.markdown,
            title: snap.title,
            isMarkdown: snap.isMarkdown,
            fontSize: snap.fontSize,
            settings: snap.settings,
            livePreviewWebView: snap.livePreviewWebView,
            livePreviewGeneration: snap.livePreviewGeneration,
            documentDirectory: snap.documentDirectory,
            allowedDroppedURLs: snap.allowedDroppedURLs,
            previewPresentation: snap.previewPresentation,
            documentTitle: snap.documentTitle
        )
    }

    @IBAction public func performSuttoFindAction(_ sender: Any?) {
        let rawTag = (sender as? NSMenuItem)?.tag ?? Int(NSTextFinder.Action.showFindInterface.rawValue)
        let action = NSTextFinder.Action(rawValue: rawTag) ?? .showFindInterface

        let isMarkdownPreviewTarget: Bool = {
            guard modeStateMachine.mode.showsPreview, previewInterpretation == .markdown else { return false }
            if modeStateMachine.mode == .preview { return true }
            // In Split mode, route strictly by actual focus so editor Cmd+F is never hijacked
            if let responderView = window?.firstResponder as? NSView {
                if responderView === previewFindBar || responderView.isDescendant(of: previewFindBar) {
                    return true
                }
                if let wv = markdownPreview.webView,
                   responderView === wv || responderView.isDescendant(of: wv)
                {
                    return true
                }
            }
            return false
        }()

        if isMarkdownPreviewTarget && action != .showReplaceInterface {
            switch action {
            case .showFindInterface:
                previewFindBar.present()
                updateHeaderChromeGeometry()
            case .nextMatch:
                if previewFindBar.isHidden {
                    previewFindBar.present()
                    updateHeaderChromeGeometry()
                } else {
                    markdownPreview.stepFindInPreview(delta: 1) { [weak self] cur, total, capped in
                        self?.previewFindBar.updateMatchCount(current: cur, total: total, capped: capped)
                    }
                }
            case .previousMatch:
                if previewFindBar.isHidden {
                    previewFindBar.present()
                    updateHeaderChromeGeometry()
                } else {
                    markdownPreview.stepFindInPreview(delta: -1) { [weak self] cur, total, capped in
                        self?.previewFindBar.updateMatchCount(current: cur, total: total, capped: capped)
                    }
                }
            default:
                previewFindBar.present()
                updateHeaderChromeGeometry()
            }
            return
        }

        if modeStateMachine.mode == .preview,
           previewInterpretation == .plainText,
           let plainTV = plainTextReadView?.textView
        {
            plainTV.performFindPanelAction(sender)
            return
        }

        textView.performFindPanelAction(sender)
    }

    private func activeMarkdownExportSelectionOrFull() -> String {
        if modeStateMachine.mode.showsEditor,
           let fr = window?.firstResponder as? NSView,
           fr === textView || fr.isDescendant(of: textView)
        {
            let sel = textView.selectedRange()
            let ns = editorText as NSString
            if sel.length > 0 && sel.location + sel.length <= ns.length {
                return ns.substring(with: sel)
            }
        }
        return editorText
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(togglePreviewAsMarkdown(_:)) {
            menuItem.state = (previewInterpretation == .markdown) ? .on : .off
            return true
        }
        if menuItem.action == #selector(toggleMindMapView(_:)) {
            menuItem.state = (previewPresentation == .mindmap) ? .on : .off
            return previewInterpretation == .markdown && MarkdownPreviewController.hasBundledExtensionsDirectory()
        }
        if menuItem.action == #selector(toggleWrapLines(_:)) {
            menuItem.state = preferencesStore.load().wrapLinesEnabled ? .on : .off
            return true
        }
        if menuItem.action == #selector(showQuickOutline(_:)) {
            return previewInterpretation == .markdown
        }
        if menuItem.action == #selector(copyAsRichText(_:)) || menuItem.action == #selector(copyAsHTML(_:)) {
            return previewInterpretation == .markdown
        }
        if menuItem.action == #selector(performSuttoFindAction(_:)) {
            if menuItem.tag == Int(NSTextFinder.Action.showReplaceInterface.rawValue) {
                return modeStateMachine.mode.showsEditor
            }
            if previewPresentation == .mindmap && modeStateMachine.mode == .preview {
                return false
            }
            return true
        }
        return true
    }

    private func syncModeControl(animated: Bool) {
        modeControl.setWritingQuietMode(false, animated: animated)
        mindMapButton.setWritingQuietMode(false, animated: animated)
        switch modeStateMachine.mode {
        case .editor:
            modeControl.setSelectedSegment(0, animated: animated)
        case .split:
            modeControl.setSelectedSegment(1, animated: animated)
        case .preview:
            modeControl.setSelectedSegment(2, animated: animated)
        }
    }

    private var currentTitlebarHeight: CGFloat {
        guard let window else { return 38.0 }
        let h = window.frame.height - window.contentLayoutRect.height
        return max(34.0, h > 1 ? h : 38.0)
    }

    private var currentTopChromeHeight: CGFloat {
        let bannerH: CGFloat = (readOnlyBannerView?.isHidden == false) ? SuttoReadOnlyBannerView.barHeight : 0
        return currentTitlebarHeight + bannerH
    }

    private func updateHeaderChromeGeometry() {
        guard let root = window?.contentView else { return }
        let titleH = currentTitlebarHeight
        let topChromeH = currentTopChromeHeight
        meltingHeaderView.frame = NSRect(x: 0, y: root.bounds.height - titleH, width: root.bounds.width, height: titleH)
        readOnlyBannerView?.frame = NSRect(x: 0, y: root.bounds.height - topChromeH, width: root.bounds.width, height: SuttoReadOnlyBannerView.barHeight)
        let findBarW: CGFloat = min(312, max(220, root.bounds.width - 32))
        previewFindBar.frame = NSRect(x: root.bounds.width - findBarW - 16, y: root.bounds.height - topChromeH - 44, width: findBarW, height: 36)
        let pillContainerW = min(max(160, root.bounds.width - 32), 460)
        // Drop pill cleanly below the top-right find bar when both could overlap horizontally
        let pillWouldOverlapFindBar = !previewFindBar.isHidden && (root.bounds.width - pillContainerW) * 0.5 + pillContainerW > previewFindBar.frame.minX - 8
        let pillY = root.bounds.height - topChromeH - (pillWouldOverlapFindBar ? 92 : 48)
        zoomPillView.frame = NSRect(x: floor((root.bounds.width - pillContainerW) * 0.5), y: pillY, width: pillContainerW, height: 36)
        let desiredInsets = NSEdgeInsets(top: topChromeH, left: 0, bottom: 0, right: 0)
        if abs(editorScrollView.contentInsets.top - topChromeH) >= 0.5 {
            let wasAtTop = editorScrollView.contentView.bounds.origin.y <= -editorScrollView.contentInsets.top + 1.0
            editorScrollView.contentInsets = desiredInsets
            if wasAtTop {
                editorScrollView.contentView.scroll(to: NSPoint(x: 0, y: -topChromeH))
                editorScrollView.reflectScrolledClipView(editorScrollView.contentView)
            }
        }
        plainTextReadView?.setTopContentInset(topChromeH)
        markdownPreview.updateHeaderInset(topChromeH + 24.0)
        updateMeltingHeaderOpacity()
    }

    private func updateMeltingHeaderOpacity() {
        let editorScrolled = max(0, editorScrollView.contentView.bounds.origin.y + editorScrollView.contentInsets.top)
        let effectiveScroll: CGFloat
        switch modeStateMachine.mode {
        case .editor:
            effectiveScroll = editorScrolled
        case .preview:
            if previewInterpretation == .plainText, let plain = plainTextReadView {
                effectiveScroll = max(0, plain.contentView.bounds.origin.y + plain.contentInsets.top)
            } else if previewPresentation == .mindmap {
                effectiveScroll = 0
            } else {
                effectiveScroll = previewScrollOffsetY
            }
        case .split:
            let rightScroll: CGFloat
            if previewInterpretation == .plainText, let plain = plainTextReadView {
                rightScroll = max(0, plain.contentView.bounds.origin.y + plain.contentInsets.top)
            } else if previewPresentation == .mindmap {
                rightScroll = 0
            } else {
                rightScroll = previewScrollOffsetY
            }
            effectiveScroll = max(editorScrolled, rightScroll)
        }
        meltingHeaderView.setScrollOffset(effectiveScroll)
    }

    private func updateSurfaceColorsForAppearance() {
        let appearance = window?.effectiveAppearance ?? NSApp.effectiveAppearance
        appearance.performAsCurrentDrawingAppearance {
            previewHostView.layer?.backgroundColor = SuttoTheme.canvasBackground.cgColor
        }
        dropOverlayView.updateAppearanceColors()
        outlineOverlayView.updateAppearanceColors()
        goToLineOverlayView?.updateAppearanceColors()
        readOnlyBannerView?.updateAppearanceColors()
        previewFindBar.updateAppearanceColors()
        meltingHeaderView.updateAppearanceColors()
        modeControl.refreshAccessibilityTheme()
        mindMapButton.refreshAccessibilityTheme()
        splitView.refreshDividerColors()
        textView.scheduleViewportSyntaxHighlight()
    }

    private var activeDropIntent: EditorDropIntent?

    private func setDropIntent(_ intent: EditorDropIntent?) {
        guard intent != activeDropIntent else { return }
        activeDropIntent = intent
        if let intent {
            dropOverlayView.updateIntent(intent)
        }
        let visible = (intent != nil)
        if let parentBounds = dropOverlayView.superview?.bounds {
            dropOverlayView.frame = parentBounds.insetBy(dx: 8, dy: 8)
        }
        let duration: CFTimeInterval = SuttoTheme.shouldReduceMotion ? 0.0 : (visible ? 0.14 : 0.12)
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(SuttoTheme.easeOutTimingFunction)
        dropOverlayView.layer?.opacity = visible ? 1.0 : 0.0
        CATransaction.commit()
    }

    private func applyDisplayModeTransition(animatedControl: Bool = false, restoreEditorFocus: Bool = true) {
        let mode = modeStateMachine.mode
        syncModeControl(animated: animatedControl)

        if !editorScrollView.isHidden {
            savedSelectedRanges = textView.selectedRanges
            savedSelectionAffinity = textView.selectionAffinity
        }

        let editorTopLine = textView.viewportTopSourceLine()
        let wasShowingPreview = !previewHostView.isHidden

        switch mode {
        case .editor:
            previewFindBar.dismiss(notify: false)
            markdownPreview.clearFindInPreview()
            editorScrollView.isHidden = false
            previewHostView.isHidden = true
            splitView.adjustSubviews()
            textView.usesCenteredMeasure = true
            textView.updateAdaptiveInsets()
            textView.onEditDelta = nil
            markdownPreview.markHidden()
            commandContinuation.yield(.deactivate)

            let maxLen = (textView.string as NSString).length
            let clampedRanges: [NSValue] = savedSelectedRanges.map { val in
                let r = val.rangeValue
                let safeLoc = min(r.location, maxLen)
                let safeLen = min(r.length, maxLen - safeLoc)
                return NSValue(range: NSRange(location: safeLoc, length: safeLen))
            }
            if !clampedRanges.isEmpty {
                textView.setSelectedRanges(clampedRanges, affinity: savedSelectionAffinity, stillSelecting: false)
            }
            if restoreEditorFocus {
                window?.makeFirstResponder(textView)
            }

        case .preview:
            editorScrollView.isHidden = true
            previewHostView.isHidden = false
            splitView.adjustSubviews()
            scrollSyncState.reset()
            installEditorDeltaHookIfNeeded()
            refreshActivePreview(forceFullRefresh: !wasShowingPreview && markdownPreview.lastAppliedGeneration != documentGeneration)
            syncPreviewScroll(toSourceLine: editorTopLine)

        case .split:
            editorScrollView.isHidden = false
            previewHostView.isHidden = false
            textView.usesCenteredMeasure = false
            splitView.adjustSubviews()
            let half = floor(splitView.bounds.width * 0.5)
            if half > 100 {
                splitView.setPosition(half, ofDividerAt: 0)
            }
            textView.updateAdaptiveInsets()
            lastEditorScrollOriginY = editorScrollView.contentView.bounds.origin.y
            scrollSyncState.reset()
            installEditorDeltaHookIfNeeded()
            refreshActivePreview(forceFullRefresh: !wasShowingPreview && markdownPreview.lastAppliedGeneration != documentGeneration)
            syncPreviewScroll(toSourceLine: editorTopLine)
            if restoreEditorFocus {
                window?.makeFirstResponder(textView)
            }
        }
        updateMeltingHeaderOpacity()
    }

    private func flushPlainTextAfterIMEIfNeeded() {
        guard plainTextNeedsResyncAfterIME, !isComposingIME, !textView.hasMarkedText() else { return }
        plainTextNeedsResyncAfterIME = false
        if modeStateMachine.mode.showsPreview,
           previewInterpretation == .plainText,
           let plain = plainTextReadView,
           !plain.isHidden
        {
            plain.setText(editorText, fontSize: textView.currentFontSize)
        }
    }

    private func installEditorDeltaHookIfNeeded() {
        guard modeStateMachine.mode.showsPreview else {
            textView.onEditDelta = nil
            return
        }
        textView.onEditDelta = { [weak self] oldRange, replacement in
            guard let self, !self.isProgrammaticEditorLoad else { return }
            self.documentGeneration &+= 1
            let gen = self.documentGeneration

            if self.previewInterpretation == .plainText {
                if self.isComposingIME || self.textView.hasMarkedText() {
                    self.plainTextNeedsResyncAfterIME = true
                    return
                }
                if let plain = self.plainTextReadView,
                   !plain.applyDelta(oldRange: oldRange, replacement: replacement, fontSize: self.textView.currentFontSize)
                {
                    plain.setText(self.editorText, fontSize: self.textView.currentFontSize)
                }
                return
            }

            let delta = EditDelta(
                utf16Location: oldRange.location,
                utf16Length: oldRange.length,
                replacement: replacement,
                generation: gen
            )
            self.commandContinuation.yield(.enqueueDelta(delta))
        }
    }

    private func refreshActivePreview(forceFullRefresh: Bool) {
        if previewInterpretation == .plainText {
            markdownPreview.markHidden()
            markdownPreview.containerView.removeFromSuperview()
            commandContinuation.yield(.deactivate)

            let readView: PlainTextReadView
            if let existing = plainTextReadView {
                readView = existing
            } else {
                readView = PlainTextReadView(frame: previewHostView.bounds)
                readView.autoresizingMask = [.width, .height]
                plainTextReadView = readView
                observerBag.addObserver(
                    forName: NSView.boundsDidChangeNotification,
                    object: readView.contentView
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.updateMeltingHeaderOpacity()
                    }
                }
            }
            if readView.superview !== previewHostView {
                previewHostView.addSubview(readView)
            }
            readView.frame = previewHostView.bounds
            readView.isHidden = false
            readView.setTopContentInset(currentTopChromeHeight)
            if isComposingIME || textView.hasMarkedText() {
                plainTextNeedsResyncAfterIME = true
            } else {
                readView.setText(editorText, fontSize: textView.currentFontSize)
            }
            installEditorDeltaHookIfNeeded()
            updateMeltingHeaderOpacity()
            return
        }

        plainTextReadView?.isHidden = true
        if markdownPreview.containerView.superview !== previewHostView {
            markdownPreview.containerView.frame = previewHostView.bounds
            previewHostView.addSubview(markdownPreview.containerView)
        }
        let appearance = window?.effectiveAppearance ?? NSApp.effectiveAppearance
        markdownPreview.ensureWebViewCreated(
            isDark: isWindowDarkMode,
            zoomScale: textView.zoomScale,
            accentHex: SuttoTheme.accentHexCSS(for: appearance),
            headerInset: currentTopChromeHeight + 24.0
        )
        installEditorDeltaHookIfNeeded()

        let snapshot = editorText
        let gen = documentGeneration
        let settings = currentSettings
        let composing = textView.hasMarkedText()
        let needsFull = forceFullRefresh || markdownPreview.lastAppliedGeneration != gen

        commandContinuation.yield(
            .activate(
                snapshot: snapshot,
                generation: gen,
                settings: settings,
                isComposingIME: composing,
                forceFullRefresh: needsFull
            )
        )
        if previewPresentation == .mindmap {
            pushMindMapPresentationIfNeeded(force: true)
        }
    }

    private func handlePipelineOutput(_ output: PreviewRenderOutput) {
        guard modeStateMachine.mode.showsPreview,
              previewInterpretation == .markdown
        else {
            return
        }
        let isFirst = markdownPreview.renderedBlocks.isEmpty
        markdownPreview.applyRenderOutput(output)
        if previewPresentation == .mindmap {
            pushMindMapPresentationIfNeeded(force: false)
        }
        if let pendingFrag = pendingFragmentJump, !markdownPreview.renderedBlocks.isEmpty {
            pendingFragmentJump = nil
            jumpToHeadingFragment(pendingFrag)
        } else if isFirst && previewPresentation == .document {
            let topLine = textView.viewportTopSourceLine()
            syncPreviewScroll(toSourceLine: topLine)
        }
    }

    private func currentMindMapFallbackTitle() -> String {
        if let doc = document as? SuttoDocument {
            if let url = doc.fileURL {
                let stem = url.deletingPathExtension().lastPathComponent
                if !stem.isEmpty { return stem }
            }
            if !doc.displayName.isEmpty {
                return doc.displayName
            }
        }
        return L10n.tr("doc.untitled", fallback: "Untitled")
    }

    private func pushMindMapPresentationIfNeeded(force: Bool) {
        guard previewPresentation == .mindmap,
              previewInterpretation == .markdown,
              modeStateMachine.mode.showsPreview
        else {
            return
        }
        let title = currentMindMapFallbackTitle()
        guard force || lastSentMindMapGeneration != documentGeneration || lastSentMindMapTitle != title else {
            return
        }
        let parsed = MarkmapParser.parse(editorText, fallbackTitle: title)
        let json = MarkmapParser.encodeJSON(parsed)
        lastSentMindMapGeneration = documentGeneration
        lastSentMindMapTitle = title
        markdownPreview.setMindMapMode(active: true, treeJSON: json)
    }

    private var shouldShowMindMapToolbarButton: Bool {
        currentSettings.markmapEnabled
            && previewInterpretation == .markdown
            && MarkdownPreviewController.hasBundledExtensionsDirectory()
    }

    private func syncMindMapToolbarVisibility() {
        guard let toolbar = window?.toolbar else { return }
        let existingIdx = toolbar.items.firstIndex { $0.itemIdentifier == .suttoMindMapToggle }
        if shouldShowMindMapToolbarButton {
            if existingIdx == nil {
                let insertIdx = toolbar.items.firstIndex { $0.itemIdentifier == .suttoModeSwitcher } ?? toolbar.items.count
                toolbar.insertItem(withItemIdentifier: .suttoMindMapToggle, at: insertIdx)
            }
        } else if let idx = existingIdx {
            toolbar.removeItem(at: idx)
        }
        mindMapButton.setSelected(previewPresentation == .mindmap, animated: false)
    }

    private func normalizedEditorScrollFraction() -> Double {
        let minY = -editorScrollView.contentInsets.top
        let docH = textView.bounds.height
        let visH = editorScrollView.contentView.bounds.height
        let maxY = max(minY, docH - visH)
        let span = maxY - minY
        guard span > 1.0 else { return 0.0 }
        let currentY = editorScrollView.contentView.bounds.origin.y
        return min(max(Double((currentY - minY) / span), 0.0), 1.0)
    }

    private func handleEditorScrolled() {
        updateMeltingHeaderOpacity()
        textView.scheduleViewportSyntaxHighlight()
        guard modeStateMachine.mode.showsPreview && modeStateMachine.mode.showsEditor else { return }
        let newOriginY = editorScrollView.contentView.bounds.origin.y
        guard abs(newOriginY - lastEditorScrollOriginY) >= 0.5 else { return }
        lastEditorScrollOriginY = newOriginY

        _ = scrollSyncState.editorScrolled()
        if previewInterpretation == .plainText {
            plainTextReadView?.scrollToFraction(normalizedEditorScrollFraction())
        } else {
            let topLine = textView.viewportTopSourceLine()
            syncPreviewScroll(toSourceLine: topLine)
        }
    }

    private func syncPreviewScroll(toSourceLine line: Int) {
        guard !scrollSyncState.isAutoFollowPaused else { return }
        if previewInterpretation == .plainText {
            plainTextReadView?.scrollToFraction(normalizedEditorScrollFraction())
            return
        }
        if let target = ScrollSyncState.target(forSourceLine: line, in: markdownPreview.renderedBlocks) {
            markdownPreview.scrollToTarget(target)
        }
    }

    private func reloadExtensionSettings() {
        currentSettings = ExtensionSettingsStore().load()
        if !currentSettings.markmapEnabled && previewPresentation == .mindmap {
            previewPresentation = .document
            mindMapButton.setSelected(false, animated: false)
            markdownPreview.setMindMapMode(active: false, treeJSON: nil)
            updateMeltingHeaderOpacity()
        }
        syncMindMapToolbarVisibility()
        commandContinuation.yield(.updateSettings(currentSettings))
    }

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, .suttoMindMapToggle, .suttoModeSwitcher]
    }

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        shouldShowMindMapToolbarButton
            ? [.flexibleSpace, .suttoMindMapToggle, .suttoModeSwitcher]
            : [.flexibleSpace, .suttoModeSwitcher]
    }

    public func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        if itemIdentifier == .suttoMindMapToggle {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.view = mindMapButton
            item.label = L10n.tr("toolbar.mindMap.tooltip", fallback: "Mind Map View")
            return item
        }
        guard itemIdentifier == .suttoModeSwitcher else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.view = modeControl
        item.label = L10n.tr("toolbar.mode.label", fallback: "View Mode")
        return item
    }

    public func splitView(
        _ splitView: NSSplitView,
        constrainMinCoordinate proposedMinimumPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        max(proposedMinimumPosition, 220)
    }

    public func splitView(
        _ splitView: NSSplitView,
        constrainMaxCoordinate proposedMaximumPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        min(proposedMaximumPosition, splitView.bounds.width - 220)
    }

    public func splitViewDidResizeSubviews(_ notification: Notification) {
        splitView.updateTrackingAreas()
    }
}
