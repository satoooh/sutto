import AppKit
import QuartzCore

/// Transient translucent glass pill displaying the active zoom percentage (e.g. "107%") on ⌘+/⌘-/⌘0.
/// Uses an owned standalone CALayer with explicit CABasicAnimations so it never mutates NSView's backing layer,
/// updates in-place on repeated taps, ignores pointer events, and respects Reduce Motion.
@MainActor
final class SuttoZoomPillView: NSView {
    private let pillLayer = CALayer()
    private let textLayer = CATextLayer()
    private var dismissTask: Task<Void, Never>?
    private var token: UInt64 = 0
    private var isVisiblePill = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        pillLayer.cornerRadius = 14.0
        pillLayer.cornerCurve = .continuous
        pillLayer.borderWidth = 0.5
        pillLayer.shadowColor = NSColor.black.cgColor
        pillLayer.shadowOffset = CGSize(width: 0, height: -4)
        pillLayer.shadowRadius = 12
        pillLayer.opacity = 0
        layer?.addSublayer(pillLayer)

        textLayer.font = NSFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .medium)
        textLayer.fontSize = 12.0
        textLayer.alignmentMode = .center
        textLayer.isWrapped = false
        pillLayer.addSublayer(textLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    func showZoomScale(_ scale: Double) {
        let pct = Int((scale * 100.0).rounded())
        showMessage("\(pct)%", durationSeconds: 0.78)
    }

    func showMessage(_ label: String, durationSeconds: Double = 1.6, announceForVoiceOver: Bool = true) {
        dismissTask?.cancel()
        dismissTask = nil
        token &+= 1
        let activeToken = token

        updateColors()
        let backing = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .medium)
        let textSize = (label as NSString).size(withAttributes: [.font: font])
        let maxAllowedW = max(64.0, bounds.width - 12.0)
        let pillW = min(maxAllowedW, max(64.0, ceil(textSize.width) + 28.0))
        let pillH: CGFloat = 28.0
        let textH = ceil(textSize.height)

        let fromOpacity: Float = pillLayer.presentation()?.opacity ?? (isVisiblePill ? 1.0 : 0.0)
        pillLayer.removeAllAnimations()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pillLayer.bounds = CGRect(x: 0, y: 0, width: pillW, height: pillH)
        pillLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        pillLayer.cornerRadius = pillH * 0.5
        textLayer.contentsScale = backing
        textLayer.string = label
        textLayer.truncationMode = .end
        textLayer.frame = CGRect(
            x: 10,
            y: floor((pillH - textH) * 0.5) - 0.5,
            width: max(20, pillW - 20),
            height: textH
        )
        pillLayer.opacity = 1.0
        pillLayer.transform = CATransform3DIdentity
        CATransaction.commit()

        if !isVisiblePill {
            isVisiblePill = true
            let opAnim = CABasicAnimation(keyPath: "opacity")
            opAnim.fromValue = fromOpacity
            opAnim.toValue = Float(1.0)
            opAnim.duration = 0.13
            opAnim.timingFunction = SuttoTheme.easeOutTimingFunction
            pillLayer.add(opAnim, forKey: "zoomEnterOpacity")

            if !SuttoTheme.shouldReduceMotion && fromOpacity < 0.05 {
                var startT = CATransform3DMakeTranslation(0, 4.0, 0)
                startT = CATransform3DScale(startT, 0.94, 0.94, 1.0)
                let tfAnim = CABasicAnimation(keyPath: "transform")
                tfAnim.fromValue = NSValue(caTransform3D: startT)
                tfAnim.toValue = NSValue(caTransform3D: CATransform3DIdentity)
                tfAnim.duration = 0.14
                tfAnim.timingFunction = SuttoTheme.easeOutTimingFunction
                pillLayer.add(tfAnim, forKey: "zoomEnterTransform")
            }
        }

        if announceForVoiceOver, let target = window ?? NSApp.mainWindow {
            NSAccessibility.post(
                element: target,
                notification: .announcementRequested,
                userInfo: [
                    .announcement: label,
                    .priority: NSAccessibilityPriorityLevel.medium.rawValue
                ]
            )
        }

        let sleepNs = UInt64(max(0.3, durationSeconds) * 1_000_000_000.0)
        dismissTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: sleepNs)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, self.token == activeToken else { return }
            self.hideAnimated()
        }
    }

    func hideImmediately() {
        dismissTask?.cancel()
        dismissTask = nil
        token &+= 1
        isVisiblePill = false
        pillLayer.removeAllAnimations()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pillLayer.opacity = 0
        CATransaction.commit()
    }

    private func hideAnimated() {
        isVisiblePill = false
        let currentOpacity = pillLayer.presentation()?.opacity ?? pillLayer.opacity
        let endT = SuttoTheme.shouldReduceMotion ? CATransform3DIdentity : CATransform3DMakeScale(0.96, 0.96, 1.0)

        let opAnim = CABasicAnimation(keyPath: "opacity")
        opAnim.fromValue = currentOpacity
        opAnim.toValue = Float(0.0)
        opAnim.duration = 0.17
        opAnim.timingFunction = SuttoTheme.easeOutTimingFunction

        let tfAnim = CABasicAnimation(keyPath: "transform")
        tfAnim.fromValue = NSValue(caTransform3D: pillLayer.presentation()?.transform ?? pillLayer.transform)
        tfAnim.toValue = NSValue(caTransform3D: endT)
        tfAnim.duration = 0.17
        tfAnim.timingFunction = SuttoTheme.easeOutTimingFunction

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pillLayer.opacity = 0
        pillLayer.transform = endT
        CATransaction.commit()

        pillLayer.add(opAnim, forKey: "zoomExitOpacity")
        if !SuttoTheme.shouldReduceMotion {
            pillLayer.add(tfAnim, forKey: "zoomExitTransform")
        }
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.isDarkAppearance
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pillLayer.backgroundColor = SuttoTheme.popoverSurface.cgColor
            pillLayer.borderColor = SuttoTheme.segmentedPillBorder.cgColor
            pillLayer.shadowOpacity = isDark ? 0.42 : 0.14
            textLayer.foregroundColor = SuttoTheme.primaryInk.cgColor
            CATransaction.commit()
        }
    }
}
