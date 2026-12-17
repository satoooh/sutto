import AppKit
import SuttoCore
import WebKit

extension BenchAndCaptureRunner {
    static func runScreenshotCapture(outputDirectory: String) {
        guard let (doc, wc) = primaryDocumentAndWindowController() else {
            exit(1)
        }

        let outURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        let sampleMarkdown = """
        # 週末の実験メモ

        キャッシュのヒット率と応答時間を整理しておく。[計測スクリプト](https://github.com/satoooh/sutto)と同じ条件で再実行する。

        > [!TIP]
        > ローカル SSD 上の Release ビルドで 30 回計測し、中央値と p95 を残す。

        - [x] UTF-8 と改行コードの往復テストを通す
        - [x] オフライン環境で数式と図の描画を確認する

        ```mermaid
        flowchart LR
            A["入力"] --> B["差分解析"]
            B --> C["部分更新"]
            C --> D["表示"]
        ```

        目標の応答時間は $t_{\\text{p95}} \\le 16.7\\text{ ms}$（60 Hz で 1 フレーム以内）。

        $$
        \\text{speedup} = \\frac{t_{\\text{full}}}{t_{\\text{incremental}}}
        $$

        ```swift
        let median = samples.sorted()[samples.count / 2]
        print(String(format: "p50 = %.2f ms", median))
        ```
        """

        withIsolatedBenchEnvironment(
            suitePrefix: "sutto.screenshots",
            tempDirPrefix: "sutto-shots",
            errorPrefix: "SUTTO_SCREENSHOTS_ERROR",
            initialPreferences: AppPreferences.defaults
        ) { env in
            updateExtensions {
                $0 = ExtensionSettings(githubAlertsEnabled: true, texMathEnabled: true, mermaidEnabled: true)
            }

            let sampleFile = env.tempDir.appendingPathComponent("notes.md")
            try? sampleMarkdown.write(to: sampleFile, atomically: true, encoding: .utf8)
            try? doc.read(from: sampleFile, ofType: "net.daringfireball.markdown")
            doc.fileURL = sampleFile
            doc.updateChangeCount(.changeCleared)
            wc.synchronizeWindowTitleWithDocumentName()

            guard let window = wc.window else { return 1 }

            window.setContentSize(NSSize(width: 1180, height: 870))
            window.center()
            window.appearance = NSAppearance(named: .aqua)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)

            wc.toggleSplitView(nil)
            let splitLightOK = await captureShowcaseShot(
                window: window, wc: wc, expectDark: false, scrollEditor: true, delayMs: 250,
                to: outURL.appendingPathComponent("sutto-split-light.png")
            )

            window.appearance = NSAppearance(named: .darkAqua)
            wc.markdownPreview.updateAppearance(isDark: true)
            let splitDarkOK = await captureShowcaseShot(
                window: window, wc: wc, expectDark: true, scrollEditor: true, delayMs: 450,
                to: outURL.appendingPathComponent("sutto-split-dark.png")
            )

            window.appearance = NSAppearance(named: .aqua)
            wc.markdownPreview.updateAppearance(isDark: false)
            wc.togglePreview(nil)
            window.setContentSize(NSSize(width: 900, height: 870))
            window.center()
            let previewLightOK = await captureShowcaseShot(
                window: window, wc: wc, expectDark: false, scrollEditor: false, delayMs: 450,
                to: outURL.appendingPathComponent("sutto-preview-light.png")
            )

            var settingsShotsOK = false
            if let appDelegate = NSApp.delegate as? AppDelegate {
                appDelegate.openSettings(nil)
                if let settingsWC = appDelegate.settingsWindowControllerForTesting,
                   let sWin = settingsWC.window
                {
                    let shots: [(NSAppearance.Name, SuttoSettingsWindowController.SettingsTab, String)] = [
                        (.aqua, .general, "sutto-settings-light.png"),
                        (.darkAqua, .general, "sutto-settings-dark.png"),
                        (.darkAqua, .preview, "sutto-settings-preview-dark.png"),
                        (.darkAqua, .system, "sutto-settings-system-dark.png")
                    ]
                    var allSettingsCaptured = true
                    for (appearanceName, tab, filename) in shots {
                        sWin.appearance = NSAppearance(named: appearanceName)
                        settingsWC.selectTab(tab, animated: false)
                        sWin.displayIfNeeded()
                        await sleepMs(150)
                        let captured = await captureWindowPNG(window: sWin, webView: nil, to: outURL.appendingPathComponent(filename))
                        allSettingsCaptured = allSettingsCaptured && captured
                    }
                    sWin.close()
                    settingsShotsOK = allSettingsCaptured
                }
            }

            let allOK = splitLightOK && splitDarkOK && previewLightOK && settingsShotsOK
            print("SUTTO_SCREENSHOTS split_light=\(splitLightOK) split_dark=\(splitDarkOK) preview_light=\(previewLightOK) settings=\(settingsShotsOK) out=\(outURL.path)")
            return allOK ? 0 : 1
        }
    }

    private static func captureShowcaseShot(
        window: NSWindow,
        wc: SuttoWindowController,
        expectDark: Bool,
        scrollEditor: Bool,
        delayMs: UInt64,
        to url: URL
    ) async -> Bool {
        let ready = await waitForShowcaseRender(wc: wc, expectDark: expectDark)
        if scrollEditor {
            wc.textView.scroll(NSPoint(x: 0, y: -80))
        }
        _ = try? await wc.markdownPreview.webView?.evaluateJavaScript("window.scrollTo(0, 0);")
        window.displayIfNeeded()
        await sleepMs(delayMs)
        guard ready else { return false }
        return await captureWindowPNG(window: window, webView: wc.markdownPreview.webView, to: url)
    }

    private static func waitForShowcaseRender(wc: SuttoWindowController, expectDark: Bool) async -> Bool {
        let targetTheme = expectDark ? "dark" : "light"
        return await waitUntil(attempts: 45, intervalMs: 120) {
            await evalPreviewBool(wc, """
                (() => {
                    const theme = document.documentElement.getAttribute('data-theme');
                    if (theme !== '\(targetTheme)') return false;
                    const alerts = document.querySelectorAll('.sutto-alert').length;
                    const katex = document.querySelectorAll('.katex').length;
                    const mmd = document.querySelector('.sutto-mermaid-block');
                    const mmdKey = (mmd && mmd.dataset && mmd.dataset.renderedMermaidKey) || '';
                    const hasSvg = Boolean(mmd && mmd.querySelector('svg'));
                    return alerts >= 1 && katex >= 2 && hasSvg && mmdKey.startsWith('\(targetTheme):');
                })()
                """)
        }
    }

    static func captureWindowPNG(window: NSWindow, webView: WKWebView?, to url: URL) async -> Bool {
        guard let themeFrame = window.contentView?.superview else { return false }
        let frameSize = themeFrame.bounds.size
        let scale: CGFloat = 2.0
        let pad: CGFloat = 24.0
        let canvasW = frameSize.width + pad * 2
        let canvasH = frameSize.height + pad * 2
        let pxW = Int(canvasW * scale)
        let pxH = Int(canvasH * scale)

        guard let baseRep = themeFrame.bitmapImageRepForCachingDisplay(in: themeFrame.bounds) else {
            return false
        }
        themeFrame.cacheDisplay(in: themeFrame.bounds, to: baseRep)

        var webSnapshot: NSImage?
        var webRectInTheme: NSRect = .zero
        if let webView, !webView.isHiddenOrHasHiddenAncestor, webView.bounds.width > 10, webView.bounds.height > 10 {
            let config = WKSnapshotConfiguration()
            config.rect = webView.bounds
            config.snapshotWidth = NSNumber(value: Double(webView.bounds.width))
            webRectInTheme = webView.convert(webView.bounds, to: themeFrame)
            webSnapshot = try? await webView.takeSnapshot(configuration: config)
            if webSnapshot == nil {
                return false
            }
        }

        guard let finalRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return false
        }
        finalRep.size = NSSize(width: canvasW, height: canvasH)

        NSGraphicsContext.saveGraphicsState()
        guard let ctx = NSGraphicsContext(bitmapImageRep: finalRep) else {
            NSGraphicsContext.restoreGraphicsState()
            return false
        }
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high

        let windowRect = NSRect(x: pad, y: pad, width: frameSize.width, height: frameSize.height)
        let windowPath = NSBezierPath(roundedRect: windowRect, xRadius: 15.0, yRadius: 15.0)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.shadowOffset = NSSize(width: 0, height: -8)
        shadow.shadowBlurRadius = 18
        shadow.set()
        NSColor.windowBackgroundColor.setFill()
        windowPath.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        windowPath.addClip()
        baseRep.draw(in: windowRect)
        if let webSnapshot {
            let destWebRect = NSRect(
                x: pad + webRectInTheme.origin.x,
                y: pad + webRectInTheme.origin.y,
                width: webRectInTheme.width,
                height: webRectInTheme.height
            )
            webSnapshot.draw(in: destWebRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            // Re-composite floating titlebar/toolbar siblings above full-size WKWebView snapshot
            for subview in themeFrame.subviews where subview !== window.contentView && !subview.isHidden {
                let subRect = subview.frame
                guard subRect.width > 0, subRect.height > 0,
                      let subRep = subview.bitmapImageRepForCachingDisplay(in: subview.bounds)
                else { continue }
                subview.cacheDisplay(in: subview.bounds, to: subRep)
                let destSub = NSRect(
                    x: pad + subRect.origin.x,
                    y: pad + subRect.origin.y,
                    width: subRect.width,
                    height: subRect.height
                )
                subRep.draw(in: destSub, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        let isDark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let borderColor = isDark
            ? NSColor.white.withAlphaComponent(0.14)
            : NSColor.black.withAlphaComponent(0.12)
        borderColor.setStroke()
        windowPath.lineWidth = 1.0
        windowPath.stroke()

        NSGraphicsContext.restoreGraphicsState()

        guard let pngData = finalRep.representation(using: .png, properties: [:]) else {
            return false
        }
        do {
            try pngData.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
