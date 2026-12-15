import AppKit
import QuartzCore
import SuttoCore
import WebKit

private final class SaveDelegateProbe: NSObject {
    var didCallback = false
    var didSaveResult = false

    @objc func document(_ doc: NSDocument, didSave: Bool, contextInfo: UnsafeMutableRawPointer?) {
        didCallback = true
        didSaveResult = didSave
    }
}

@MainActor
enum BenchAndCaptureRunner {
    static func runTypingLatencyBenchmark(windowController wc: SuttoWindowController) {
        let sampleUnit = """
        ## 日本語入力フレーム応答ベンチマーク

        スッと開いてすぐ書ける。**強調**と*斜体*と`code()`と[リンク](https://example.com)。
        日本語の変換や長文編集でも 1 フレーム以内に描画を完了します。

        - 項目 1
        - 項目 2

        """
        var text = "# Typing Latency 100 KiB Benchmark\n\n"
        while text.utf8.count < 102_400 {
            text.append(sampleUnit)
        }
        wc.loadInitialText(text)
        let bytesCount = text.utf8.count

        let window = wc.window
        window?.makeKeyAndOrderFront(nil)
        window?.displayIfNeeded()

        let refreshHz = max(60, window?.screen?.maximumFramesPerSecond ?? 60)
        let frameBudgetMs = 1000.0 / Double(refreshHz)
        let chars = ["あ", "い", "う", "え", "お", "漢", "字", "a", "b", " "]

        func measureBurst(count: Int, intervalNs: UInt64) async -> [Double] {
            var samples: [Double] = []
            samples.reserveCapacity(count)
            wc.textView.setSelectedRange(NSRange(location: 38, length: 0))
            for i in 0..<(count + 5) {
                let ch = chars[i % chars.count]
                let loc = 38 + (i % 20)
                let t0 = DispatchTime.now().uptimeNanoseconds
                wc.textView.insertText(ch, replacementRange: NSRange(location: loc, length: 0))
                CATransaction.flush()
                window?.displayIfNeeded()
                let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000.0
                if i >= 5 {
                    samples.append(elapsedMs)
                }
                if intervalNs > 0 {
                    try? await Task.sleep(nanoseconds: intervalNs)
                }
            }
            return samples
        }

        Task { @MainActor in
            let editorSamples = await measureBurst(count: 60, intervalNs: 5_000_000)

            var splitReady = false
            wc.markdownPreview.onPatchApplied = { _, _ in
                splitReady = true
            }
            wc.toggleSplitView(nil)
            for _ in 0..<100 {
                if splitReady { break }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            try? await Task.sleep(nanoseconds: 100_000_000)

            let splitSamples = await measureBurst(count: 60, intervalNs: 16_000_000)

            let editorSorted = editorSamples.sorted()
            let splitSorted = splitSamples.sorted()
            let edP50 = percentile(editorSorted, 0.50)
            let edP95 = percentile(editorSorted, 0.95)
            let edMax = editorSorted.last ?? 0
            let spP50 = percentile(splitSorted, 0.50)
            let spP95 = percentile(splitSorted, 0.95)
            let spMax = splitSorted.last ?? 0
            let isTK2 = wc.textView.isUsingTextKit2
            let pass = splitReady && isTK2 && edP95 <= frameBudgetMs && spP95 <= frameBudgetMs

            print(String(
                format: "SUTTO_TYPING_BENCH bytes=%d refresh_hz=%d frame_budget_ms=%.2f editor_p50_ms=%.3f editor_p95_ms=%.3f editor_max_ms=%.3f split_p50_ms=%.3f split_p95_ms=%.3f split_max_ms=%.3f textkit2=%@ verdict=%@",
                bytesCount, refreshHz, frameBudgetMs,
                edP50, edP95, edMax,
                spP50, spP95, spMax,
                isTK2 ? "true" : "false",
                pass ? "PASS" : "FAIL"
            ))
            fflush(stdout)
            exit(pass ? 0 : 1)
        }
    }

    static func runGUIEndToEndVerification(document doc: SuttoDocument, windowController wc: SuttoWindowController) {
        let suiteName = "sutto.e2e.gui.\(UUID().uuidString)"
        if let benchDefaults = UserDefaults(suiteName: suiteName) {
            ExtensionSettingsStore.activeDefaults = benchDefaults
        }
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-e2e-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let cleanupAndExit: (Int32) -> Void = { code in
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
            fflush(stdout)
            fflush(stderr)
            exit(code)
        }

        Task { @MainActor in
            wc.window?.makeKeyAndOrderFront(nil)

            // 1. Japanese IME composition defers Cmd+R togglePreview until commit
            wc.loadInitialText("初期文 ")
            let endLoc = (wc.textView.string as NSString).length
            wc.textView.setSelectedRange(NSRange(location: endLoc, length: 0))
            wc.textView.setMarkedText("かんじ", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            let markedActive1 = wc.textView.hasMarkedText()
            wc.togglePreview(nil)
            let deferredPreview = wc.currentDisplayMode == .editor
            wc.textView.insertText("漢字", replacementRange: NSRange(location: NSNotFound, length: 0))
            let committedPreview = !wc.textView.hasMarkedText() && wc.currentDisplayMode == .preview
            let imePreviewOK = markedActive1 && deferredPreview && committedPreview
            wc.togglePreview(nil)

            // 2. Japanese IME composition defers Cmd+S AND save(withDelegate:) still fires callback(false)
            let saveURL = tempDir.appendingPathComponent("e2e-doc.md")
            var initialSaveErr: Error?
            await withCheckedContinuation { cont in
                doc.save(to: saveURL, ofType: "net.daringfireball.markdown", for: .saveOperation) { err in
                    initialSaveErr = err
                    cont.resume()
                }
            }
            let loc2 = (wc.textView.string as NSString).length
            wc.textView.setSelectedRange(NSRange(location: loc2, length: 0))
            wc.textView.setMarkedText("へんかん", selectedRange: NSRange(location: 4, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))

            let delegateProbe = SaveDelegateProbe()
            doc.save(
                withDelegate: delegateProbe,
                didSave: #selector(SaveDelegateProbe.document(_:didSave:contextInfo:)),
                contextInfo: nil
            )
            try? await Task.sleep(nanoseconds: 100_000_000)
            let delegateNotDropped = delegateProbe.didCallback && !delegateProbe.didSaveResult
            let diskDuringIME = (try? String(contentsOf: saveURL, encoding: .utf8)) ?? ""
            let notSavedDuringIME = !diskDuringIME.contains("へんかん")

            wc.textView.insertText("変換", replacementRange: NSRange(location: NSNotFound, length: 0))
            try? await Task.sleep(nanoseconds: 250_000_000)
            let diskAfterCommit = (try? String(contentsOf: saveURL, encoding: .utf8)) ?? ""
            let savedAfterCommit = diskAfterCommit.contains("変換") && !doc.isDocumentEdited
            let imeSaveOK = (initialSaveErr == nil) && delegateNotDropped && notSavedDuringIME && savedAfterCommit

            // 3. External modification shows ONLY Sutto's single conflict sheet (not AppKit's "Save Anyway")
            let externalBody = "# External App Edit\n"
            try? externalBody.write(to: saveURL, atomically: true, encoding: .utf8)
            let futureDate = Date().addingTimeInterval(3.0)
            try? FileManager.default.setAttributes([.modificationDate: futureDate], ofItemAtPath: saveURL.path)

            wc.textView.insertText("\nLocal edit", replacementRange: NSRange(location: (wc.textView.string as NSString).length, length: 0))
            doc.save(nil)
            try? await Task.sleep(nanoseconds: 250_000_000)

            var externalSingleSheetOK = false
            if let window = wc.window, let sheet = window.attachedSheet {
                let buttonTitles = collectButtonTitles(in: sheet.contentView)
                let hasReload = buttonTitles.contains { $0.contains("Reload") || $0.contains("再読み込み") }
                let hasSaveAnyway = buttonTitles.contains { $0.contains("Save Anyway") || $0.contains("このまま保存") }
                let diskIntact = (try? String(contentsOf: saveURL, encoding: .utf8)) == externalBody
                externalSingleSheetOK = hasReload && !hasSaveAnyway && diskIntact
                window.endSheet(sheet, returnCode: .alertFirstButtonReturn)
                try? await Task.sleep(nanoseconds: 120_000_000)
            }

            // 4. Real #fragment link click navigates via WKNavigationDelegate to Japanese heading
            var longDoc = "# Top Heading\n\n[Jump to target](#日本語ターゲット)\n\n"
            for i in 0..<35 {
                longDoc.append("段落 \(i): 長文ドキュメントのスクロール検証用テキストです。十分な高さを確保します。\n\n")
            }
            longDoc.append("## 日本語ターゲット\n\n到達先段落。\n")
            wc.loadInitialText(longDoc)
            wc.togglePreview(nil)
            try? await Task.sleep(nanoseconds: 650_000_000)

            let anchorClicked: Bool = await evalJSBool(
                webView: wc.markdownPreview.webView,
                script: "(() => { const a = document.querySelector('a[href^=\"#\"]'); if (!a) return false; a.click(); return true; })()"
            )
            try? await Task.sleep(nanoseconds: 550_000_000)
            let scrollY = await evalJSDouble(webView: wc.markdownPreview.webView, script: "window.scrollY")
            let fragmentScrollOK = anchorClicked && scrollY > 200.0

            // 5. Native Mermaid hang watchdog + heading survival + cached SVG label fidelity
            let watchdogDocID = UUID()
            let watchdogController = MarkdownPreviewController(
                documentID: watchdogDocID,
                mermaidWatchdog: MermaidWatchdogPolicy(renderTimeoutSeconds: 0.4, probeTimeoutSeconds: 0.25)
            )
            let watchdogWindow = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 700, height: 520),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            watchdogController.containerView.frame = watchdogWindow.contentView?.bounds ?? .zero
            watchdogWindow.contentView?.addSubview(watchdogController.containerView)

            let mmdMarkdown = """
            # sutto-mmd-1

            # dsutto-mmd-1

            ```mermaid
            flowchart LR
              A["#SuttoMmd-1"] --> B[Healthy]
            ```

            ```mermaid
            flowchart LR
              C[Target] --> D[Freeze]
            ```
            """
            let settings = ExtensionSettings(githubAlertsEnabled: false, texMathEnabled: false, mermaidEnabled: true)
            let rendered = MarkdownRenderer.render(mmdMarkdown, settings: settings)
            let codeBlocks = rendered.blocks.filter { $0.kind == .code }
            let hungHash = codeBlocks.count >= 2 ? String(codeBlocks[1].contentHash, radix: 16) : ""
            let output = PreviewRenderOutput(
                documentID: watchdogDocID,
                baseGeneration: 0,
                generation: 1,
                settings: settings,
                rendered: rendered,
                patch: BlockDiffPatch(hunks: []),
                isFullRefresh: true,
                renderDurationMs: 0.1
            )

            watchdogController.ensureWebViewCreated(isDark: false, zoomScale: 1.0)
            watchdogController.applyRenderOutput(output)

            // Wait until both real Mermaid diagrams actually render SVG (prevents vacuous pass if assets missing)
            var preControlRendered = false
            for _ in 0..<30 {
                try? await Task.sleep(nanoseconds: 120_000_000)
                let (_, svgs) = await fetchMermaidCounts(controller: watchdogController)
                if svgs == 2 {
                    preControlRendered = true
                    break
                }
            }

            let headingsSurvived = await evalJSBool(
                webView: watchdogController.webView,
                script: "Boolean(document.getElementById('sutto-mmd-1') && document.getElementById('dsutto-mmd-1'))"
            )

            var triggeredHash: String?
            watchdogController.onMermaidWatchdogTriggered = { hash in
                triggeredHash = hash
            }

            let freezeScript = """
            window.webkit.messageHandlers.sutto.postMessage({ type: 'mermaidStart', hash: hash });
            setTimeout(() => {
                const until = performance.now() + 950;
                while (performance.now() < until) {}
            }, 30);
            """
            watchdogController.webView?.callAsyncJavaScript(
                freezeScript,
                arguments: ["hash": hungHash],
                in: nil,
                in: .page,
                completionHandler: nil
            )

            var recovered = false
            for _ in 0..<35 {
                try? await Task.sleep(nanoseconds: 120_000_000)
                if watchdogController.mermaidWatchdogRecoveryCount == 1 {
                    let (fb, svgs) = await fetchMermaidCounts(controller: watchdogController)
                    if fb == 1 && svgs == 1 {
                        recovered = true
                        break
                    }
                }
            }

            let labelPreserved = await evalJSBool(
                webView: watchdogController.webView,
                script: "(() => { const svg = document.querySelector('.sutto-mermaid-block svg'); return Boolean(svg && svg.textContent && svg.textContent.includes('#SuttoMmd-1')); })()"
            )
            let watchdogRecoveryOK = preControlRendered
                && headingsSurvived
                && recovered
                && triggeredHash == hungHash
                && watchdogController.nativeShellLoadCount == 2
                && labelPreserved
            watchdogController.cleanupOnClose()
            watchdogWindow.close()

            // 6. Mode switcher accessibility
            let toolbarItems = wc.window?.toolbar?.items ?? []
            let modeView = toolbarItems.compactMap { $0.view as? SuttoModeControl }.first
            let a11yChildren = (modeView?.accessibilityChildren() as? [NSAccessibilityElement]) ?? []
            let a11yOK = modeView?.accessibilityRole() == .radioGroup
                && a11yChildren.count == 3
                && a11yChildren.allSatisfy { $0.accessibilityRole() == .radioButton && !$0.accessibilityFrame().isEmpty }

            let pass = imePreviewOK && imeSaveOK && externalSingleSheetOK && fragmentScrollOK && watchdogRecoveryOK && a11yOK
            print("SUTTO_E2E_GUI ime_preview=\(imePreviewOK) ime_save=\(imeSaveOK) external_single_sheet=\(externalSingleSheetOK) fragment_scroll=\(fragmentScrollOK) scroll_y=\(String(format: "%.1f", scrollY)) watchdog_recovery=\(watchdogRecoveryOK) headings_survived=\(headingsSurvived) a11y=\(a11yOK) verdict=\(pass ? "PASS" : "FAIL")")
            cleanupAndExit(pass ? 0 : 1)
        }
    }

    static func runScreenshotCapture(outputDirectory: String, document doc: SuttoDocument, windowController wc: SuttoWindowController) {
        let suiteName = "sutto.screenshots.\(UUID().uuidString)"
        if let benchDefaults = UserDefaults(suiteName: suiteName) {
            ExtensionSettingsStore.activeDefaults = benchDefaults
        }
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-shots-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let outURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        let cleanupAndExit: (Int32) -> Void = { code in
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
            fflush(stdout)
            fflush(stderr)
            exit(code)
        }

        let showcaseMarkdown = """
        # Sutto（スッと）

        **開いて、すぐ書く。ひと押しで読む。** — [GitHub Releases](https://github.com/satoooh/sutto/releases)

        > [!TIP]
        > `⌘R` で編集とプレビューを往復、`⇧⌘R` で左右分割に切替。IME 変換や選択範囲、Undo 履歴を保ちます。

        - [x] TextKit 2 ネイティブ編集・UTF-8 BOM / 改行の完全保持
        - [x] MD4C 差分解析 + ローカルオフライン拡張（Alerts / KaTeX / Mermaid）

        ```mermaid
        flowchart LR
            A["TextKit 2"] --> B["MD4C 差分解析"]
            B --> C["DOM 最小パッチ"]
            C --> D["プレビュー"]
        ```

        60 Hz の入力予算は $T_{\\text{frame}} = \\frac{1000}{60} \\approx 16.7\\text{ ms}$。

        $$
        \\Delta t_{\\text{p95}} = \\text{percentile}_{95}\\bigl(t_{\\text{draw}} - t_{\\text{input}}\\bigr) \\le T_{\\text{frame}}
        $$

        ```swift
        let doc = MarkdownRenderer.render(source, settings: .defaults)
        let patch = BlockDiffer.diff(old: previous.blocks, new: doc.blocks)
        ```
        """

        Task { @MainActor in
            let store = ExtensionSettingsStore()
            store.save(ExtensionSettings(githubAlertsEnabled: true, texMathEnabled: true, mermaidEnabled: true))
            NotificationCenter.default.post(name: AppDelegate.extensionSettingsDidChangeNotification, object: nil)

            let sampleFile = tempDir.appendingPathComponent("Sutto-Showcase.md")
            try? showcaseMarkdown.write(to: sampleFile, atomically: true, encoding: .utf8)
            try? doc.read(from: sampleFile, ofType: "net.daringfireball.markdown")
            doc.fileURL = sampleFile
            doc.updateChangeCount(.changeCleared)
            wc.synchronizeWindowTitleWithDocumentName()

            guard let window = wc.window else {
                cleanupAndExit(1)
                return
            }

            window.setContentSize(NSSize(width: 1180, height: 870))
            window.center()
            window.appearance = NSAppearance(named: .aqua)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)

            wc.toggleSplitView(nil)
            let readyLight = await waitForShowcaseRender(wc: wc, expectDark: false)
            wc.textView.scroll(.zero)
            _ = try? await wc.markdownPreview.webView?.evaluateJavaScript("window.scrollTo(0, 0);")
            window.displayIfNeeded()
            try? await Task.sleep(nanoseconds: 250_000_000)

            let splitLightOK: Bool
            if readyLight {
                splitLightOK = await captureWindowPNG(
                    window: window,
                    webView: wc.markdownPreview.webView,
                    to: outURL.appendingPathComponent("sutto-split-light.png")
                )
            } else {
                splitLightOK = false
            }

            window.appearance = NSAppearance(named: .darkAqua)
            wc.markdownPreview.updateAppearance(isDark: true)
            let readyDark = await waitForShowcaseRender(wc: wc, expectDark: true)
            wc.textView.scroll(.zero)
            _ = try? await wc.markdownPreview.webView?.evaluateJavaScript("window.scrollTo(0, 0);")
            window.displayIfNeeded()
            try? await Task.sleep(nanoseconds: 450_000_000)

            let splitDarkOK: Bool
            if readyDark {
                splitDarkOK = await captureWindowPNG(
                    window: window,
                    webView: wc.markdownPreview.webView,
                    to: outURL.appendingPathComponent("sutto-split-dark.png")
                )
            } else {
                splitDarkOK = false
            }

            window.appearance = NSAppearance(named: .aqua)
            wc.markdownPreview.updateAppearance(isDark: false)
            wc.togglePreview(nil)
            window.setContentSize(NSSize(width: 900, height: 870))
            window.center()
            let readyPreview = await waitForShowcaseRender(wc: wc, expectDark: false)
            _ = try? await wc.markdownPreview.webView?.evaluateJavaScript("window.scrollTo(0, 0);")
            window.displayIfNeeded()
            try? await Task.sleep(nanoseconds: 450_000_000)

            let previewLightOK: Bool
            if readyPreview {
                previewLightOK = await captureWindowPNG(
                    window: window,
                    webView: wc.markdownPreview.webView,
                    to: outURL.appendingPathComponent("sutto-preview-light.png")
                )
            } else {
                previewLightOK = false
            }

            let allOK = splitLightOK && splitDarkOK && previewLightOK
            print("SUTTO_SCREENSHOTS split_light=\(splitLightOK) split_dark=\(splitDarkOK) preview_light=\(previewLightOK) out=\(outURL.path)")
            cleanupAndExit(allOK ? 0 : 1)
        }
    }

    private static func waitForShowcaseRender(wc: SuttoWindowController, expectDark: Bool) async -> Bool {
        let targetTheme = expectDark ? "dark" : "light"
        for _ in 0..<45 {
            try? await Task.sleep(nanoseconds: 120_000_000)
            let ready = await evalJSBool(
                webView: wc.markdownPreview.webView,
                script: """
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
                """
            )
            if ready {
                return true
            }
        }
        return false
    }

    private static func captureWindowPNG(window: NSWindow, webView: WKWebView?, to url: URL) async -> Bool {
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
            webSnapshot = await withCheckedContinuation { cont in
                webView.takeSnapshot(with: config) { image, _ in
                    cont.resume(returning: image)
                }
            }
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
        let cornerRadius: CGFloat = 15.0
        let windowPath = NSBezierPath(roundedRect: windowRect, xRadius: cornerRadius, yRadius: cornerRadius)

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

    private static func fetchMermaidCounts(controller: MarkdownPreviewController) async -> (Int, Int) {
        await withCheckedContinuation { cont in
            controller.fetchMetrics { dict in
                let fb = dict?["mermaidFallbackCount"] as? Int ?? 0
                let svgs = dict?["mermaidSvgCount"] as? Int ?? 0
                cont.resume(returning: (fb, svgs))
            }
        }
    }

    private static func evalJSBool(webView: WKWebView?, script: String) async -> Bool {
        guard let webView else { return false }
        return await withCheckedContinuation { cont in
            webView.evaluateJavaScript(script) { val, _ in
                cont.resume(returning: (val as? Bool) ?? false)
            }
        }
    }

    private static func evalJSDouble(webView: WKWebView?, script: String) async -> Double {
        guard let webView else { return 0 }
        return await withCheckedContinuation { cont in
            webView.evaluateJavaScript(script) { val, _ in
                cont.resume(returning: (val as? Double) ?? 0)
            }
        }
    }

    private static func collectButtonTitles(in view: NSView?) -> [String] {
        guard let view else { return [] }
        var out: [String] = []
        if let btn = view as? NSButton, !btn.title.isEmpty {
            out.append(btn.title)
        }
        for sub in view.subviews {
            out.append(contentsOf: collectButtonTitles(in: sub))
        }
        return out
    }

    private static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let idx = min(sorted.count - 1, max(0, Int(ceil(p * Double(sorted.count))) - 1))
        return sorted[idx]
    }
}
