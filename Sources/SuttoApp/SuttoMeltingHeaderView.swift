import AppKit
import QuartzCore

private final class PassthroughOverlayView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

/// Seamless "melting" frosted-glass header veil for `.fullSizeContentView` windows:
/// - Places `tintLayer` and `hairlineLayer` in an overlay view strictly ABOVE `NSVisualEffectView`.
/// - At scroll y = 0, `blurView` is hidden and `tintLayer` is 100% opaque `canvasBackground`,
///   matching the paper canvas seamlessly under traffic lights & toolbar.
/// - As content scrolls beneath the titlebar (0..24pt), `blurView` activates and `tintLayer`
///   smoothly eases from opaque `1.0` down to the settled translucent veil (`0.68` Light / `0.56` Dark)
///   while the whisper-quiet hairline fades in (`0 -> 1`).
/// - Under Reduce Transparency, `blurView` stays hidden and `tintLayer` stays fully opaque `1.0`
///   with only the progressive hairline indicating scrolled content.
@MainActor
final class SuttoMeltingHeaderView: NSView {
    private let blurView = NSVisualEffectView()
    private let overlayView = PassthroughOverlayView()
    private let tintLayer = CALayer()
    private let hairlineLayer = CALayer()
    private var currentProgress: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        autoresizingMask = [.width, .minYMargin]

        blurView.material = .titlebar
        blurView.blendingMode = .withinWindow
        blurView.state = .followsWindowActiveState
        blurView.autoresizingMask = [.width, .height]
        blurView.frame = bounds
        blurView.isHidden = true
        addSubview(blurView)

        overlayView.wantsLayer = true
        overlayView.layer?.masksToBounds = false
        overlayView.autoresizingMask = [.width, .height]
        overlayView.frame = bounds
        addSubview(overlayView, positioned: .above, relativeTo: blurView)

        tintLayer.opacity = 1.0
        hairlineLayer.opacity = 0.0
        overlayView.layer?.addSublayer(tintLayer)
        overlayView.layer?.addSublayer(hairlineLayer)

        applyAppearanceAndProgress()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func layout() {
        super.layout()
        blurView.frame = bounds
        overlayView.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tintLayer.frame = overlayView.bounds
        let scale = window?.backingScaleFactor ?? 2.0
        let hairlineH = 1.0 / max(1.0, scale)
        hairlineLayer.frame = CGRect(x: 0, y: 0, width: overlayView.bounds.width, height: hairlineH)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceAndProgress()
    }

    func updateAppearanceColors() {
        applyAppearanceAndProgress()
    }

    func setScrollOffset(_ scrollY: CGFloat) {
        let clamped = min(max(scrollY / 24.0, 0.0), 1.0)
        if abs(clamped - currentProgress) < 0.015 {
            return
        }
        currentProgress = clamped
        applyAppearanceAndProgress()
    }

    private func applyAppearanceAndProgress() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.isDarkAppearance
            let reduceTransparency = SuttoTheme.shouldReduceTransparency
            let p = currentProgress
            let showBlur = !reduceTransparency && p > 0.02
            blurView.isHidden = !showBlur

            let settledTint: CGFloat = isDark ? 0.56 : 0.68
            let tintOpacity: CGFloat
            if reduceTransparency {
                tintOpacity = 1.0
            } else if !showBlur {
                tintOpacity = 1.0
            } else {
                tintOpacity = 1.0 - p * (1.0 - settledTint)
            }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            tintLayer.backgroundColor = SuttoTheme.canvasBackground.cgColor
            tintLayer.opacity = Float(tintOpacity)
            hairlineLayer.backgroundColor = SuttoTheme.hairlineSeparator.cgColor
            hairlineLayer.opacity = Float(p)
            CATransaction.commit()
        }
    }
}
