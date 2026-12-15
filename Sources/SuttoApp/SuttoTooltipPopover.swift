import AppKit
import QuartzCore

/// Origin-aware keycap tooltip implementing Emil Kowalski's tooltip choreography:
/// - Renders on an owned standalone CALayer (never animating NSView's backing layer) with explicit CABasicAnimations.
/// - Initial hover waits 420ms, recomputes live anchor & clamps to screen.visibleFrame, then enters from
///   scale(0.95) + translateY(±3px) + opacity 0 in 140ms cubic-bezier(0.23, 1, 0.32, 1).
/// - Adjacent hover while open (or within 250ms warm cooldown after natural hover exit) snaps instantaneously in 0ms.
/// - Exit is faster (105ms), immediate dismiss clears warm state, and monotonic tokens eliminate Task race conditions.
/// - Honors macOS Reduce Motion (opacity-only, zero transform).
@MainActor
final class SuttoTooltipPopover {
    private let panel: NSPanel
    private let hostView: NSView
    private let contentLayer = CALayer()
    private let pillLayer = CALayer()
    private let titleLayer = CATextLayer()
    private let keycapBgLayer = CALayer()
    private let keycapTextLayer = CATextLayer()

    private var pendingShowTask: Task<Void, Never>?
    private var pendingHideTask: Task<Void, Never>?
    private var presentationToken: UInt64 = 0
    private var isShown = false
    private var lastHiddenAt: Date?

    private let initialDelayNs: UInt64 = 420_000_000
    private let warmCooldownSeconds: TimeInterval = 0.25

    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 48),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.hidesOnDeactivate = true
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]

        let hostView = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 48))
        hostView.wantsLayer = true
        hostView.layer?.masksToBounds = false

        contentLayer.masksToBounds = false
        hostView.layer?.addSublayer(contentLayer)

        pillLayer.cornerRadius = 7.5
        pillLayer.cornerCurve = .continuous
        pillLayer.borderWidth = 0.5
        pillLayer.shadowColor = NSColor.black.cgColor
        pillLayer.shadowOffset = CGSize(width: 0, height: -4)
        pillLayer.shadowRadius = 10
        pillLayer.shadowOpacity = 0.18
        contentLayer.addSublayer(pillLayer)

        titleLayer.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        titleLayer.fontSize = 11.5
        titleLayer.alignmentMode = .left
        titleLayer.isWrapped = false
        contentLayer.addSublayer(titleLayer)

        keycapBgLayer.cornerRadius = 4.0
        keycapBgLayer.cornerCurve = .continuous
        keycapBgLayer.borderWidth = 0.5
        contentLayer.addSublayer(keycapBgLayer)

        keycapTextLayer.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
        keycapTextLayer.fontSize = 10.5
        keycapTextLayer.alignmentMode = .center
        keycapTextLayer.isWrapped = false
        contentLayer.addSublayer(keycapTextLayer)

        panel.contentView = hostView

        self.panel = panel
        self.hostView = hostView
    }

    func show(
        title: String,
        shortcut: String?,
        anchorRectProvider: @escaping @MainActor () -> NSRect?,
        parentWindow: NSWindow
    ) {
        pendingHideTask?.cancel()
        pendingHideTask = nil
        pendingShowTask?.cancel()
        pendingShowTask = nil
        presentationToken &+= 1
        let token = presentationToken

        let isWarm = isShown || (lastHiddenAt.map { Date().timeIntervalSince($0) <= warmCooldownSeconds } ?? false)
        if isWarm {
            guard let anchor = anchorRectProvider() else { return }
            present(
                title: title,
                shortcut: shortcut,
                anchorScreenRect: anchor,
                parentWindow: parentWindow,
                instant: true
            )
            return
        }

        pendingShowTask = Task { @MainActor [weak self, weak parentWindow] in
            do {
                try await Task.sleep(nanoseconds: self?.initialDelayNs ?? 420_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled,
                  let self,
                  self.presentationToken == token,
                  let parentWindow,
                  parentWindow.isVisible,
                  NSApp.isActive,
                  let anchor = anchorRectProvider()
            else {
                return
            }
            self.present(
                title: title,
                shortcut: shortcut,
                anchorScreenRect: anchor,
                parentWindow: parentWindow,
                instant: false
            )
        }
    }

    func hide(immediate: Bool) {
        pendingShowTask?.cancel()
        pendingShowTask = nil
        pendingHideTask?.cancel()
        pendingHideTask = nil
        presentationToken &+= 1
        let token = presentationToken

        if immediate {
            lastHiddenAt = nil
        }

        guard isShown else {
            panel.orderOut(nil)
            return
        }
        isShown = false
        if !immediate {
            lastHiddenAt = Date()
        }

        contentLayer.removeAllAnimations()
        if immediate || SuttoTheme.shouldReduceMotion {
            panel.orderOut(nil)
            return
        }

        let currentOpacity = contentLayer.presentation()?.opacity ?? contentLayer.opacity
        let currentTransform = contentLayer.presentation()?.transform ?? contentLayer.transform
        let endTransform = CATransform3DMakeScale(0.97, 0.97, 1.0)

        let opacityAnim = CABasicAnimation(keyPath: "opacity")
        opacityAnim.fromValue = currentOpacity
        opacityAnim.toValue = Float(0.0)
        opacityAnim.duration = 0.105
        opacityAnim.timingFunction = SuttoTheme.easeOutTimingFunction

        let transformAnim = CABasicAnimation(keyPath: "transform")
        transformAnim.fromValue = NSValue(caTransform3D: currentTransform)
        transformAnim.toValue = NSValue(caTransform3D: endTransform)
        transformAnim.duration = 0.105
        transformAnim.timingFunction = SuttoTheme.easeOutTimingFunction

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.opacity = 0.0
        contentLayer.transform = endTransform
        CATransaction.commit()

        contentLayer.add(opacityAnim, forKey: "suttoTooltipExitOpacity")
        contentLayer.add(transformAnim, forKey: "suttoTooltipExitTransform")

        pendingHideTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 115_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, self.presentationToken == token, !self.isShown else {
                return
            }
            self.contentLayer.removeAllAnimations()
            self.panel.orderOut(nil)
        }
    }

    func teardown() {
        pendingShowTask?.cancel()
        pendingShowTask = nil
        pendingHideTask?.cancel()
        pendingHideTask = nil
        presentationToken &+= 1
        isShown = false
        lastHiddenAt = nil
        contentLayer.removeAllAnimations()
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    private func present(
        title: String,
        shortcut: String?,
        anchorScreenRect: NSRect,
        parentWindow: NSWindow,
        instant: Bool
    ) {
        let appearance = parentWindow.effectiveAppearance
        let scale = parentWindow.backingScaleFactor > 0 ? parentWindow.backingScaleFactor : (NSScreen.main?.backingScaleFactor ?? 2.0)
        panel.appearance = appearance

        let titleFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        let keyFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
        let titleSize = (title as NSString).size(withAttributes: [.font: titleFont])
        let cleanShortcut = (shortcut?.isEmpty == false) ? shortcut : nil
        let keySize = cleanShortcut.map { ($0 as NSString).size(withAttributes: [.font: keyFont]) }

        let padX: CGFloat = 9.0
        let gap: CGFloat = 6.5
        let keyPadX: CGFloat = 5.0
        let keyH: CGFloat = 17.0
        let pillH: CGFloat = 26.0
        let shadowPad: CGFloat = 14.0

        let titleW = ceil(titleSize.width)
        let titleH = ceil(titleSize.height)
        let keyW = keySize.map { ceil($0.width) + keyPadX * 2 } ?? 0
        let pillW = ceil(padX + titleW + (cleanShortcut != nil ? (gap + keyW) : 0) + padX)
        let totalW = pillW + shadowPad * 2
        let totalH = pillH + shadowPad * 2

        let screenFrame = (parentWindow.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let margin: CGFloat = 8.0

        var pillOriginX = floor(anchorScreenRect.midX - pillW * 0.5)
        let minPillX = screenFrame.minX + margin
        let maxPillX = screenFrame.maxX - margin - pillW
        if maxPillX >= minPillX {
            pillOriginX = min(max(pillOriginX, minPillX), maxPillX)
        }

        let belowPillY = floor(anchorScreenRect.minY - 6.0 - pillH)
        let flippedAbove: Bool
        let pillOriginY: CGFloat
        if belowPillY < screenFrame.minY + margin {
            flippedAbove = true
            pillOriginY = min(floor(anchorScreenRect.maxY + 6.0), screenFrame.maxY - margin - pillH)
        } else {
            flippedAbove = false
            pillOriginY = belowPillY
        }

        let panelFrame = NSRect(
            x: pillOriginX - shadowPad,
            y: pillOriginY - shadowPad,
            width: totalW,
            height: totalH
        )

        panel.setFrame(panelFrame, display: false)
        hostView.frame = NSRect(origin: .zero, size: panelFrame.size)

        contentLayer.removeAllAnimations()
        appearance.performAsCurrentDrawingAppearance {
            let isDark = appearance.isDarkAppearance
            CATransaction.begin()
            CATransaction.setDisableActions(true)

            contentLayer.bounds = CGRect(origin: .zero, size: panelFrame.size)
            let anchorX = min(max((anchorScreenRect.midX - panelFrame.minX) / panelFrame.width, 0.15), 0.85)
            let anchorY: CGFloat = flippedAbove ? 0.0 : 1.0
            contentLayer.anchorPoint = CGPoint(x: anchorX, y: anchorY)
            contentLayer.position = CGPoint(x: panelFrame.width * anchorX, y: panelFrame.height * anchorY)

            pillLayer.frame = CGRect(x: shadowPad, y: shadowPad, width: pillW, height: pillH)
            pillLayer.backgroundColor = isDark
                ? NSColor(srgbRed: 0.165, green: 0.175, blue: 0.195, alpha: 0.98).cgColor
                : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.98).cgColor
            pillLayer.borderColor = SuttoTheme.segmentedPillBorder.cgColor
            pillLayer.shadowOpacity = isDark ? 0.45 : 0.16

            titleLayer.contentsScale = scale
            titleLayer.string = title
            titleLayer.foregroundColor = SuttoTheme.primaryInk.cgColor
            titleLayer.frame = CGRect(
                x: shadowPad + padX,
                y: shadowPad + floor((pillH - titleH) * 0.5) - 0.5,
                width: titleW + 2,
                height: titleH
            )

            if let cleanShortcut, let keySize {
                keycapBgLayer.isHidden = false
                keycapTextLayer.isHidden = false
                keycapBgLayer.backgroundColor = SuttoTheme.segmentedTrack.cgColor
                keycapBgLayer.borderColor = SuttoTheme.hairlineSeparator.cgColor
                let keyBox = CGRect(
                    x: shadowPad + padX + titleW + gap,
                    y: shadowPad + floor((pillH - keyH) * 0.5),
                    width: keyW,
                    height: keyH
                )
                keycapBgLayer.frame = keyBox
                keycapTextLayer.contentsScale = scale
                keycapTextLayer.string = cleanShortcut
                keycapTextLayer.foregroundColor = SuttoTheme.secondaryInk.cgColor
                let keyTextH = ceil(keySize.height)
                keycapTextLayer.frame = CGRect(
                    x: keyBox.minX,
                    y: keyBox.minY + floor((keyH - keyTextH) * 0.5) - 0.5,
                    width: keyW,
                    height: keyTextH
                )
            } else {
                keycapBgLayer.isHidden = true
                keycapTextLayer.isHidden = true
            }

            contentLayer.opacity = 1.0
            contentLayer.transform = CATransform3DIdentity
            CATransaction.commit()
        }

        if panel.parent !== parentWindow {
            panel.parent?.removeChildWindow(panel)
            parentWindow.addChildWindow(panel, ordered: .above)
        }
        panel.orderFront(nil)
        isShown = true

        if !instant {
            let opacityAnim = CABasicAnimation(keyPath: "opacity")
            opacityAnim.fromValue = Float(0.0)
            opacityAnim.toValue = Float(1.0)
            opacityAnim.duration = 0.14
            opacityAnim.timingFunction = SuttoTheme.easeOutTimingFunction
            contentLayer.add(opacityAnim, forKey: "suttoTooltipEnterOpacity")

            if !SuttoTheme.shouldReduceMotion {
                var startT = CATransform3DMakeTranslation(0, flippedAbove ? -3.0 : 3.0, 0)
                startT = CATransform3DScale(startT, 0.95, 0.95, 1.0)
                let transformAnim = CABasicAnimation(keyPath: "transform")
                transformAnim.fromValue = NSValue(caTransform3D: startT)
                transformAnim.toValue = NSValue(caTransform3D: CATransform3DIdentity)
                transformAnim.duration = 0.14
                transformAnim.timingFunction = SuttoTheme.easeOutTimingFunction
                contentLayer.add(transformAnim, forKey: "suttoTooltipEnterTransform")
            }
        }
    }
}
