import AppKit
import QuartzCore
import SuttoCore

@MainActor
enum SuttoTheme {
    private static func nsColor(_ c: SRGBColorComponents) -> NSColor {
        NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1.0)
    }

    // Shared Light & Dark surfaces synchronized between AppKit and WKWebView,
    // aligned with Apple macOS Human Interface Guidelines semantic colors & Increase Contrast.
    static let canvasBackground = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? nsColor(SuttoPalette.canvasDark)
            : nsColor(SuttoPalette.canvasLight)
    }

    static let elevatedSurface = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 0.157, green: 0.157, blue: 0.165, alpha: 1.0) // #28282A
            : NSColor(srgbRed: 0.961, green: 0.961, blue: 0.969, alpha: 1.0) // #F5F5F7 (Apple HIG secondary fill)
    }

    static let popoverSurface = NSColor(name: nil) { appearance in
        let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let alpha: CGFloat = opaque ? 1.0 : 0.96
        return appearance.isDarkAppearance
            ? NSColor(srgbRed: 0.165, green: 0.165, blue: 0.173, alpha: alpha) // #2A2A2C
            : NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: alpha)
    }

    static let hairlineSeparator = NSColor(name: nil) { appearance in
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if appearance.isDarkAppearance {
            return NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: highContrast ? 0.28 : 0.10)
        }
        return NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: highContrast ? 0.26 : 0.09)
    }

    static let primaryInk = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? nsColor(SuttoPalette.primaryInkDark)
            : nsColor(SuttoPalette.primaryInkLight)
    }

    static let secondaryInk = NSColor(name: nil) { appearance in
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if appearance.isDarkAppearance {
            return highContrast
                ? nsColor(SuttoPalette.secondaryInkDarkHighContrast)
                : nsColor(SuttoPalette.secondaryInkDark)
        }
        return highContrast
            ? nsColor(SuttoPalette.secondaryInkLightHighContrast)
            : nsColor(SuttoPalette.secondaryInkLight)
    }

    static let syntaxMarkerInk = NSColor(name: nil) { appearance in
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if appearance.isDarkAppearance {
            return highContrast
                ? nsColor(SuttoPalette.syntaxMarkerDarkHighContrast)
                : nsColor(SuttoPalette.syntaxMarkerDark)
        }
        return highContrast
            ? nsColor(SuttoPalette.syntaxMarkerLightHighContrast)
            : nsColor(SuttoPalette.syntaxMarkerLight)
    }

    static let syntaxCodeBackground = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 0.165, green: 0.165, blue: 0.180, alpha: 1.0)
            : NSColor(srgbRed: 0.949, green: 0.949, blue: 0.961, alpha: 1.0)
    }

    static let syntaxCodeBlockInk = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 0.820, green: 0.835, blue: 0.860, alpha: 1.0)
            : NSColor(srgbRed: 0.230, green: 0.240, blue: 0.265, alpha: 1.0)
    }

    static let syntaxLinkInk = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 0.251, green: 0.612, blue: 1.000, alpha: 1.0) // #409CFF
            : NSColor(srgbRed: 0.000, green: 0.400, blue: 0.800, alpha: 1.0) // #0066CC
    }

    // TextKit 2 rendering attributes apply `.foregroundColor` and `.backgroundColor` cleanly without
    // mutating `NSTextStorage` or triggering layout reflow; distinct color tokens keep every
    // Markdown construct legible in both Light and Dark appearances.
    static let syntaxHeadingInk = NSColor(name: nil) { appearance in
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if appearance.isDarkAppearance {
            return highContrast
                ? NSColor(srgbRed: 0.480, green: 0.780, blue: 1.000, alpha: 1.0)
                : NSColor(srgbRed: 0.392, green: 0.710, blue: 1.000, alpha: 1.0) // Apple HIG systemBlue (Dark)
        }
        return highContrast
            ? NSColor(srgbRed: 0.000, green: 0.255, blue: 0.620, alpha: 1.0)
            : NSColor(srgbRed: 0.000, green: 0.365, blue: 0.745, alpha: 1.0)
    }

    static let syntaxStrongInk = NSColor(name: nil) { appearance in
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if appearance.isDarkAppearance {
            return highContrast
                ? NSColor(srgbRed: 1.000, green: 0.820, blue: 0.420, alpha: 1.0)
                : NSColor(srgbRed: 0.996, green: 0.765, blue: 0.365, alpha: 1.0) // Warm amber accent
        }
        return highContrast
            ? NSColor(srgbRed: 0.560, green: 0.240, blue: 0.000, alpha: 1.0)
            : NSColor(srgbRed: 0.675, green: 0.310, blue: 0.020, alpha: 1.0)
    }

    static let syntaxEmphasisInk = NSColor(name: nil) { appearance in
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if appearance.isDarkAppearance {
            return highContrast
                ? NSColor(srgbRed: 0.820, green: 0.680, blue: 1.000, alpha: 1.0)
                : NSColor(srgbRed: 0.750, green: 0.610, blue: 0.975, alpha: 1.0) // Subtle purple tint
        }
        return highContrast
            ? NSColor(srgbRed: 0.350, green: 0.145, blue: 0.620, alpha: 1.0)
            : NSColor(srgbRed: 0.435, green: 0.215, blue: 0.690, alpha: 1.0)
    }

    static let syntaxStrikeBackground = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 1.0, green: 0.40, blue: 0.40, alpha: 0.12)
            : NSColor(srgbRed: 0.85, green: 0.18, blue: 0.18, alpha: 0.08)
    }

    static let segmentedTrack = NSColor(name: nil) { appearance in
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if appearance.isDarkAppearance {
            return NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: highContrast ? 0.14 : 0.08)
        }
        return NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: highContrast ? 0.11 : 0.055)
    }

    static let segmentedPill = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 0.243, green: 0.243, blue: 0.259, alpha: 1.0) // #3E3E42
            : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    }

    static let segmentedPillBorder = NSColor(name: nil) { appearance in
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if appearance.isDarkAppearance {
            return NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: highContrast ? 0.34 : 0.12)
        }
        return NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: highContrast ? 0.28 : 0.08)
    }

    static let segmentedHoverFill = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.06)
            : NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.045)
    }

    /// Follows macOS System Settings Accent Color per Apple HIG.
    static var accentTint: NSColor {
        NSColor.controlAccentColor
    }

    // Emil Kowalski's custom ease-out curve: cubic-bezier(0.23, 1, 0.32, 1)
    static var easeOutTimingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.23, 1.0, 0.32, 1.0)
    }

    static var shouldReduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static var shouldReduceTransparency: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    static var shouldIncreaseContrast: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    static func accentHexCSS(for appearance: NSAppearance) -> String {
        var hex = appearance.isDarkAppearance ? "#0a84ff" : "#007aff"
        appearance.performAsCurrentDrawingAppearance {
            if let rgb = NSColor.controlAccentColor.usingColorSpace(.sRGB) {
                let r = Int((rgb.redComponent * 255.0).rounded())
                let g = Int((rgb.greenComponent * 255.0).rounded())
                let b = Int((rgb.blueComponent * 255.0).rounded())
                hex = String(format: "#%02x%02x%02x", min(max(r, 0), 255), min(max(g, 0), 255), min(max(b, 0), 255))
            }
        }
        return hex
    }

    static func renderTintedSymbol(
        name: String,
        fallbackName: String? = nil,
        pointSize: CGFloat,
        weight: NSFont.Weight,
        color: NSColor,
        iconSize: CGFloat,
        scale: CGFloat,
        accessibilityDescription: String? = nil
    ) -> CGImage? {
        let baseSymbol = NSImage(systemSymbolName: name, accessibilityDescription: accessibilityDescription)
            ?? fallbackName.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: accessibilityDescription) }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        guard let image = baseSymbol?.withSymbolConfiguration(config) else { return nil }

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
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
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
        return rep.cgImage
    }
}

extension NSAppearance {
    var isDarkAppearance: Bool {
        bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}

extension CALayer {
    static func withoutImplicitActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

extension CABasicAnimation {
    @MainActor
    static func suttoEaseOut(
        keyPath: String,
        from fromValue: Any?,
        to toValue: Any?,
        duration: CFTimeInterval
    ) -> CABasicAnimation {
        let anim = CABasicAnimation(keyPath: keyPath)
        anim.fromValue = fromValue
        anim.toValue = toValue
        anim.duration = duration
        anim.timingFunction = SuttoTheme.easeOutTimingFunction
        return anim
    }
}

@MainActor
extension NSView {
    func pinToSuperview(_ superview: NSView) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: superview.topAnchor),
            leadingAnchor.constraint(equalTo: superview.leadingAnchor),
            trailingAnchor.constraint(equalTo: superview.trailingAnchor),
            bottomAnchor.constraint(equalTo: superview.bottomAnchor)
        ])
    }

    func applyWritingQuietOpacity(isQuiet: Bool, isHovered: Bool, animated: Bool) {
        let shouldDim = isQuiet && !isHovered && (window?.firstResponder !== self)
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
}

@MainActor
extension NSVisualEffectView {
    static func makeSuttoHUDCard(cornerRadius: CGFloat) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .withinWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.borderWidth = 1
        view.layer?.masksToBounds = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }
}

@MainActor
extension NSButton {
    static func makeTransparentBackdrop(target: AnyObject?, action: Selector) -> NSButton {
        let button = NSButton()
        button.title = ""
        button.isBordered = false
        button.isTransparent = true
        button.setAccessibilityElement(false)
        button.target = target
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }
}

@MainActor
extension NSPopUpButton {
    func populateFallbackEncodings(selected: FallbackTextEncoding? = nil) {
        removeAllItems()
        for enc in FallbackTextEncoding.allCases {
            addItem(withTitle: enc.displayName)
            lastItem?.representedObject = enc.rawValue
        }
        if let selected, let idx = FallbackTextEncoding.allCases.firstIndex(of: selected) {
            selectItem(at: idx)
        }
    }
}

extension AppPreferencesStore {
    @MainActor
    @discardableResult
    func update(_ mutate: (inout AppPreferences) -> Void) -> AppPreferences {
        var prefs = load()
        mutate(&prefs)
        save(prefs)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
        return prefs
    }
}

extension ExtensionSettingsStore {
    @MainActor
    @discardableResult
    func update(_ mutate: (inout ExtensionSettings) -> Void) -> ExtensionSettings {
        var settings = load()
        mutate(&settings)
        save(settings)
        NotificationCenter.default.post(name: AppDelegate.extensionSettingsDidChangeNotification, object: nil)
        return settings
    }
}
