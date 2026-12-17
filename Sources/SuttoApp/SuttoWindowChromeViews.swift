import AppKit
import QuartzCore

@MainActor
final class SuttoSplitView: NSSplitView {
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

    private var areBothPanesVisible: Bool {
        arrangedSubviews.count == 2
            && !arrangedSubviews[0].isHidden
            && !arrangedSubviews[1].isHidden
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = dividerTrackingArea {
            removeTrackingArea(existing)
            dividerTrackingArea = nil
        }
        guard areBothPanesVisible else {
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
        if event.clickCount == 2, areBothPanesVisible {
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
        CALayer.withoutImplicitActions {
            gripLayer.frame = CGRect(
                x: divX + 0.5 - gripW * 0.5,
                y: floor((bounds.height - gripH) * 0.5),
                width: gripW,
                height: gripH
            )
            effectiveAppearance.performAsCurrentDrawingAppearance {
                gripLayer.backgroundColor = SuttoTheme.accentTint.withAlphaComponent(0.85).cgColor
            }
        }
    }

    private func setGripVisible(_ visible: Bool) {
        if arrangedSubviews.count == 2 {
            positionGrip(atDividerX: arrangedSubviews[0].frame.maxX)
        }
        let targetOpacity: Float = visible ? 0.9 : 0.0
        let anim = CABasicAnimation.suttoEaseOut(
            keyPath: "opacity",
            from: gripLayer.presentation()?.opacity ?? gripLayer.opacity,
            to: targetOpacity,
            duration: visible ? 0.15 : 0.12
        )
        CALayer.withoutImplicitActions {
            gripLayer.opacity = targetOpacity
        }
        gripLayer.add(anim, forKey: "suttoGripFade")
    }
}

@MainActor
final class DropHighlightOverlayView: NSView {
    private let pillEffectView = NSVisualEffectView.makeSuttoHUDCard(cornerRadius: 17)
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
