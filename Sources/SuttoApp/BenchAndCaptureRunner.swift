import AppKit
import AVFoundation
import PDFKit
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
        guard let benchDefaults = UserDefaults(suiteName: suiteName) else {
            fputs("SUTTO_E2E_GUI_ERROR: failed to create isolated UserDefaults suite\n", stderr)
            exit(1)
        }
        ExtensionSettingsStore.activeDefaults = benchDefaults
        AppPreferencesStore.activeDefaults = benchDefaults
        let e2ePrefsStore = AppPreferencesStore()
        e2ePrefsStore.save(AppPreferences(
            appearance: .system,
            autosaveEnabled: true,
            loadRemoteMediaEnabled: false
        ))
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-e2e-\(UUID().uuidString)", isDirectory: true)
        let outsideDropDir = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-e2e-drop-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: outsideDropDir, withIntermediateDirectories: true)

        let cleanupAndExit: (Int32) -> Void = { code in
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
            try? FileManager.default.removeItem(at: outsideDropDir)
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
            // Also verify entering Preview at top of a long document lands at scrollY == 0 (not clipped under titlebar)
            var longDoc = "# Top Heading\n\n[Jump to target](#日本語ターゲット)\n\n"
            for i in 0..<35 {
                longDoc.append("段落 \(i): 長文ドキュメントのスクロール検証用テキストです。十分な高さを確保します。\n\n")
            }
            longDoc.append("## 日本語ターゲット\n\n到達先段落。\n")
            wc.loadInitialText(longDoc)
            wc.togglePreview(nil)
            // Immediately zoom BEFORE fresh WKWebView finishes loading to verify first-load zoom replay
            wc.zoomIn(nil)
            try? await Task.sleep(nanoseconds: 650_000_000)
            let computedScale = await evalJSDouble(
                webView: wc.markdownPreview.webView,
                script: "parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--font-scale'))"
            )
            let firstLoadZoomOK = computedScale.map { abs($0 - wc.textView.zoomScale) < 0.02 } ?? false
            wc.resetZoom(nil)
            try? await Task.sleep(nanoseconds: 120_000_000)

            let initialPreviewScrollY = await evalJSDouble(webView: wc.markdownPreview.webView, script: "window.scrollY")
            let docScrollable = await evalJSBool(
                webView: wc.markdownPreview.webView,
                script: "document.documentElement.scrollHeight > window.innerHeight + 100"
            ) ?? false
            let topScrollOK = docScrollable && (initialPreviewScrollY.map { abs($0) <= 1.0 } ?? false)

            let anchorClicked = await evalJSBool(
                webView: wc.markdownPreview.webView,
                script: "(() => { const a = document.querySelector('a[href^=\"#\"]'); if (!a) return false; a.click(); return true; })()"
            ) ?? false
            try? await Task.sleep(nanoseconds: 550_000_000)
            let scrollY = await evalJSDouble(webView: wc.markdownPreview.webView, script: "window.scrollY") ?? -1
            let fragmentScrollOK = anchorClicked && scrollY > 200.0 && topScrollOK

            // 4b. Leading-edge Split mode must never leak IME preedit into Markdown OR Plain-Text preview
            wc.loadInitialText("本文テスト\n")
            wc.toggleSplitView(nil)
            try? await Task.sleep(nanoseconds: 350_000_000)
            let splitBaselineReady = await evalJSBool(
                webView: wc.markdownPreview.webView,
                script: "document.getElementById('sutto-root')?.textContent?.includes('本文テスト') ?? false"
            ) ?? false
            let splitLoc = (wc.textView.string as NSString).length - 1
            wc.textView.setSelectedRange(NSRange(location: splitLoc, length: 0))
            wc.textView.setMarkedText("みかくてい", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            try? await Task.sleep(nanoseconds: 160_000_000)
            let preeditLeaked = await evalJSBool(
                webView: wc.markdownPreview.webView,
                script: "document.getElementById('sutto-root')?.textContent?.includes('みかくてい') ?? false"
            )
            wc.textView.insertText("確定語", replacementRange: NSRange(location: NSNotFound, length: 0))
            try? await Task.sleep(nanoseconds: 200_000_000)
            let committedAppeared = await evalJSBool(
                webView: wc.markdownPreview.webView,
                script: "document.getElementById('sutto-root')?.textContent?.includes('確定語') ?? false"
            ) ?? false
            let imeSplitNoLeakOK = splitBaselineReady && (preeditLeaked == false) && committedAppeared

            // 4c. Plain-text Split mode must also hold IME preedit and resync on commit
            wc.togglePreviewAsMarkdown(nil) // switch to plainText
            wc.loadInitialText("プレーン本文\n")
            try? await Task.sleep(nanoseconds: 100_000_000)
            let plainLoc = (wc.textView.string as NSString).length - 1
            wc.textView.setSelectedRange(NSRange(location: plainLoc, length: 0))
            wc.textView.setMarkedText("みかくてい", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            try? await Task.sleep(nanoseconds: 100_000_000)
            let plainLeaked = wc.plainTextPreviewText?.contains("みかくてい") ?? true
            wc.textView.insertText("確定済", replacementRange: NSRange(location: NSNotFound, length: 0))
            try? await Task.sleep(nanoseconds: 100_000_000)
            let plainCommitted = wc.plainTextPreviewText?.contains("確定済") ?? false
            let imePlainSplitNoLeakOK = !plainLeaked && plainCommitted
            wc.togglePreviewAsMarkdown(nil) // restore Markdown
            wc.toggleSplitView(nil)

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
            ) ?? false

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
            ) ?? false
            let watchdogRecoveryOK = preControlRendered
                && headingsSurvived
                && recovered
                && triggeredHash == hungHash
                && watchdogController.nativeShellLoadCount == 2
                && labelPreserved
            watchdogController.cleanupOnClose()
            watchdogWindow.close()

            // 6. Mode switcher accessibility, 26pt height, and keyboard focus retention without spring animation
            let toolbarItems = wc.window?.toolbar?.items ?? []
            let modeView = toolbarItems.compactMap { $0.view as? SuttoModeControl }.first
            let a11yChildren = (modeView?.accessibilityChildren() as? [NSAccessibilityElement]) ?? []
            let unignored = modeView.map { NSAccessibility.unignoredChildren(from: [$0]) } ?? []
            let selectedA11y = (modeView?.accessibilitySelectedChildren() as? [NSAccessibilityElement]) ?? []
            let a11yOK = (modeView?.isAccessibilityElement() == true)
                && unignored.count == 1
                && (unignored.first as AnyObject?) === modeView
                && modeView?.accessibilityRole() == .radioGroup
                && a11yChildren.count == 3
                && selectedA11y.count == 1
                && a11yChildren.allSatisfy { $0.accessibilityRole() == .radioButton && !$0.accessibilityFrame().isEmpty }
            let height26OK = modeView.map { abs($0.frame.height - 26.0) < 0.5 } ?? false

            var keyboardModeFocusOK = false
            if let modeView, let win = wc.window {
                // Start in Edit mode with focus on modeControl, press Right Arrow twice -> Split -> Preview
                if wc.currentDisplayMode != .editor {
                    wc.togglePreview(nil)
                }
                win.makeFirstResponder(modeView)
                if let rightEvent = NSEvent.keyEvent(
                    with: .keyDown,
                    location: .zero,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: win.windowNumber,
                    context: nil,
                    characters: String(UnicodeScalar(NSRightArrowFunctionKey)!),
                    charactersIgnoringModifiers: String(UnicodeScalar(NSRightArrowFunctionKey)!),
                    isARepeat: false,
                    keyCode: 124
                ) {
                    modeView.keyDown(with: rightEvent)
                    let stayedFocused1 = win.firstResponder === modeView
                    let inSplit = wc.currentDisplayMode.showsPreview && wc.currentDisplayMode != .preview
                    modeView.keyDown(with: rightEvent)
                    let stayedFocused2 = win.firstResponder === modeView
                    let inPreview = wc.currentDisplayMode == .preview
                    keyboardModeFocusOK = stayedFocused1 && inSplit && stayedFocused2 && inPreview
                }
            }

            // 7. Conflict-safe autosave for saved files + silent external-conflict suspension
            if wc.currentDisplayMode != .editor {
                wc.togglePreview(nil)
            }
            let autosaveURL = tempDir.appendingPathComponent("autosave-test.md")
            wc.loadInitialText("Initial line\n")
            await withCheckedContinuation { cont in
                doc.save(to: autosaveURL, ofType: "net.daringfireball.markdown", for: .saveAsOperation) { _ in
                    cont.resume()
                }
            }
            doc.allowAutosaveInAutomatedTests = true
            doc.autosaveIdleDelayOverride = 0.20
            wc.textView.insertText("Autosaved edit\n", replacementRange: NSRange(location: (wc.textView.string as NSString).length, length: 0))
            try? await Task.sleep(nanoseconds: 650_000_000)
            let autosavedDisk = (try? String(contentsOf: autosaveURL, encoding: .utf8)) ?? ""
            let autosaveWroteCleanly = autosavedDisk.contains("Autosaved edit") && !doc.isDocumentEdited
            // Verify Undo still restores pre-autosave text
            doc.undoManager?.undo()
            let undoAfterAutosaveOK = !wc.textView.string.contains("Autosaved edit")
            doc.undoManager?.redo()
            try? await Task.sleep(nanoseconds: 550_000_000)
            // External overwrite while open -> autosave must suspend silently without overwriting disk
            let extContent = "# External Change Must Survive\n"
            try? extContent.write(to: autosaveURL, atomically: true, encoding: .utf8)
            wc.textView.insertText("Conflicting local edit\n", replacementRange: NSRange(location: (wc.textView.string as NSString).length, length: 0))
            wc.textView.breakUndoCoalescing()
            if let wakeEvent = NSEvent.otherEvent(
                with: .applicationDefined,
                location: .zero,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: wc.window?.windowNumber ?? 0,
                context: nil,
                subtype: 0,
                data1: 0,
                data2: 0
            ) {
                NSApp.postEvent(wakeEvent, atStart: false)
            }
            try? await Task.sleep(nanoseconds: 650_000_000)
            let diskStillExternal = (try? String(contentsOf: autosaveURL, encoding: .utf8)) == extContent
            let autosaveConflictSafeOK = diskStillExternal && doc.isAutosaveSuspendedForExternalConflict && doc.isDocumentEdited
            doc.allowAutosaveInAutomatedTests = false
            let autosaveOK = autosaveWroteCleanly && undoAfterAutosaveOK && autosaveConflictSafeOK

            // 8. Settings Appearance switching updates NSApp.appearance and WebView data-theme live
            if wc.currentDisplayMode != .preview {
                wc.togglePreview(nil)
            }
            var prefs = e2ePrefsStore.load()
            prefs.appearance = .dark
            e2ePrefsStore.save(prefs)
            NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
            try? await Task.sleep(nanoseconds: 250_000_000)
            let appDarkOK = NSApp.appearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let webDarkTheme = await evalJSBool(
                webView: wc.markdownPreview.webView,
                script: "document.documentElement.getAttribute('data-theme') === 'dark'"
            ) ?? false

            prefs.appearance = .light
            e2ePrefsStore.save(prefs)
            NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
            try? await Task.sleep(nanoseconds: 250_000_000)
            let appLightOK = NSApp.appearance?.bestMatch(from: [.darkAqua, .aqua]) == .aqua
            let webLightTheme = await evalJSBool(
                webView: wc.markdownPreview.webView,
                script: "document.documentElement.getAttribute('data-theme') === 'light'"
            ) ?? false

            prefs.appearance = .system
            e2ePrefsStore.save(prefs)
            NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
            let appearanceSwitchOK = appDarkOK && webDarkTheme && appLightOK && webLightTheme

            // 9. Drag-and-drop local image/video rendering + outside-dir block + remote media CSP toggle
            // Valid 1x1 PNG bytes
            let tinyPNGBytes = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
            let dropPic = outsideDropDir.appendingPathComponent("dropped-pic.png")
            let dropVid = outsideDropDir.appendingPathComponent("dropped-clip.mp4")
            let unauthorizedPic = outsideDropDir.appendingPathComponent("secret.png")
            try? tinyPNGBytes.write(to: dropPic)
            let wroteMP4 = await writeMinimalValidMP4(to: dropVid)
            try? tinyPNGBytes.write(to: unauthorizedPic)

            wc.loadInitialText("")
            if wc.currentDisplayMode != .split(previousSingle: .editor) && wc.currentDisplayMode != .split(previousSingle: .preview) {
                wc.toggleSplitView(nil)
            }
            wc.handleMediaDropped([dropPic, dropVid], insertionIndex: 0)
            let unauthRel = MediaAttachmentPolicy.markdownPath(for: unauthorizedPic, relativeTo: doc.fileURL)
            wc.textView.insertText("\n![Secret](\(unauthRel))\n![Remote](https://127.0.0.1/pic.png)\n", replacementRange: NSRange(location: (wc.textView.string as NSString).length, length: 0))

            var localImgDecoded = false
            var localVidJS = false
            var blockedStayedPlaceholder = false
            var cspRemoteOffOK = false
            for _ in 0..<30 {
                try? await Task.sleep(nanoseconds: 80_000_000)
                localImgDecoded = await evalJSBool(
                    webView: wc.markdownPreview.webView,
                    script: """
                    (() => {
                        const imgs = Array.from(document.querySelectorAll('img'));
                        if (imgs.length !== 1) return false;
                        return imgs[0].src.startsWith('sutto-asset:///doc-media/') && imgs[0].complete && imgs[0].naturalWidth === 1;
                    })()
                    """
                ) ?? false
                localVidJS = await evalJSBool(
                    webView: wc.markdownPreview.webView,
                    script: """
                    (() => {
                        const vids = Array.from(document.querySelectorAll('video'));
                        return vids.length === 1
                            && vids[0].src.startsWith('sutto-asset:///doc-media/')
                            && vids[0].readyState >= 1
                            && vids[0].videoWidth === 16;
                    })()
                    """
                ) ?? false
                blockedStayedPlaceholder = await evalJSBool(
                    webView: wc.markdownPreview.webView,
                    script: "document.querySelectorAll('.sutto-image-placeholder').length === 2"
                ) ?? false
                cspRemoteOffOK = await evalJSBool(
                    webView: wc.markdownPreview.webView,
                    script: """
                    (() => {
                        const meta = document.querySelector('meta[http-equiv="Content-Security-Policy"]');
                        const c = meta ? meta.getAttribute('content') || '' : '';
                        return c.includes('img-src sutto-asset:;') && !c.includes('https:');
                    })()
                    """
                ) ?? false
                if localImgDecoded && localVidJS && blockedStayedPlaceholder && cspRemoteOffOK {
                    break
                }
            }
            let localVidMounted = wroteMP4 && localVidJS

            // Clear remote image markdown before enabling remote CSP so E2E never makes any network request
            wc.loadInitialText("Plain text check\n")
            prefs = e2ePrefsStore.load()
            prefs.loadRemoteMediaEnabled = true
            e2ePrefsStore.save(prefs)
            NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)

            var cspRemoteOnOK = false
            for _ in 0..<25 {
                try? await Task.sleep(nanoseconds: 80_000_000)
                cspRemoteOnOK = await evalJSBool(
                    webView: wc.markdownPreview.webView,
                    script: """
                    (() => {
                        const meta = document.querySelector('meta[http-equiv="Content-Security-Policy"]');
                        const c = meta ? meta.getAttribute('content') || '' : '';
                        return c.includes('img-src sutto-asset: https:;') && c.includes('media-src sutto-asset: https:;');
                    })()
                    """
                ) ?? false
                if cspRemoteOnOK {
                    break
                }
            }
            let mediaDropAndCSPOK = localImgDecoded && localVidMounted && blockedStayedPlaceholder && cspRemoteOffOK && cspRemoteOnOK

            // 10. Viewport Markdown syntax highlighting (zero dirty/TK1 side-effect) + Smart Markdown Editing
            if wc.currentDisplayMode != .editor {
                wc.togglePreview(nil)
                if wc.currentDisplayMode != .editor {
                    wc.togglePreview(nil)
                }
            }
            let smartURL = tempDir.appendingPathComponent("smart-edit.md")
            doc.undoManager?.removeAllActions()
            wc.loadInitialText("# Title\n\n- First item")
            await withCheckedContinuation { cont in
                doc.save(to: smartURL, ofType: "net.daringfireball.markdown", for: .saveAsOperation) { _ in
                    cont.resume()
                }
            }
            doc.undoManager?.removeAllActions()
            wc.textView.applyViewportSyntaxHighlightNow()
            let hlCleanTK2 = !doc.isDocumentEdited && wc.textView.isUsingTextKit2
            doc.undoManager?.groupsByEvent = false
            doc.undoManager?.beginUndoGrouping()
            wc.textView.setSelectedRange(NSRange(location: (wc.textView.string as NSString).length, length: 0))
            wc.textView.insertNewline(nil)
            doc.undoManager?.endUndoGrouping()
            let listContinuedOK = wc.textView.string == "# Title\n\n- First item\n- "
            doc.undoManager?.beginUndoGrouping()
            wc.textView.setSelectedRange(NSRange(location: 2, length: 5)) // "Title"
            wc.textView.toggleBold(nil)
            doc.undoManager?.endUndoGrouping()
            let boldWrappedOK = wc.textView.string == "# **Title**\n\n- First item\n- "
            doc.undoManager?.undo()
            let boldUndoneOK = wc.textView.string == "# Title\n\n- First item\n- "
            doc.undoManager?.groupsByEvent = true
            let syntaxAndSmartOK = hlCleanTK2 && listContinuedOK && boldWrappedOK && boldUndoneOK

            // 11. Preview interactive task checkbox toggle + offline code syntax highlighting
            let taskCodeMD = """
            - [ ] Buy coffee
            - [x] Ship Sutto

            ```swift
            let answer = 42
            ```
            """
            doc.undoManager?.removeAllActions()
            wc.loadInitialText(taskCodeMD)
            wc.toggleSplitView(nil)
            var codeHighlightedOK = false
            var checkboxReadyOK = false
            for _ in 0..<25 {
                try? await Task.sleep(nanoseconds: 80_000_000)
                codeHighlightedOK = await evalJSBool(
                    webView: wc.markdownPreview.webView,
                    script: "document.querySelectorAll('code[data-highlighted=\"true\"] .tok-kw').length >= 1"
                ) ?? false
                checkboxReadyOK = await evalJSBool(
                    webView: wc.markdownPreview.webView,
                    script: "(() => { const cb = document.querySelector('li.task-list-item input[type=\"checkbox\"]'); return Boolean(cb && !cb.disabled && cb.dataset.taskRelUtf16); })()"
                ) ?? false
                if codeHighlightedOK && checkboxReadyOK { break }
            }
            let clickedTask = await evalJSBool(
                webView: wc.markdownPreview.webView,
                script: "(() => { const cb = document.querySelector('li.task-list-item input[type=\"checkbox\"]'); if (!cb) return false; cb.click(); return true; })()"
            ) ?? false
            var taskToggledEditorOK = false
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 50_000_000)
                if wc.textView.string.contains("- [x] Buy coffee") {
                    taskToggledEditorOK = true
                    break
                }
            }
            wc.textView.breakUndoCoalescing()
            doc.undoManager?.undo()
            let taskUndoOK = wc.textView.string == taskCodeMD
            let taskAndCodeHLOK = codeHighlightedOK && checkboxReadyOK && clickedTask && taskToggledEditorOK && taskUndoOK

            // 12. Clean external file auto-reload (git / external editor atomic replace)
            let reloadURL = tempDir.appendingPathComponent("auto-reload.md")
            doc.undoManager?.removeAllActions()
            wc.loadInitialText("# Before External\n")
            await withCheckedContinuation { cont in
                doc.save(to: reloadURL, ofType: "net.daringfireball.markdown", for: .saveAsOperation) { _ in
                    cont.resume()
                }
            }
            doc.undoManager?.removeAllActions()
            doc.allowAutoReloadInAutomatedTests = true
            let reloadBeforeCount = doc.externalAutoReloadCount
            try? "# Updated Externally\n".write(to: reloadURL, atomically: true, encoding: .utf8)
            var autoReloadOK = false
            for _ in 0..<25 {
                try? await Task.sleep(nanoseconds: 80_000_000)
                if doc.externalAutoReloadCount > reloadBeforeCount
                    && wc.textView.string == "# Updated Externally\n"
                    && !doc.isDocumentEdited
                {
                    autoReloadOK = true
                    break
                }
            }
            doc.allowAutoReloadInAutomatedTests = false

            // 13. Copy as Rich Text / HTML (isolated pasteboard) + Document Stats pill
            let testPB = NSPasteboard.withUniqueName()
            wc.loadInitialText("# Heading\n\nHello **Sutto** ![img](https://example.com/a.png) world.\n")
            wc.copyAsRichText(to: testPB)
            let hasRichHTML = (testPB.data(forType: .html)?.isEmpty == false)
            let hasRichRTF = (testPB.data(forType: .rtf)?.isEmpty == false)
            wc.copyAsHTML(to: testPB)
            let copiedHTMLStr = testPB.string(forType: .string) ?? ""
            let copyHTMLOK = copiedHTMLStr.contains("<strong>Sutto</strong>")
                && copiedHTMLStr.contains("<img src=\"https://example.com/a.png\" alt=\"img\">")
            testPB.releaseGlobally()
            wc.showDocumentStats(nil)
            let exportCopyOK = hasRichHTML && hasRichRTF && copyHTMLOK

            // 14. Export PDF:
            //   (a) Editor-mode PDF after Preview was visited MUST reflect NEW editor text (never stale hidden WebView!)
            //   (b) Long Markdown PDF MUST paginate across multiple pages with @media print (not 1 giant screen sheet!)
            //   (c) Plain-text PDF MUST contain full document L1..L160 (not just visible TextKit 2 viewport!)
            wc.loadInitialText("# StalePreviewOnly\n")
            if !wc.currentDisplayMode.showsPreview {
                wc.togglePreview(nil)
            }
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 80_000_000)
                let ready = await evalJSBool(
                    webView: wc.markdownPreview.webView,
                    script: "document.body.textContent.includes('StalePreviewOnly')"
                ) ?? false
                if ready { break }
            }
            if wc.currentDisplayMode != .editor {
                wc.togglePreview(nil)
                if wc.currentDisplayMode != .editor {
                    wc.togglePreview(nil)
                }
            }
            var longMD = "# FreshEditorHeading\n\n"
            for i in 1...120 {
                longMD += "Paragraph \(i): Sutto paginated PDF verification sentence with clean wrapping.\n\n"
            }
            wc.loadInitialText(longMD)
            let editorPDFData = await wc.generateExportPDFDataForTesting()
            let editorPDFDoc = editorPDFData.flatMap { PDFDocument(data: $0) }
            let editorPDFText = editorPDFDoc?.string ?? ""
            let editorPDFOK = (editorPDFDoc?.pageCount ?? 0) >= 2
                && editorPDFText.contains("FreshEditorHeading")
                && !editorPDFText.contains("StalePreviewOnly")
                && editorPDFText.contains("Paragraph 120")

            // Plain-text full-document PDF check (L1..L160)
            let plainLines = (1...160).map { "PlainLine\($0): full layout verification." }.joined(separator: "\n")
            wc.loadInitialText(plainLines)
            wc.togglePreviewAsMarkdown(nil) // switch to plainText interpretation
            let plainPDFData = await wc.generateExportPDFDataForTesting()
            let plainPDFDoc = plainPDFData.flatMap { PDFDocument(data: $0) }
            let plainPDFText = plainPDFDoc?.string ?? ""
            let plainPDFOK = (plainPDFDoc?.pageCount ?? 0) >= 2
                && plainPDFText.contains("PlainLine1:")
                && plainPDFText.contains("PlainLine160:")
            wc.togglePreviewAsMarkdown(nil) // restore Markdown interpretation

            // 15. Preview Find (`⌘F` / next / clear) including Unicode `İx` (U+0130) & cross-inline `some **test**`
            wc.loadInitialText("# Preview Find\n\nAlpha **target** one.\n\nİx Beta target two.\n")
            wc.togglePreview(nil)
            var findReadyOK = false
            for _ in 0..<25 {
                try? await Task.sleep(nanoseconds: 80_000_000)
                findReadyOK = await evalJSBool(
                    webView: wc.markdownPreview.webView,
                    script: "document.body.textContent.includes('Beta target two')"
                ) ?? false
                if findReadyOK { break }
            }
            let (f1Cur, f1Total) = await withCheckedContinuation { cont in
                wc.markdownPreview.findInPreview(query: "Alpha target") { cur, total, _ in
                    cont.resume(returning: (cur, total))
                }
            }
            let (f2Cur, f2Total) = await withCheckedContinuation { cont in
                wc.markdownPreview.findInPreview(query: "x") { cur, total, _ in
                    cont.resume(returning: (cur, total))
                }
            }
            let (f3Cur, f3Total) = await withCheckedContinuation { cont in
                wc.markdownPreview.findInPreview(query: "target") { cur, total, _ in
                    cont.resume(returning: (cur, total))
                }
            }
            let (f4Cur, f4Total) = await withCheckedContinuation { cont in
                wc.markdownPreview.stepFindInPreview(delta: 1) { cur, total, _ in
                    cont.resume(returning: (cur, total))
                }
            }
            wc.markdownPreview.clearFindInPreview()
            let livePDFData = await wc.generateExportPDFDataForTesting()
            let livePDFDoc = livePDFData.flatMap { PDFDocument(data: $0) }
            let livePDFOK = (livePDFDoc?.pageCount ?? 0) >= 1 && (livePDFDoc?.string?.contains("Preview Find") == true)
            let previewFindOK = findReadyOK
                && f1Cur == 1 && f1Total == 1
                && f2Cur == 1 && f2Total >= 1
                && f3Cur == 1 && f3Total == 2
                && f4Cur == 2 && f4Total == 2
            let pdfExportOK = editorPDFOK && plainPDFOK && livePDFOK

            // 16. Clipboard PNG paste via pasteFromPasteboard (isolated pasteboard) saves to assets/ & renders in Split Preview
            let clipDocURL = tempDir.appendingPathComponent("clip-paste.md")
            doc.undoManager?.removeAllActions()
            wc.loadInitialText("# Clip Paste\n")
            await withCheckedContinuation { cont in
                doc.save(to: clipDocURL, ofType: "net.daringfireball.markdown", for: .saveAsOperation) { _ in
                    cont.resume()
                }
            }
            if wc.currentDisplayMode != .split(previousSingle: .editor) && !wc.currentDisplayMode.showsEditor {
                wc.toggleSplitView(nil)
            }
            wc.textView.setSelectedRange(NSRange(location: (wc.textView.string as NSString).length, length: 0))
            let imgPB = NSPasteboard.withUniqueName()
            imgPB.clearContents()
            imgPB.setData(tinyPNGBytes, forType: .png)
            wc.textView.pasteFromPasteboard(imgPB)
            imgPB.releaseGlobally()
            let pastedRefOK = wc.textView.string.contains("![](assets/sutto-")
            var pastedImgRenderedOK = false
            for _ in 0..<25 {
                try? await Task.sleep(nanoseconds: 80_000_000)
                pastedImgRenderedOK = await evalJSBool(
                    webView: wc.markdownPreview.webView,
                    script: "(() => { const imgs = Array.from(document.querySelectorAll('img')); return imgs.length === 1 && imgs[0].complete && imgs[0].naturalWidth === 1; })()"
                ) ?? false
                if pastedImgRenderedOK { break }
            }
            let clipboardImagePasteOK = pastedRefOK && pastedImgRenderedOK

            // 19. Settings window UI audit + compact icon-only mode control & quiet typing mode
            let settingsUIValidOK = await verifySettingsWindowUI(documentWindowController: wc)
            let quietCompactModeOK = verifyCompactModeControlAndQuietTyping(documentWindowController: wc)

            // 20. v1.8.0: Go to Line (⌘L) full-width/overflow/escape focus, REAL DOM click on per-doc remote button & relative .md link
            let goToLineDoc = (1...25).map { "Line \($0)" }.joined(separator: "\n")
            wc.loadInitialText(goToLineDoc)
            let jumpedLine12 = wc.commitGoToLineForTesting("１２") == 11 && wc.textView.caretSourceLine() == 11
            let clampedHigh = wc.commitGoToLineForTesting("99999999999999999999") == 24 && wc.textView.caretSourceLine() == 24
            let rejectedNeg = wc.commitGoToLineForTesting("-3") == nil
            let clampedLow = wc.commitGoToLineForTesting("0") == 0 && wc.textView.caretSourceLine() == 0
            // Verify Escape preserves WKWebView focus in Split View
            if !wc.currentDisplayMode.showsPreview || !wc.currentDisplayMode.showsEditor {
                wc.toggleSplitView(nil)
            }
            var escapePreservedResponder = true
            if let wv = wc.markdownPreview.webView {
                _ = wc.window?.makeFirstResponder(wv)
                escapePreservedResponder = wc.testGoToLineEscapePreservesResponder()
            }
            let goToLineOK = jumpedLine12 && clampedHigh && rejectedNeg && clampedLow && escapePreservedResponder

            // Ensure global loadRemoteMediaEnabled is OFF; verify blocked remote media button + relative .md link via REAL DOM click
            var v18Prefs = e2ePrefsStore.load()
            v18Prefs.loadRemoteMediaEnabled = false
            e2ePrefsStore.save(v18Prefs)
            NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
            let linkedDocURL = tempDir.appendingPathComponent("linked-target.md")
            try? "# Linked Target\n\n## Second Section\n\nBody text.\n".write(to: linkedDocURL, atomically: true, encoding: .utf8)
            let hostDocURL = tempDir.appendingPathComponent("host-v18.md")
            wc.loadInitialText("# Host\n\n![Remote Pic](https://example.invalid/pic.png)\n\n[Read Linked](linked-target.md#second-section)\n")
            await withCheckedContinuation { cont in
                doc.save(to: hostDocURL, ofType: "net.daringfireball.markdown", for: .saveAsOperation) { _ in
                    cont.resume()
                }
            }
            if !wc.currentDisplayMode.showsPreview {
                wc.toggleSplitView(nil)
            }
            var allowBtnVisibleOK = false
            var relMdLinkVisibleOK = false
            for _ in 0..<25 {
                try? await Task.sleep(nanoseconds: 80_000_000)
                allowBtnVisibleOK = await evalJSBool(
                    webView: wc.markdownPreview.webView,
                    script: "document.querySelectorAll('.sutto-remote-allow-btn').length === 1"
                ) ?? false
                relMdLinkVisibleOK = await evalJSBool(
                    webView: wc.markdownPreview.webView,
                    script: "document.querySelectorAll('a.sutto-relative-md-link').length === 1"
                ) ?? false
                if allowBtnVisibleOK && relMdLinkVisibleOK { break }
            }
            // Click the relative .md link in the live DOM and verify target opens & jumps to `## Second Section` (line 2)
            _ = await evalJSBool(
                webView: wc.markdownPreview.webView,
                script: "(() => { const a = document.querySelector('a.sutto-relative-md-link'); if (!a) return false; a.click(); return true; })()"
            )
            var relMdOpenedAndJumpedOK = false
            for _ in 0..<25 {
                try? await Task.sleep(nanoseconds: 80_000_000)
                if let openedDoc = NSDocumentController.shared.document(for: linkedDocURL) as? SuttoDocument,
                   let openedWC = openedDoc.windowControllers.first as? SuttoWindowController
                {
                    if openedWC.textView.caretSourceLine() == 2 {
                        // Also verify Preview -> Edit preserves the jumped caret
                        openedWC.togglePreview(nil)
                        openedWC.togglePreview(nil)
                        relMdOpenedAndJumpedOK = (openedWC.textView.caretSourceLine() == 2)
                        openedDoc.close()
                        break
                    }
                }
            }
            // Click the real `.sutto-remote-allow-btn` in DOM (uses example.invalid so zero external host exists) and verify
            // rebuilt CSP allows HTTPS while global `loadRemoteMediaEnabled` remains false!
            _ = await evalJSBool(
                webView: wc.markdownPreview.webView,
                script: "(() => { const b = document.querySelector('.sutto-remote-allow-btn'); if (!b) return false; b.click(); return true; })()"
            )
            var rebuiltCSPAllowsHTTPS = false
            for _ in 0..<25 {
                try? await Task.sleep(nanoseconds: 80_000_000)
                rebuiltCSPAllowsHTTPS = await evalJSBool(
                    webView: wc.markdownPreview.webView,
                    script: """
                    (() => {
                        const meta = document.querySelector('meta[http-equiv="Content-Security-Policy"]');
                        const c = meta ? meta.getAttribute('content') || '' : '';
                        return c.includes('img-src sutto-asset: https:;');
                    })()
                    """
                ) ?? false
                if rebuiltCSPAllowsHTTPS { break }
            }
            let perDocRemoteOK = allowBtnVisibleOK
                && rebuiltCSPAllowsHTTPS
                && wc.markdownPreview.effectiveRemoteMediaEnabled
                && !e2ePrefsStore.load().loadRemoteMediaEnabled
            let relMdLinkOK = relMdLinkVisibleOK && relMdOpenedAndJumpedOK
            let relMdAndPerDocOK = goToLineOK && perDocRemoteOK && relMdLinkOK

            // 21. v1.9.0: Footnotes + YAML Frontmatter + Task aria-label + Edit-mode KaTeX PDF parity + Non-UTF-8 read-only copy + Wrap Lines TK2
            let v19MD = """
            ---
            title: Sutto v1.9.0 Spec
            tags: [markdown, macos]
            ---

            # Overview

            See footnote[^1] and equation $E = mc^2$.

            ```mermaid
            graph TD
              Round-->Square
            ```

            - [ ] Accessible task item

            [^1]: Footnote body text.
            """
            // Switch to Editor-only mode and verify Edit-mode PDF export renders BOTH KaTeX and Mermaid cleanly!
            if wc.currentDisplayMode != .editor {
                wc.togglePreview(nil)
                if wc.currentDisplayMode != .editor { wc.togglePreview(nil) }
            }
            let v19ExtStore = ExtensionSettingsStore()
            var extV19 = v19ExtStore.load()
            extV19.texMathEnabled = true
            extV19.mermaidEnabled = true
            v19ExtStore.save(extV19)
            NotificationCenter.default.post(name: AppDelegate.extensionSettingsDidChangeNotification, object: nil)
            wc.loadInitialText(v19MD)
            let editModeMathPDF = await wc.generateExportPDFDataForTesting()
            let editModeMathPDFOK: Bool = {
                guard let data = editModeMathPDF, data.count > 2000,
                      let pdfDoc = PDFDocument(data: data),
                      pdfDoc.pageCount >= 1
                else { return false }
                let pdfText = pdfDoc.string ?? ""
                let hasOverview = pdfText.contains("Overview")
                let hasNoRawMermaidSource = !pdfText.contains("graph TD") && !pdfText.contains("Round-->Square")
                let hasNoRawMathDelimiters = !pdfText.contains("$E = mc^2$")
                return hasOverview && hasNoRawMermaidSource && hasNoRawMathDelimiters
            }()

            wc.toggleSplitView(nil)
            var v19PreviewOK = false
            for _ in 0..<25 {
                try? await Task.sleep(nanoseconds: 80_000_000)
                v19PreviewOK = await evalJSBool(
                    webView: wc.markdownPreview.webView,
                    script: """
                    (() => {
                        const fm = document.querySelector('details.sutto-frontmatter');
                        const fnRef = document.querySelector('#sutto-fnref-1-1 a[href="#sutto-fn-1"]');
                        const fnItem = document.querySelector('#sutto-fn-1');
                        const cb = document.querySelector('li.task-list-item > input[type="checkbox"]');
                        const ariaOK = !!(cb && (cb.getAttribute('aria-label') || '').includes('Accessible task item'));
                        const fnScrollOK = !!(window.__sutto && window.__sutto.scrollToFragment('sutto-fn-1'));
                        return !!fm && !!fnRef && !!fnItem && ariaOK && fnScrollOK;
                    })()
                    """
                ) ?? false
                if v19PreviewOK { break }
            }

            // Wrap lines toggle preserves TextKit 2 AND genuinely enables/disables horizontal scrolling
            wc.textView.wrapLinesEnabled = false
            let unwrappedTK2 = wc.textView.isUsingTextKit2
                && wc.textView.isHorizontallyResizable == true
                && wc.textView.enclosingScrollView?.hasHorizontalScroller == true
            wc.textView.wrapLinesEnabled = true
            let wrapToggleOK = unwrappedTK2
                && wc.textView.isUsingTextKit2
                && wc.textView.isHorizontallyResizable == false
                && wc.textView.enclosingScrollView?.hasHorizontalScroller == false

            // Non-UTF-8 read-only inspection: hard-block Save, Save As, same-file copy, and symlink copy while allowing separate UTF-8 copy
            let sjisOrigURL = tempDir.appendingPathComponent("legacy-sjis.txt")
            let sjisLinkURL = tempDir.appendingPathComponent("legacy-sjis-link.txt")
            let sjisBytes = "こんにちはSutto".data(using: .shiftJIS)!
            try? sjisBytes.write(to: sjisOrigURL)
            try? FileManager.default.removeItem(at: sjisLinkURL)
            try? FileManager.default.createSymbolicLink(at: sjisLinkURL, withDestinationURL: sjisOrigURL)
            let utf8CopyURL = tempDir.appendingPathComponent("legacy-sjis-utf8.txt")
            let roDoc = SuttoDocument()
            roDoc.makeWindowControllers()
            let roOpened = roDoc.openReadOnlyFallbackForTesting(
                rawData: sjisBytes,
                encoding: .shiftJIS,
                fileName: sjisOrigURL.lastPathComponent,
                fileURL: sjisOrigURL
            )
            let roNotEditable = (roDoc.windowControllers.first as? SuttoWindowController)?.textView.isEditable == false
            let roSaveAsBlocked: Bool = await withCheckedContinuation { cont in
                roDoc.save(to: sjisOrigURL, ofType: "public.plain-text", for: .saveAsOperation) { err in
                    cont.resume(returning: err != nil)
                }
            }
            let roSameFileCopyBlocked: Bool = {
                do {
                    try roDoc.writeUTF8Copy(to: sjisOrigURL)
                    return false
                } catch {
                    return true
                }
            }()
            let roSymlinkCopyBlocked: Bool = {
                do {
                    try roDoc.writeUTF8Copy(to: sjisLinkURL)
                    return false
                } catch {
                    return true
                }
            }()
            // Switching to an invalid encoding (odd-byte UTF-16LE) must keep Shift_JIS active
            roDoc.switchReadOnlyEncoding(to: .utf16LE)
            let roInvalidSwitchReverted = roDoc.readOnlyFallbackEncoding == .shiftJIS
            let roCopyWrote = (try? roDoc.writeUTF8Copy(to: utf8CopyURL)) != nil
            let roCopyValid = (try? String(contentsOf: utf8CopyURL, encoding: .utf8)) == "こんにちはSutto"
            let roOrigIntact = (try? Data(contentsOf: sjisOrigURL)) == sjisBytes
            roDoc.close()
            let readOnlyEncodingOK = roOpened
                && roNotEditable
                && roSaveAsBlocked
                && roSameFileCopyBlocked
                && roSymlinkCopyBlocked
                && roInvalidSwitchReverted
                && roCopyWrote
                && roCopyValid
                && roOrigIntact

            let v19ChecksOK = editModeMathPDFOK && v19PreviewOK && wrapToggleOK && readOnlyEncodingOK

            // Markmap live E2E: embedded ```markmap, interactive fold/layout/jump, whole-doc Mind Map, and vector PDF (light-paper from dark + landscape)
            let markmapChecksOK = await verifyMarkmapEndToEnd(
                windowController: wc,
                captureDir: ProcessInfo.processInfo.environment["SUTTO_MARKMAP_CAPTURE_DIR"]
            )

            let pass = imePreviewOK
                && imeSaveOK
                && imeSplitNoLeakOK
                && imePlainSplitNoLeakOK
                && firstLoadZoomOK
                && externalSingleSheetOK
                && fragmentScrollOK
                && watchdogRecoveryOK
                && a11yOK
                && height26OK
                && keyboardModeFocusOK
                && autosaveOK
                && appearanceSwitchOK
                && mediaDropAndCSPOK
                && syntaxAndSmartOK
                && taskAndCodeHLOK
                && autoReloadOK
                && exportCopyOK
                && pdfExportOK
                && previewFindOK
                && clipboardImagePasteOK
                && settingsUIValidOK
                && quietCompactModeOK
                && relMdAndPerDocOK
                && v19ChecksOK
                && markmapChecksOK
            print("SUTTO_E2E_GUI ime_preview=\(imePreviewOK) ime_save=\(imeSaveOK) ime_split_no_leak=\(imeSplitNoLeakOK) ime_plain_no_leak=\(imePlainSplitNoLeakOK) first_load_zoom=\(firstLoadZoomOK) external_single_sheet=\(externalSingleSheetOK) top_scroll_y=\(String(format: "%.1f", initialPreviewScrollY ?? -1)) fragment_scroll=\(fragmentScrollOK) scroll_y=\(String(format: "%.1f", scrollY)) watchdog_recovery=\(watchdogRecoveryOK) headings_survived=\(headingsSurvived) a11y=\(a11yOK) height26=\(height26OK) kbd_focus=\(keyboardModeFocusOK) autosave=\(autosaveOK) appearance=\(appearanceSwitchOK) media_dnd_csp=\(mediaDropAndCSPOK) syntax_smart=\(syntaxAndSmartOK) task_code_hl=\(taskAndCodeHLOK) auto_reload=\(autoReloadOK) export_copy=\(exportCopyOK) pdf_export=\(pdfExportOK) preview_find=\(previewFindOK) clip_image_paste=\(clipboardImagePasteOK) settings_ui=\(settingsUIValidOK) compact_quiet_mode=\(quietCompactModeOK) gotoline=\(goToLineOK) per_doc_remote=\(perDocRemoteOK) rel_md=\(relMdLinkOK) v19_pdf_parity=\(editModeMathPDFOK) v19_fm_fn_aria=\(v19PreviewOK) v19_wrap=\(wrapToggleOK) v19_ro_enc=\(readOnlyEncodingOK) markmap=\(markmapChecksOK) verdict=\(pass ? "PASS" : "FAIL")")
            cleanupAndExit(pass ? 0 : 1)
        }
    }

    static func runScreenshotCapture(outputDirectory: String, document doc: SuttoDocument, windowController wc: SuttoWindowController) {
        let suiteName = "sutto.screenshots.\(UUID().uuidString)"
        guard let benchDefaults = UserDefaults(suiteName: suiteName) else {
            fputs("SUTTO_SCREENSHOTS_ERROR: failed to create isolated UserDefaults suite\n", stderr)
            exit(1)
        }
        ExtensionSettingsStore.activeDefaults = benchDefaults
        AppPreferencesStore.activeDefaults = benchDefaults
        AppPreferencesStore().save(AppPreferences.defaults)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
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

        Task { @MainActor in
            let store = ExtensionSettingsStore()
            store.save(ExtensionSettings(githubAlertsEnabled: true, texMathEnabled: true, mermaidEnabled: true))
            NotificationCenter.default.post(name: AppDelegate.extensionSettingsDidChangeNotification, object: nil)

            let sampleFile = tempDir.appendingPathComponent("notes.md")
            try? sampleMarkdown.write(to: sampleFile, atomically: true, encoding: .utf8)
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
            wc.textView.scroll(NSPoint(x: 0, y: -80))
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
            wc.textView.scroll(NSPoint(x: 0, y: -80))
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

            // Capture redesigned Settings window across tabs in Light and Dark
            var settingsShotsOK = false
            if let appDelegate = NSApp.delegate as? AppDelegate {
                appDelegate.openSettings(nil)
                if let settingsWC = appDelegate.settingsWindowControllerForTesting,
                   let sWin = settingsWC.window
                {
                    sWin.appearance = NSAppearance(named: .aqua)
                    settingsWC.selectTab(.general, animated: false)
                    sWin.displayIfNeeded()
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    let sGenLight = await captureWindowPNG(window: sWin, webView: nil, to: outURL.appendingPathComponent("sutto-settings-light.png"))

                    sWin.appearance = NSAppearance(named: .darkAqua)
                    settingsWC.selectTab(.general, animated: false)
                    sWin.displayIfNeeded()
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    let sGenDark = await captureWindowPNG(window: sWin, webView: nil, to: outURL.appendingPathComponent("sutto-settings-dark.png"))

                    settingsWC.selectTab(.preview, animated: false)
                    sWin.displayIfNeeded()
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    let sPrevDark = await captureWindowPNG(window: sWin, webView: nil, to: outURL.appendingPathComponent("sutto-settings-preview-dark.png"))

                    settingsWC.selectTab(.system, animated: false)
                    sWin.displayIfNeeded()
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    let sSysDark = await captureWindowPNG(window: sWin, webView: nil, to: outURL.appendingPathComponent("sutto-settings-system-dark.png"))

                    sWin.close()
                    settingsShotsOK = sGenLight && sGenDark && sPrevDark && sSysDark
                }
            }

            let allOK = splitLightOK && splitDarkOK && previewLightOK && settingsShotsOK
            print("SUTTO_SCREENSHOTS split_light=\(splitLightOK) split_dark=\(splitDarkOK) preview_light=\(previewLightOK) settings=\(settingsShotsOK) out=\(outURL.path)")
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
            if ready == true {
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

    private static func fetchMermaidCounts(controller: MarkdownPreviewController) async -> (Int, Int) {
        await withCheckedContinuation { cont in
            controller.fetchMetrics { dict in
                let fb = dict?["mermaidFallbackCount"] as? Int ?? 0
                let svgs = dict?["mermaidSvgCount"] as? Int ?? 0
                cont.resume(returning: (fb, svgs))
            }
        }
    }

    private static func evalJSBool(webView: WKWebView?, script: String) async -> Bool? {
        guard let webView else { return nil }
        return await withCheckedContinuation { cont in
            webView.evaluateJavaScript(script) { val, err in
                guard err == nil else {
                    cont.resume(returning: nil)
                    return
                }
                cont.resume(returning: val as? Bool)
            }
        }
    }

    private static func evalJSDouble(webView: WKWebView?, script: String) async -> Double? {
        guard let webView else { return nil }
        return await withCheckedContinuation { cont in
            webView.evaluateJavaScript(script) { val, err in
                guard err == nil else {
                    cont.resume(returning: nil)
                    return
                }
                if let d = val as? Double {
                    cont.resume(returning: d)
                } else if let n = val as? NSNumber {
                    cont.resume(returning: n.doubleValue)
                } else {
                    cont.resume(returning: nil)
                }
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

    private nonisolated static func writeMinimalValidMP4(to url: URL) async -> Bool {
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 16,
            AVVideoHeightKey: 16
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 16,
            kCVPixelBufferHeightKey as String: 16
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attrs)
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)

        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 16, 16, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
        guard let pb = pixelBuffer else { return false }
        for _ in 0..<20 where !input.isReadyForMoreMediaData {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        guard input.isReadyForMoreMediaData else { return false }
        adaptor.append(pb, withPresentationTime: .zero)
        input.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed
    }

    private static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let idx = min(sorted.count - 1, max(0, Int(ceil(p * Double(sorted.count))) - 1))
        return sorted[idx]
    }

    private static func verifySettingsWindowUI(documentWindowController wc: SuttoWindowController) async -> Bool {
        guard let appDelegate = NSApp.delegate as? AppDelegate else {
            fputs("SUTTO_SETTINGS_E2E_FAIL: AppDelegate unavailable\n", stderr)
            return false
        }
        appDelegate.openSettings(nil)
        guard let settingsWC = appDelegate.settingsWindowControllerForTesting,
              let sWin = settingsWC.window,
              let contentView = sWin.contentView
        else {
            fputs("SUTTO_SETTINGS_E2E_FAIL: settings window failed to open\n", stderr)
            return false
        }
        defer { sWin.close() }

        // 1. Audit geometry, ancestor non-collapse, hitTest, and non-overlap across every tab
        for tab in SuttoSettingsWindowController.SettingsTab.allCases {
            settingsWC.selectTab(tab, animated: false)
            sWin.layoutIfNeeded()
            sWin.displayIfNeeded()

            let controls = settingsWC.interactiveControlsForTesting()
            if controls.isEmpty {
                fputs("SUTTO_SETTINGS_E2E_FAIL: tab \(tab.rawValue) has no interactive controls\n", stderr)
                return false
            }

            var rectsInContent: [(String, NSRect)] = []
            for (name, control) in controls {
                let bounds = control.bounds
                if bounds.width < 20 || bounds.height < 16 {
                    fputs("SUTTO_SETTINGS_E2E_FAIL: \(tab.rawValue).\(name) too small bounds=\(bounds)\n", stderr)
                    return false
                }

                // Walk every ancestor up to contentView and verify non-zero frame + containment
                var ancestor = control.superview
                while let current = ancestor {
                    if current.bounds.width <= 0 || current.bounds.height <= 0 {
                        fputs("SUTTO_SETTINGS_E2E_FAIL: \(tab.rawValue).\(name) has collapsed ancestor \(type(of: current)) bounds=\(current.bounds)\n", stderr)
                        return false
                    }
                    let rectInAncestor = control.convert(bounds, to: current)
                    if !current.bounds.insetBy(dx: -1.5, dy: -1.5).contains(rectInAncestor) {
                        fputs("SUTTO_SETTINGS_E2E_FAIL: \(tab.rawValue).\(name) overflows ancestor \(type(of: current)) ancestorBounds=\(current.bounds) rect=\(rectInAncestor)\n", stderr)
                        return false
                    }
                    if current === contentView { break }
                    ancestor = current.superview
                }

                let rectInContent = control.convert(bounds, to: contentView)
                if !contentView.bounds.insetBy(dx: -1.0, dy: -1.0).contains(rectInContent) {
                    fputs("SUTTO_SETTINGS_E2E_FAIL: \(tab.rawValue).\(name) clipped outside contentView=\(contentView.bounds) rect=\(rectInContent)\n", stderr)
                    return false
                }
                rectsInContent.append((name, rectInContent))

                // Real coordinate hitTest (catches 0-height parents & overlays that AXPress masks)
                let probePoints: [NSPoint] = [
                    NSPoint(x: rectInContent.midX, y: rectInContent.midY),
                    NSPoint(x: rectInContent.minX + rectInContent.width * 0.25, y: rectInContent.midY),
                    NSPoint(x: rectInContent.minX + rectInContent.width * 0.75, y: rectInContent.midY)
                ]
                for pt in probePoints {
                    // Only assert hitTest on enabled controls (disabled Update controls in unsigned builds may reject clicks)
                    if let nsControl = control as? NSControl, !nsControl.isEnabled { continue }
                    guard let hit = contentView.hitTest(pt),
                          hit === control || hit.isDescendant(of: control)
                    else {
                        let actual = String(describing: contentView.hitTest(pt))
                        fputs("SUTTO_SETTINGS_E2E_FAIL: \(tab.rawValue).\(name) hitTest(\(pt)) missed control; got \(actual)\n", stderr)
                        return false
                    }
                }
            }

            // Assert no two interactive controls overlap on the same tab
            for i in 0..<rectsInContent.count {
                for j in (i + 1)..<rectsInContent.count {
                    let inter = rectsInContent[i].1.intersection(rectsInContent[j].1)
                    if !inter.isNull && inter.width > 1.0 && inter.height > 1.0 {
                        fputs("SUTTO_SETTINGS_E2E_FAIL: \(tab.rawValue) overlap between \(rectsInContent[i].0) and \(rectsInContent[j].0): \(inter)\n", stderr)
                        return false
                    }
                }
            }

            // Assert managed description/status labels are not squished into narrow columns
            // (scoped strictly to tagged body/status labels so short section headers or buttons never false-fail in en/ja)
            var labelStack: [NSView] = [contentView]
            while let cur = labelStack.popLast() {
                if let tf = cur as? NSTextField,
                   !tf.isHidden,
                   (tf.identifier == SuttoSettingsWindowController.bodyLabelIdentifier
                    || tf.identifier == SuttoSettingsWindowController.statusLabelIdentifier)
                {
                    if tf.bounds.width < 240 || tf.bounds.height < 12 {
                        fputs("SUTTO_SETTINGS_E2E_FAIL: \(tab.rawValue) managed label squished bounds=\(tf.bounds) text='\(tf.stringValue)'\n", stderr)
                        return false
                    }
                }
                labelStack.append(contentsOf: cur.subviews)
            }
        }

        // 1b. Verify CLI install button is enabled, rapid pointer->Cmd+1 tab switch never clips rows,
        // Caps Lock Cmd+1..3 works, and screen-bottom clamping keeps all controls on screen.
        settingsWC.selectTab(.system, animated: false)
        sWin.layoutIfNeeded()
        if !settingsWC.installCLIButtonForTesting.isEnabled {
            fputs("SUTTO_SETTINGS_E2E_FAIL: CLI install button unexpectedly disabled\n", stderr)
            return false
        }
        if let visible = (sWin.screen ?? NSScreen.main)?.visibleFrame {
            var bottomFrame = sWin.frame
            bottomFrame.origin.y = visible.minY
            sWin.setFrame(bottomFrame, display: false)
            // Switch from short System tab to tall General tab with animated=true then rapid CapsLock+Cmd+1
            settingsWC.selectTab(.preview, animated: true)
            if let capsCmd1 = NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [.command, .capsLock],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: sWin.windowNumber,
                context: nil,
                characters: "1",
                charactersIgnoringModifiers: "1",
                isARepeat: false,
                keyCode: 18
            ) {
                _ = sWin.performKeyEquivalent(with: capsCmd1)
            }
            try? await Task.sleep(nanoseconds: 220_000_000)
            sWin.layoutIfNeeded()
            if settingsWC.selectedTab != .general {
                fputs("SUTTO_SETTINGS_E2E_FAIL: CapsLock+Cmd+1 failed to select General tab\n", stderr)
                return false
            }
            if sWin.frame.minY < visible.minY - 1.0 {
                fputs("SUTTO_SETTINGS_E2E_FAIL: screen-bottom clamp failed frame=\(sWin.frame) visible=\(visible)\n", stderr)
                return false
            }
            let autoReloadRect = settingsWC.autoReloadSwitchForTesting.convert(settingsWC.autoReloadSwitchForTesting.bounds, to: contentView)
            if !contentView.bounds.insetBy(dx: -1.0, dy: -1.0).contains(autoReloadRect) {
                fputs("SUTTO_SETTINGS_E2E_FAIL: rapid tab switch clipped autoReload switch rect=\(autoReloadRect) content=\(contentView.bounds)\n", stderr)
                return false
            }
        }

        // 2. Verify live Theme card click transitions (Dark -> Light -> System), AX selection & WebView sync
        let prefsStore = AppPreferencesStore()
        let extStore = ExtensionSettingsStore()
        settingsWC.selectTab(.general, animated: false)
        sWin.layoutIfNeeded()

        guard let darkCard = settingsWC.themeCardsForTesting[.dark],
              let lightCard = settingsWC.themeCardsForTesting[.light],
              let systemCard = settingsWC.themeCardsForTesting[.system]
        else {
            fputs("SUTTO_SETTINGS_E2E_FAIL: missing theme cards\n", stderr)
            return false
        }

        darkCard.performClick(nil)
        try? await Task.sleep(nanoseconds: 120_000_000)
        let darkSelectedAX = (settingsWC.appearancePickerForTesting.accessibilitySelectedChildren() as? [NSObject])?.first === darkCard
        let darkWebOK = await evalJSBool(
            webView: wc.markdownPreview.webView,
            script: "document.documentElement.getAttribute('data-theme') === 'dark'"
        ) ?? false
        let darkPrefOK = darkSelectedAX
            && prefsStore.load().appearance == .dark
            && NSApp.appearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            && darkWebOK
        if !darkPrefOK {
            fputs("SUTTO_SETTINGS_E2E_FAIL: Dark theme card click failed to apply ax=\(darkSelectedAX)\n", stderr)
            return false
        }

        let lightA11yOK = lightCard.accessibilityPerformPress()
        try? await Task.sleep(nanoseconds: 120_000_000)
        let lightSelectedAX = (settingsWC.appearancePickerForTesting.accessibilitySelectedChildren() as? [NSObject])?.first === lightCard
        let lightWebOK = await evalJSBool(
            webView: wc.markdownPreview.webView,
            script: "document.documentElement.getAttribute('data-theme') === 'light'"
        ) ?? false
        let lightPrefOK = lightA11yOK
            && lightSelectedAX
            && prefsStore.load().appearance == .light
            && NSApp.appearance?.bestMatch(from: [.darkAqua, .aqua]) == .aqua
            && lightWebOK
        if !lightPrefOK {
            fputs("SUTTO_SETTINGS_E2E_FAIL: Light theme card press failed to apply ax=\(lightSelectedAX)\n", stderr)
            return false
        }

        systemCard.performClick(nil)
        try? await Task.sleep(nanoseconds: 80_000_000)
        if prefsStore.load().appearance != .system || NSApp.appearance != nil {
            fputs("SUTTO_SETTINGS_E2E_FAIL: System theme card click failed to reset\n", stderr)
            return false
        }

        // 3. Verify Editing switches on General tab
        let origSyntax = prefsStore.load().syntaxHighlightingEnabled
        settingsWC.syntaxHighlightSwitchForTesting.performClick(nil)
        let syntaxToggledOK = prefsStore.load().syntaxHighlightingEnabled == !origSyntax
        settingsWC.syntaxHighlightSwitchForTesting.performClick(nil)
        let syntaxRestoredOK = prefsStore.load().syntaxHighlightingEnabled == origSyntax

        let origAutosave = prefsStore.load().autosaveEnabled
        settingsWC.autosaveSwitchForTesting.performClick(nil)
        let autosaveToggledOK = prefsStore.load().autosaveEnabled == !origAutosave
        settingsWC.autosaveSwitchForTesting.performClick(nil)

        let origAutoReload = prefsStore.load().autoReloadCleanFilesEnabled
        settingsWC.autoReloadSwitchForTesting.performClick(nil)
        let autoReloadToggledOK = prefsStore.load().autoReloadCleanFilesEnabled == !origAutoReload
        settingsWC.autoReloadSwitchForTesting.performClick(nil)

        if !(syntaxToggledOK && syntaxRestoredOK && autosaveToggledOK && autoReloadToggledOK) {
            fputs("SUTTO_SETTINGS_E2E_FAIL: General switches failed persistence check\n", stderr)
            return false
        }

        // 4. Verify Preview switches (Remote Media + KaTeX / Alerts / Mermaid)
        settingsWC.selectTab(.preview, animated: false)
        sWin.layoutIfNeeded()

        let origRemote = prefsStore.load().loadRemoteMediaEnabled
        settingsWC.remoteMediaSwitchForTesting.performClick(nil)
        let remoteToggledOK = prefsStore.load().loadRemoteMediaEnabled == !origRemote
        settingsWC.remoteMediaSwitchForTesting.performClick(nil)
        if !remoteToggledOK {
            fputs("SUTTO_SETTINGS_E2E_FAIL: Remote media switch failed\n", stderr)
            return false
        }

        if MarkdownPreviewController.hasBundledExtensionsDirectory() {
            let origExt = extStore.load()
            settingsWC.mathSwitchForTesting.performClick(nil)
            let mathOK = extStore.load().texMathEnabled == !origExt.texMathEnabled
            settingsWC.alertsSwitchForTesting.performClick(nil)
            let alertsOK = extStore.load().githubAlertsEnabled == !origExt.githubAlertsEnabled
            settingsWC.mermaidSwitchForTesting.performClick(nil)
            let mermaidOK = extStore.load().mermaidEnabled == !origExt.mermaidEnabled
            settingsWC.markmapSwitchForTesting.performClick(nil)
            let markmapOK = extStore.load().markmapEnabled == !origExt.markmapEnabled
            // Restore and verify full equality
            settingsWC.mathSwitchForTesting.performClick(nil)
            settingsWC.alertsSwitchForTesting.performClick(nil)
            settingsWC.mermaidSwitchForTesting.performClick(nil)
            settingsWC.markmapSwitchForTesting.performClick(nil)
            let restoredOK = extStore.load() == origExt
            if !(mathOK && alertsOK && mermaidOK && markmapOK && restoredOK) {
                fputs("SUTTO_SETTINGS_E2E_FAIL: Extension switches failed math=\(mathOK) alerts=\(alertsOK) mermaid=\(mermaidOK) markmap=\(markmapOK) restored=\(restoredOK)\n", stderr)
                return false
            }
        }

        return true
    }

    private static func verifyCompactModeControlAndQuietTyping(documentWindowController wc: SuttoWindowController) -> Bool {
        guard let modeControl = wc.window?.toolbar?.items.compactMap({ $0.view as? SuttoModeControl }).first else {
            fputs("SUTTO_MODE_E2E_FAIL: SuttoModeControl not found in toolbar\n", stderr)
            return false
        }
        // Only the single compact icon-only switcher should sit beside flexibleSpace in the titlebar
        let toolbarItemCount = wc.window?.toolbar?.items.count ?? 0
        if toolbarItemCount != 2 {
            fputs("SUTTO_MODE_E2E_FAIL: expected 2 toolbar items (flexibleSpace + modeControl), got \(toolbarItemCount)\n", stderr)
            return false
        }
        if modeControl.bounds.width > 100 || modeControl.bounds.width < 72 || abs(modeControl.bounds.height - 26.0) > 1.0 {
            fputs("SUTTO_MODE_E2E_FAIL: compact modeControl unexpected bounds=\(modeControl.bounds)\n", stderr)
            return false
        }
        // Verify quiet typing fade engages in Edit mode and restores cleanly
        modeControl.setWritingQuietMode(true, animated: false)
        let dimmedOK = modeControl.alphaValue <= 0.6
        modeControl.setWritingQuietMode(false, animated: false)
        let restoredOK = abs(modeControl.alphaValue - 1.0) < 0.01
        if !(dimmedOK && restoredOK) {
            fputs("SUTTO_MODE_E2E_FAIL: quiet typing opacity failed dimmed=\(dimmedOK) restored=\(restoredOK)\n", stderr)
            return false
        }
        return true
    }

    private static func verifyMarkmapEndToEnd(
        windowController wc: SuttoWindowController,
        captureDir: String?
    ) async -> Bool {
        guard MarkdownPreviewController.hasBundledExtensionsDirectory() else {
            return true
        }
        let extStore = ExtensionSettingsStore()
        let prevSettings = extStore.load()
        var enabled = prevSettings
        enabled.markmapEnabled = true
        extStore.save(enabled)
        NotificationCenter.default.post(name: AppDelegate.extensionSettingsDidChangeNotification, object: nil)
        try? await Task.sleep(nanoseconds: 120_000_000)

        let captureURL: URL? = captureDir.map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let captureURL {
            try? FileManager.default.createDirectory(at: captureURL, withIntermediateDirectories: true)
        }

        let toolbarCountEnabled = wc.window?.toolbar?.items.count ?? 0
        let toolbarShowOK = toolbarCountEnabled == 3

        let embeddedDoc = """
        # マインドマップ設計メモ

        以下は標準的な `markmap` ブロックの埋め込み例です。

        ```markmap
        # Sutto Markmap 設計
        ## 記法と互換性
        - **CommonMark / GFM** そのまま
        - `Tab` / `⇧Tab` インデント対応
        - [Markmap仕様](https://markmap.js.org) 準拠
        ## インタラクション
        - [x] 枝の折りたたみと `+N` バッジ
        - [x] ドラッグパンとピンチズーム
        - [ ] キーボード移動と `⌥+Click` ジャンプ
        ## PDF・印刷品質
        - 純粋 SVG（`<foreignObject>` 不使用）
        - ダークモード時もライト用紙で出力
        - 横長マップは自動で Landscape
        ```

        本文の続きもそのまま読めます。
        """

        wc.window?.setContentSize(NSSize(width: 1180, height: 760))
        wc.window?.appearance = NSAppearance(named: .aqua)
        wc.markdownPreview.updateAppearance(isDark: false)
        wc.loadInitialText(embeddedDoc)

        var embeddedRenderedOK = false
        for _ in 0..<35 {
            try? await Task.sleep(nanoseconds: 90_000_000)
            embeddedRenderedOK = await evalJSBool(
                webView: wc.markdownPreview.webView,
                script: """
                (() => {
                    const svg = document.querySelector('.sutto-markmap-block svg.sutto-markmap-svg');
                    if (!svg) return false;
                    const nodes = svg.querySelectorAll('.mm-node').length;
                    const foreign = svg.querySelectorAll('foreignObject').length;
                    const fallback = document.querySelectorAll('.sutto-markmap-block .sutto-markmap-source').length;
                    return nodes >= 10 && foreign === 0 && fallback === 0;
                })()
                """
            ) ?? false
            if embeddedRenderedOK { break }
        }

        if let captureURL, let win = wc.window {
            win.displayIfNeeded()
            try? await Task.sleep(nanoseconds: 180_000_000)
            _ = await captureWindowPNG(
                window: win,
                webView: wc.markdownPreview.webView,
                to: captureURL.appendingPathComponent("markmap-embedded-split-light.png")
            )
        }

        // Test interactive fold/unfold + layout toggle on embedded block
        let embeddedInteractiveOK = await evalJSBool(
            webView: wc.markdownPreview.webView,
            script: """
            (() => {
                const block = document.querySelector('.sutto-markmap-block');
                if (!block) return false;
                const beforeCount = block.querySelectorAll('.mm-node').length;
                const toggle = block.querySelector('.mm-node.mm-depth-1 .mm-toggle');
                if (!toggle) return false;
                toggle.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
                const foldedCount = block.querySelectorAll('.mm-node').length;
                const badgeCount = block.querySelectorAll('.mm-badge').length;
                const toggle2 = block.querySelector('.mm-node.mm-depth-1 .mm-toggle');
                if (toggle2) toggle2.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
                const afterCount = block.querySelectorAll('.mm-node').length;
                const layoutBtn = block.querySelector('.sutto-markmap-hud-btn[data-action="layout"]');
                const layoutBefore = layoutBtn ? layoutBtn.dataset.layout : '';
                if (layoutBtn) layoutBtn.click();
                const layoutAfter = layoutBtn ? layoutBtn.dataset.layout : '';
                if (layoutBtn) layoutBtn.click();
                return foldedCount < beforeCount && badgeCount >= 1 && afterCount === beforeCount && layoutBefore === 'right' && layoutAfter === 'balanced';
            })()
            """
        ) ?? false

        // Switch to Dark Mode and verify embedded PDF exports as light-paper vector PDF
        wc.window?.appearance = NSAppearance(named: .darkAqua)
        wc.markdownPreview.updateAppearance(isDark: true)
        try? await Task.sleep(nanoseconds: 200_000_000)
        if let captureURL, let win = wc.window {
            win.displayIfNeeded()
            _ = await captureWindowPNG(
                window: win,
                webView: wc.markdownPreview.webView,
                to: captureURL.appendingPathComponent("markmap-embedded-split-dark.png")
            )
        }

        let embeddedPDFData = await wc.generateExportPDFDataForTesting()
        if let captureURL, let embeddedPDFData {
            try? embeddedPDFData.write(to: captureURL.appendingPathComponent("markmap-embedded-from-dark.pdf"))
        }
        let embeddedPDFOK: Bool = {
            guard let data = embeddedPDFData, data.count > 2000,
                  let pdfDoc = PDFDocument(data: data),
                  pdfDoc.pageCount >= 1
            else { return false }
            let text = pdfDoc.string ?? ""
            return text.contains("Sutto Markmap") && text.contains("PDF・印刷品質") && !text.contains("```markmap")
        }()

        // Whole-document Mind Map view with wide balanced Japanese + English outline
        let wholeDocMD = """
        # Sutto プロダクト戦略 2026

        ## コア体験
        - 起動 `<= 300ms` の即応性
        - TextKit 2 による高速 Markdown 編集
          - ビューポート限定ハイライト
          - 日本語 IME 変換中の遅延制御
        - 1ウィンドウ1ファイルの静かな設計

        ## プレビューと図表
        - オフライン完結・厳格 CSP
        - **KaTeX** 数式レンダリング
        - **Mermaid** フローチャート・シーケンス図
        - **Markmap** マインドマップ
          - 埋め込みブロックと全体表示
          - 折りたたみ・ズーム・パン

        ## 出力と連携
        - [x] ベクター PDF 書き出し（`⇧⌘E`）
        - [x] Rich Text / HTML コピー
        - [x] Quick Look 拡張機能
        - [ ] OPML インポート検討

        ## 品質と運用
        - Sparkle 2 自動アップデート
        - バイナリサイズ `<= 20 MiB` 維持
        - 回帰ベンチマークと E2E 検証
        """

        wc.window?.appearance = NSAppearance(named: .aqua)
        wc.markdownPreview.updateAppearance(isDark: false)
        wc.loadInitialText(wholeDocMD)
        try? await Task.sleep(nanoseconds: 150_000_000)
        wc.toggleMindMapView(nil)

        var wholeDocRenderedOK = false
        for _ in 0..<35 {
            try? await Task.sleep(nanoseconds: 90_000_000)
            wholeDocRenderedOK = await evalJSBool(
                webView: wc.markdownPreview.webView,
                script: """
                (() => {
                    if (!document.body.classList.contains('sutto-mindmap-active')) return false;
                    const svg = document.querySelector('#sutto-mindmap-root svg.sutto-markmap-svg');
                    if (!svg) return false;
                    const nodes = svg.querySelectorAll('.mm-node').length;
                    const layoutBtn = document.querySelector('#sutto-mindmap-root .sutto-markmap-hud-btn[data-action="layout"]');
                    return nodes >= 15 && layoutBtn && layoutBtn.dataset.layout === 'balanced';
                })()
                """
            ) ?? false
            if wholeDocRenderedOK { break }
        }

        if let captureURL, let win = wc.window {
            win.displayIfNeeded()
            try? await Task.sleep(nanoseconds: 220_000_000)
            _ = await captureWindowPNG(
                window: win,
                webView: wc.markdownPreview.webView,
                to: captureURL.appendingPathComponent("markmap-wholedoc-split-light.png")
            )
        }

        // Switch to full Preview + Mind Map for Light & Dark screenshots and Landscape PDF export
        wc.togglePreview(nil)
        try? await Task.sleep(nanoseconds: 320_000_000)
        let fullPreviewWidthOK: Bool = {
            guard let win = wc.window, let wv = wc.markdownPreview.webView else { return false }
            return wv.frame.width >= win.contentLayoutRect.width - 2.0
        }()
        if let captureURL, let win = wc.window {
            win.displayIfNeeded()
            _ = await captureWindowPNG(
                window: win,
                webView: wc.markdownPreview.webView,
                to: captureURL.appendingPathComponent("markmap-wholedoc-preview-light.png")
            )
        }

        // Export whole-document Mind Map PDF (must auto-select Landscape orientation & vector text)
        let wholeDocPDFData = await wc.generateExportPDFDataForTesting()
        if let captureURL, let wholeDocPDFData {
            try? wholeDocPDFData.write(to: captureURL.appendingPathComponent("markmap-wholedoc-landscape.pdf"))
        }
        let wholeDocPDFOK: Bool = {
            guard let data = wholeDocPDFData, data.count > 2000,
                  let pdfDoc = PDFDocument(data: data),
                  let firstPage = pdfDoc.page(at: 0)
            else { return false }
            let box = firstPage.bounds(for: .mediaBox)
            let isLandscape = box.width > box.height
            let normalized = (pdfDoc.string ?? "").replacingOccurrences(of: " ", with: "")
            return isLandscape && normalized.contains("Suttoプロダクト戦略2026") && normalized.contains("品質と運用")
        }()

        // Capture folded state + Dark Mode preview
        _ = await evalJSBool(
            webView: wc.markdownPreview.webView,
            script: """
            (() => {
                const toggle = document.querySelector('#sutto-mindmap-root .mm-node.mm-depth-1 .mm-toggle');
                if (toggle) toggle.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
                return true;
            })()
            """
        )
        try? await Task.sleep(nanoseconds: 180_000_000)
        if let captureURL, let win = wc.window {
            win.appearance = NSAppearance(named: .darkAqua)
            wc.markdownPreview.updateAppearance(isDark: true)
            try? await Task.sleep(nanoseconds: 200_000_000)
            win.displayIfNeeded()
            _ = await captureWindowPNG(
                window: win,
                webView: wc.markdownPreview.webView,
                to: captureURL.appendingPathComponent("markmap-wholedoc-folded-dark.png")
            )
        }

        // Disable Markmap extension and verify clean reversion to Document presentation & 2 toolbar items
        extStore.save(prevSettings)
        NotificationCenter.default.post(name: AppDelegate.extensionSettingsDidChangeNotification, object: nil)
        try? await Task.sleep(nanoseconds: 150_000_000)
        let revertedToolbarOK = (wc.window?.toolbar?.items.count ?? 0) == 2
        let revertedDomOK = await evalJSBool(
            webView: wc.markdownPreview.webView,
            script: "!document.body.classList.contains('sutto-mindmap-active')"
        ) ?? false

        let ok = toolbarShowOK
            && embeddedRenderedOK
            && embeddedInteractiveOK
            && embeddedPDFOK
            && wholeDocRenderedOK
            && fullPreviewWidthOK
            && wholeDocPDFOK
            && revertedToolbarOK
            && revertedDomOK
        if !ok {
            fputs("SUTTO_MARKMAP_E2E_FAIL toolbar=\(toolbarShowOK) embedded=\(embeddedRenderedOK) interactive=\(embeddedInteractiveOK) embedded_pdf=\(embeddedPDFOK) wholedoc=\(wholeDocRenderedOK) full_preview_w=\(fullPreviewWidthOK) wholedoc_pdf=\(wholeDocPDFOK) rev_toolbar=\(revertedToolbarOK) rev_dom=\(revertedDomOK)\n", stderr)
        }
        return ok
    }
}
