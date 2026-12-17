import AppKit
import AVFoundation
import PDFKit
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

extension BenchAndCaptureRunner {
    private static let tinyPNGBytes = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
    )!

    static func runGUIEndToEndVerification() {
        guard let (doc, wc) = primaryDocumentAndWindowController() else {
            exit(1)
        }

        withIsolatedBenchEnvironment(
            suitePrefix: "sutto.e2e.gui",
            tempDirPrefix: "sutto-e2e",
            extraTempDirPrefixes: ["sutto-e2e-drop"],
            errorPrefix: "SUTTO_E2E_GUI_ERROR",
            initialPreferences: AppPreferences(
                appearance: .system,
                autosaveEnabled: true,
                loadRemoteMediaEnabled: false
            )
        ) { env in
            let tempDir = env.tempDir
            let outsideDropDir = env.extraDirs[0]
            wc.window?.makeKeyAndOrderFront(nil)

            let imePreviewOK = verifyIMEPreviewDefer(wc: wc)
            let (imeSaveOK, externalSingleSheetOK) = await verifyIMESaveAndExternalConflict(doc: doc, wc: wc, tempDir: tempDir)
            let (firstLoadZoomOK, initialPreviewScrollY, scrollY, fragmentScrollOK) = await verifyFragmentScrollAndFirstLoadZoom(wc: wc)
            let (imeSplitNoLeakOK, imePlainSplitNoLeakOK) = await verifyIMESplitNoLeak(wc: wc)
            let (watchdogRecoveryOK, headingsSurvived) = await verifyMermaidWatchdogRecovery()
            let (a11yOK, height26OK, keyboardModeFocusOK) = verifyModeControlA11yAndKeyboard(wc: wc)
            let autosaveOK = await verifyConflictSafeAutosave(doc: doc, wc: wc, tempDir: tempDir)
            let appearanceSwitchOK = await verifyAppearanceLiveSwitch(wc: wc)
            let mediaDropAndCSPOK = await verifyMediaDropAndCSP(doc: doc, wc: wc, outsideDropDir: outsideDropDir)
            let syntaxAndSmartOK = await verifySyntaxHighlightAndSmartEditing(doc: doc, wc: wc, tempDir: tempDir)
            let taskAndCodeHLOK = await verifyPreviewTaskToggleAndCodeHighlight(doc: doc, wc: wc)
            let autoReloadOK = await verifyCleanExternalAutoReload(doc: doc, wc: wc, tempDir: tempDir)
            let exportCopyOK = verifyCopyRichTextAndHTML(wc: wc)
            let (pdfExportOK, previewFindOK) = await verifyPDFExportAndPreviewFind(wc: wc)
            let clipboardImagePasteOK = await verifyClipboardImagePaste(doc: doc, wc: wc, tempDir: tempDir)
            let settingsUIValidOK = await verifySettingsWindowUI(documentWindowController: wc)
            let quietCompactModeOK = verifyCompactModeControlAndQuietTyping(documentWindowController: wc)
            let (goToLineOK, perDocRemoteOK, relMdLinkOK) = await verifyGoToLineAndRelativeLinks(doc: doc, wc: wc, tempDir: tempDir)
            let relMdAndPerDocOK = goToLineOK && perDocRemoteOK && relMdLinkOK
            let (editModeMathPDFOK, v19PreviewOK, wrapToggleOK, readOnlyEncodingOK) = await verifyV19Features(wc: wc, tempDir: tempDir)
            let v19ChecksOK = editModeMathPDFOK && v19PreviewOK && wrapToggleOK && readOnlyEncodingOK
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
            return pass ? 0 : 1
        }
    }

    // MARK: - Core Editor, Preview, Save, Media, PDF, and Find Verification

    // 1. Japanese IME composition defers Cmd+R togglePreview until commit
    private static func verifyIMEPreviewDefer(wc: SuttoWindowController) -> Bool {
        wc.loadInitialText("初期文 ")
        let endLoc = (wc.textView.string as NSString).length
        wc.textView.setSelectedRange(NSRange(location: endLoc, length: 0))
        wc.textView.setMarkedText("かんじ", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let markedActive = wc.textView.hasMarkedText()
        wc.togglePreview(nil)
        let deferredPreview = wc.currentDisplayMode == .editor
        wc.textView.insertText("漢字", replacementRange: NSRange(location: NSNotFound, length: 0))
        let committedPreview = !wc.textView.hasMarkedText() && wc.currentDisplayMode == .preview
        wc.togglePreview(nil)
        return markedActive && deferredPreview && committedPreview
    }

    // 2. Japanese IME composition defers Cmd+S AND save(withDelegate:) still fires callback(false)
    // 3. External modification shows ONLY Sutto's single conflict sheet (not AppKit's "Save Anyway")
    private static func verifyIMESaveAndExternalConflict(
        doc: SuttoDocument,
        wc: SuttoWindowController,
        tempDir: URL
    ) async -> (Bool, Bool) {
        let saveURL = tempDir.appendingPathComponent("e2e-doc.md")
        let initialSaveErr = await saveDocumentAsync(doc, to: saveURL, for: .saveOperation)
        let loc = (wc.textView.string as NSString).length
        wc.textView.setSelectedRange(NSRange(location: loc, length: 0))
        wc.textView.setMarkedText("へんかん", selectedRange: NSRange(location: 4, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))

        let delegateProbe = SaveDelegateProbe()
        doc.save(
            withDelegate: delegateProbe,
            didSave: #selector(SaveDelegateProbe.document(_:didSave:contextInfo:)),
            contextInfo: nil
        )
        await sleepMs(100)
        let delegateNotDropped = delegateProbe.didCallback && !delegateProbe.didSaveResult
        let diskDuringIME = (try? String(contentsOf: saveURL, encoding: .utf8)) ?? ""
        let notSavedDuringIME = !diskDuringIME.contains("へんかん")

        wc.textView.insertText("変換", replacementRange: NSRange(location: NSNotFound, length: 0))
        await sleepMs(250)
        let diskAfterCommit = (try? String(contentsOf: saveURL, encoding: .utf8)) ?? ""
        let savedAfterCommit = diskAfterCommit.contains("変換") && !doc.isDocumentEdited
        let imeSaveOK = (initialSaveErr == nil) && delegateNotDropped && notSavedDuringIME && savedAfterCommit

        let externalBody = "# External App Edit\n"
        try? externalBody.write(to: saveURL, atomically: true, encoding: .utf8)
        let futureDate = Date().addingTimeInterval(3.0)
        try? FileManager.default.setAttributes([.modificationDate: futureDate], ofItemAtPath: saveURL.path)

        wc.textView.insertText("\nLocal edit", replacementRange: NSRange(location: (wc.textView.string as NSString).length, length: 0))
        doc.save(nil)
        await sleepMs(250)

        var externalSingleSheetOK = false
        if let window = wc.window, let sheet = window.attachedSheet {
            let buttonTitles = collectButtonTitles(in: sheet.contentView)
            let hasReload = buttonTitles.contains { $0.contains("Reload") || $0.contains("再読み込み") }
            let hasSaveAnyway = buttonTitles.contains { $0.contains("Save Anyway") || $0.contains("このまま保存") }
            let diskIntact = (try? String(contentsOf: saveURL, encoding: .utf8)) == externalBody
            externalSingleSheetOK = hasReload && !hasSaveAnyway && diskIntact
            window.endSheet(sheet, returnCode: .alertFirstButtonReturn)
            await sleepMs(120)
        }
        return (imeSaveOK, externalSingleSheetOK)
    }

    // 4. Real #fragment link click navigates via WKNavigationDelegate to Japanese heading + top scroll + first-load zoom
    private static func verifyFragmentScrollAndFirstLoadZoom(wc: SuttoWindowController) async -> (Bool, Double?, Double, Bool) {
        var longDoc = "# Top Heading\n\n[Jump to target](#日本語ターゲット)\n\n"
        for i in 0..<35 {
            longDoc.append("段落 \(i): 長文ドキュメントのスクロール検証用テキストです。十分な高さを確保します。\n\n")
        }
        longDoc.append("## 日本語ターゲット\n\n到達先段落。\n")
        wc.loadInitialText(longDoc)
        wc.togglePreview(nil)
        // Immediately zoom BEFORE fresh WKWebView finishes loading to verify first-load zoom replay
        wc.zoomIn(nil)
        await sleepMs(650)
        let computedScale = await evalJSDouble(
            webView: wc.markdownPreview.webView,
            script: "parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--font-scale'))"
        )
        let firstLoadZoomOK = computedScale.map { abs($0 - wc.textView.zoomScale) < 0.02 } ?? false
        wc.resetZoom(nil)
        await sleepMs(120)

        let initialPreviewScrollY = await evalJSDouble(webView: wc.markdownPreview.webView, script: "window.scrollY")
        let docScrollable = await evalPreviewBool(wc, "document.documentElement.scrollHeight > window.innerHeight + 100")
        let topScrollOK = docScrollable && (initialPreviewScrollY.map { abs($0) <= 1.0 } ?? false)

        let anchorClicked = await evalPreviewBool(
            wc,
            "(() => { const a = document.querySelector('a[href^=\"#\"]'); if (!a) return false; a.click(); return true; })()"
        )
        await sleepMs(550)
        let scrollY = await evalJSDouble(webView: wc.markdownPreview.webView, script: "window.scrollY") ?? -1
        let fragmentScrollOK = anchorClicked && scrollY > 200.0 && topScrollOK
        return (firstLoadZoomOK, initialPreviewScrollY, scrollY, fragmentScrollOK)
    }

    // 4b & 4c. Leading-edge Split mode must never leak IME preedit into Markdown OR Plain-Text preview
    private static func verifyIMESplitNoLeak(wc: SuttoWindowController) async -> (Bool, Bool) {
        wc.loadInitialText("本文テスト\n")
        wc.toggleSplitView(nil)
        await sleepMs(350)
        let splitBaselineReady = await evalPreviewBool(wc, "document.getElementById('sutto-root')?.textContent?.includes('本文テスト') ?? false")
        let splitLoc = (wc.textView.string as NSString).length - 1
        wc.textView.setSelectedRange(NSRange(location: splitLoc, length: 0))
        wc.textView.setMarkedText("みかくてい", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        await sleepMs(160)
        let preeditLeaked = await evalJSBool(
            webView: wc.markdownPreview.webView,
            script: "document.getElementById('sutto-root')?.textContent?.includes('みかくてい') ?? false"
        )
        wc.textView.insertText("確定語", replacementRange: NSRange(location: NSNotFound, length: 0))
        await sleepMs(200)
        let committedAppeared = await evalPreviewBool(wc, "document.getElementById('sutto-root')?.textContent?.includes('確定語') ?? false")
        let imeSplitNoLeakOK = splitBaselineReady && (preeditLeaked == false) && committedAppeared

        wc.togglePreviewAsMarkdown(nil) // switch to plainText
        wc.loadInitialText("プレーン本文\n")
        await sleepMs(100)
        let plainLoc = (wc.textView.string as NSString).length - 1
        wc.textView.setSelectedRange(NSRange(location: plainLoc, length: 0))
        wc.textView.setMarkedText("みかくてい", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        await sleepMs(100)
        let plainLeaked = wc.plainTextPreviewText?.contains("みかくてい") ?? true
        wc.textView.insertText("確定済", replacementRange: NSRange(location: NSNotFound, length: 0))
        await sleepMs(100)
        let plainCommitted = wc.plainTextPreviewText?.contains("確定済") ?? false
        let imePlainSplitNoLeakOK = !plainLeaked && plainCommitted
        wc.togglePreviewAsMarkdown(nil) // restore Markdown
        wc.toggleSplitView(nil)
        return (imeSplitNoLeakOK, imePlainSplitNoLeakOK)
    }

    // 5. Native Mermaid hang watchdog + heading survival + cached SVG label fidelity
    private static func verifyMermaidWatchdogRecovery() async -> (Bool, Bool) {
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
        watchdogWindow.isReleasedWhenClosed = false
        defer {
            watchdogController.cleanupOnClose()
            watchdogWindow.close()
        }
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

        let preControlRendered = await waitUntil(attempts: 30, intervalMs: 120) {
            await fetchMermaidCounts(controller: watchdogController).1 == 2
        }
        let headingsSurvived = await evalJSBool(
            webView: watchdogController.webView,
            script: "Boolean(document.getElementById('sutto-mmd-1') && document.getElementById('dsutto-mmd-1'))"
        ) ?? false

        var triggeredHash: String?
        watchdogController.onMermaidWatchdogTriggered = { triggeredHash = $0 }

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

        let recovered = await waitUntil(attempts: 35, intervalMs: 120) {
            guard watchdogController.mermaidWatchdogRecoveryCount == 1 else { return false }
            let (fb, svgs) = await fetchMermaidCounts(controller: watchdogController)
            return fb == 1 && svgs == 1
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
        return (watchdogRecoveryOK, headingsSurvived)
    }

    // 6. Mode switcher accessibility, 26pt height, and keyboard focus retention without spring animation
    private static func verifyModeControlA11yAndKeyboard(wc: SuttoWindowController) -> (Bool, Bool, Bool) {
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
            ensureDisplayMode(.editor, on: wc)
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
        return (a11yOK, height26OK, keyboardModeFocusOK)
    }

    // 7. Conflict-safe autosave for saved files + silent external-conflict suspension
    private static func verifyConflictSafeAutosave(
        doc: SuttoDocument,
        wc: SuttoWindowController,
        tempDir: URL
    ) async -> Bool {
        ensureDisplayMode(.editor, on: wc)
        let autosaveURL = tempDir.appendingPathComponent("autosave-test.md")
        wc.loadInitialText("Initial line\n")
        await saveDocumentAsync(doc, to: autosaveURL)
        doc.allowAutosaveInAutomatedTests = true
        defer { doc.allowAutosaveInAutomatedTests = false }
        doc.autosaveIdleDelayOverride = 0.20
        wc.textView.insertText("Autosaved edit\n", replacementRange: NSRange(location: (wc.textView.string as NSString).length, length: 0))
        await sleepMs(650)
        let autosavedDisk = (try? String(contentsOf: autosaveURL, encoding: .utf8)) ?? ""
        let autosaveWroteCleanly = autosavedDisk.contains("Autosaved edit") && !doc.isDocumentEdited
        doc.undoManager?.undo()
        let undoAfterAutosaveOK = !wc.textView.string.contains("Autosaved edit")
        doc.undoManager?.redo()
        await sleepMs(550)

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
        await sleepMs(650)
        let diskStillExternal = (try? String(contentsOf: autosaveURL, encoding: .utf8)) == extContent
        let autosaveConflictSafeOK = diskStillExternal && doc.isAutosaveSuspendedForExternalConflict && doc.isDocumentEdited
        return autosaveWroteCleanly && undoAfterAutosaveOK && autosaveConflictSafeOK
    }

    // 8. Settings Appearance switching updates NSApp.appearance and WebView data-theme live
    private static func verifyAppearanceLiveSwitch(wc: SuttoWindowController) async -> Bool {
        ensureDisplayMode(.preview, on: wc)
        updatePreferences { $0.appearance = .dark }
        await sleepMs(250)
        let appDarkOK = NSApp.appearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let webDarkTheme = await evalPreviewBool(wc, "document.documentElement.getAttribute('data-theme') === 'dark'")

        updatePreferences { $0.appearance = .light }
        await sleepMs(250)
        let appLightOK = NSApp.appearance?.bestMatch(from: [.darkAqua, .aqua]) == .aqua
        let webLightTheme = await evalPreviewBool(wc, "document.documentElement.getAttribute('data-theme') === 'light'")

        updatePreferences { $0.appearance = .system }
        return appDarkOK && webDarkTheme && appLightOK && webLightTheme
    }

    // 9. Drag-and-drop local image/video rendering + outside-dir block + remote media CSP toggle
    private static func verifyMediaDropAndCSP(
        doc: SuttoDocument,
        wc: SuttoWindowController,
        outsideDropDir: URL
    ) async -> Bool {
        let dropPic = outsideDropDir.appendingPathComponent("dropped-pic.png")
        let dropVid = outsideDropDir.appendingPathComponent("dropped-clip.mp4")
        let unauthorizedPic = outsideDropDir.appendingPathComponent("secret.png")
        try? tinyPNGBytes.write(to: dropPic)
        let wroteMP4 = await writeMinimalValidMP4(to: dropVid)
        try? tinyPNGBytes.write(to: unauthorizedPic)

        wc.loadInitialText("")
        ensureDisplayMode(.split, on: wc)
        wc.handleMediaDropped([dropPic, dropVid], insertionIndex: 0)
        let unauthRel = MediaAttachmentPolicy.markdownPath(for: unauthorizedPic, relativeTo: doc.fileURL)
        wc.textView.insertText("\n![Secret](\(unauthRel))\n![Remote](https://127.0.0.1/pic.png)\n", replacementRange: NSRange(location: (wc.textView.string as NSString).length, length: 0))

        let localAndCSPOffOK = await waitUntil(attempts: 30, intervalMs: 80) {
            let localImgDecoded = await evalPreviewBool(wc, """
                (() => {
                    const imgs = Array.from(document.querySelectorAll('img'));
                    return imgs.length === 1 && imgs[0].src.startsWith('sutto-asset:///doc-media/') && imgs[0].complete && imgs[0].naturalWidth === 1;
                })()
                """)
            let localVidJS = await evalPreviewBool(wc, """
                (() => {
                    const vids = Array.from(document.querySelectorAll('video'));
                    return vids.length === 1 && vids[0].src.startsWith('sutto-asset:///doc-media/') && vids[0].readyState >= 1 && vids[0].videoWidth === 16;
                })()
                """)
            let blockedStayedPlaceholder = await evalPreviewBool(wc, "document.querySelectorAll('.sutto-image-placeholder').length === 2")
            let csp = await evalCSPContent(webView: wc.markdownPreview.webView)
            return localImgDecoded && localVidJS && blockedStayedPlaceholder && csp.contains("img-src sutto-asset:;") && !csp.contains("https:")
        }

        // Clear remote image markdown before enabling remote CSP so E2E never makes any network request
        wc.loadInitialText("Plain text check\n")
        updatePreferences { $0.loadRemoteMediaEnabled = true }

        let cspRemoteOnOK = await waitUntil(attempts: 25, intervalMs: 80) {
            let csp = await evalCSPContent(webView: wc.markdownPreview.webView)
            return csp.contains("img-src sutto-asset: https:;") && csp.contains("media-src sutto-asset: https:;")
        }
        return wroteMP4 && localAndCSPOffOK && cspRemoteOnOK
    }

    // 10. Viewport Markdown syntax highlighting (zero dirty/TK1 side-effect) + Smart Markdown Editing
    private static func verifySyntaxHighlightAndSmartEditing(
        doc: SuttoDocument,
        wc: SuttoWindowController,
        tempDir: URL
    ) async -> Bool {
        ensureDisplayMode(.editor, on: wc)
        let smartURL = tempDir.appendingPathComponent("smart-edit.md")
        doc.undoManager?.removeAllActions()
        wc.loadInitialText("# Title\n\n- First item")
        await saveDocumentAsync(doc, to: smartURL)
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
        return hlCleanTK2 && listContinuedOK && boldWrappedOK && boldUndoneOK
    }

    // 11. Preview interactive task checkbox toggle + offline code syntax highlighting
    private static func verifyPreviewTaskToggleAndCodeHighlight(
        doc: SuttoDocument,
        wc: SuttoWindowController
    ) async -> Bool {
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
        let readyOK = await waitUntil(attempts: 25, intervalMs: 80) {
            let codeHighlighted = await evalPreviewBool(wc, "document.querySelectorAll('code[data-highlighted=\"true\"] .tok-kw').length >= 1")
            let checkboxReady = await evalPreviewBool(
                wc,
                "(() => { const cb = document.querySelector('li.task-list-item input[type=\"checkbox\"]'); return Boolean(cb && !cb.disabled && cb.dataset.taskRelUtf16); })()"
            )
            return codeHighlighted && checkboxReady
        }
        let clickedTask = await evalPreviewBool(
            wc,
            "(() => { const cb = document.querySelector('li.task-list-item input[type=\"checkbox\"]'); if (!cb) return false; cb.click(); return true; })()"
        )
        let taskToggledEditorOK = await waitUntil(attempts: 20, intervalMs: 50) {
            wc.textView.string.contains("- [x] Buy coffee")
        }
        wc.textView.breakUndoCoalescing()
        doc.undoManager?.undo()
        let taskUndoOK = wc.textView.string == taskCodeMD
        return readyOK && clickedTask && taskToggledEditorOK && taskUndoOK
    }

    // 12. Clean external file auto-reload (git / external editor atomic replace)
    private static func verifyCleanExternalAutoReload(
        doc: SuttoDocument,
        wc: SuttoWindowController,
        tempDir: URL
    ) async -> Bool {
        let reloadURL = tempDir.appendingPathComponent("auto-reload.md")
        doc.undoManager?.removeAllActions()
        wc.loadInitialText("# Before External\n")
        await saveDocumentAsync(doc, to: reloadURL)
        doc.undoManager?.removeAllActions()
        doc.allowAutoReloadInAutomatedTests = true
        defer { doc.allowAutoReloadInAutomatedTests = false }
        let reloadBeforeCount = doc.externalAutoReloadCount
        try? "# Updated Externally\n".write(to: reloadURL, atomically: true, encoding: .utf8)
        return await waitUntil(attempts: 25, intervalMs: 80) {
            doc.externalAutoReloadCount > reloadBeforeCount
                && wc.textView.string == "# Updated Externally\n"
                && !doc.isDocumentEdited
        }
    }

    // 13. Copy as Rich Text / HTML (isolated pasteboard) + Document Stats pill
    private static func verifyCopyRichTextAndHTML(wc: SuttoWindowController) -> Bool {
        let testPB = NSPasteboard.withUniqueName()
        defer { testPB.releaseGlobally() }
        wc.loadInitialText("# Heading\n\nHello **Sutto** ![img](https://example.com/a.png) world.\n")
        wc.copyAsRichText(to: testPB)
        let hasRichHTML = (testPB.data(forType: .html)?.isEmpty == false)
        let hasRichRTF = (testPB.data(forType: .rtf)?.isEmpty == false)
        wc.copyAsHTML(to: testPB)
        let copiedHTMLStr = testPB.string(forType: .string) ?? ""
        let copyHTMLOK = copiedHTMLStr.contains("<strong>Sutto</strong>")
            && copiedHTMLStr.contains("<img src=\"https://example.com/a.png\" alt=\"img\">")
        wc.showDocumentStats(nil)
        return hasRichHTML && hasRichRTF && copyHTMLOK
    }

    // 14 & 15. Export PDF (editor-freshness, pagination, full plain-text) + Preview Find (`⌘F` / Unicode / cross-inline)
    private static func verifyPDFExportAndPreviewFind(wc: SuttoWindowController) async -> (Bool, Bool) {
        wc.loadInitialText("# StalePreviewOnly\n")
        if !wc.currentDisplayMode.showsPreview {
            wc.togglePreview(nil)
        }
        _ = await waitUntil(attempts: 20, intervalMs: 80) {
            await evalPreviewBool(wc, "document.body.textContent.includes('StalePreviewOnly')")
        }
        ensureDisplayMode(.editor, on: wc)
        var longMD = "# FreshEditorHeading\n\n"
        for i in 1...120 {
            longMD += "Paragraph \(i): Sutto paginated PDF verification sentence with clean wrapping.\n\n"
        }
        wc.loadInitialText(longMD)
        let editorPDFDoc = (await wc.generateExportPDFDataForTesting()).flatMap(PDFDocument.init(data:))
        let editorPDFText = editorPDFDoc?.string ?? ""
        let editorPDFOK = (editorPDFDoc?.pageCount ?? 0) >= 2
            && editorPDFText.contains("FreshEditorHeading")
            && !editorPDFText.contains("StalePreviewOnly")
            && editorPDFText.contains("Paragraph 120")

        let plainLines = (1...160).map { "PlainLine\($0): full layout verification." }.joined(separator: "\n")
        wc.loadInitialText(plainLines)
        wc.togglePreviewAsMarkdown(nil) // switch to plainText interpretation
        let plainPDFDoc = (await wc.generateExportPDFDataForTesting()).flatMap(PDFDocument.init(data:))
        let plainPDFText = plainPDFDoc?.string ?? ""
        let plainPDFOK = (plainPDFDoc?.pageCount ?? 0) >= 2
            && plainPDFText.contains("PlainLine1:")
            && plainPDFText.contains("PlainLine160:")
        wc.togglePreviewAsMarkdown(nil) // restore Markdown interpretation

        wc.loadInitialText("# Preview Find\n\nAlpha **target** one.\n\nİx Beta target two.\n")
        wc.togglePreview(nil)
        let findReadyOK = await waitUntil(attempts: 25, intervalMs: 80) {
            await evalPreviewBool(wc, "document.body.textContent.includes('Beta target two')")
        }
        let (f1Cur, f1Total) = await findInPreviewAsync(wc.markdownPreview, query: "Alpha target")
        let (f2Cur, f2Total) = await findInPreviewAsync(wc.markdownPreview, query: "x")
        let (f3Cur, f3Total) = await findInPreviewAsync(wc.markdownPreview, query: "target")
        let (f4Cur, f4Total) = await stepFindInPreviewAsync(wc.markdownPreview, delta: 1)
        wc.markdownPreview.clearFindInPreview()
        let livePDFDoc = (await wc.generateExportPDFDataForTesting()).flatMap(PDFDocument.init(data:))
        let livePDFOK = (livePDFDoc?.pageCount ?? 0) >= 1 && (livePDFDoc?.string?.contains("Preview Find") == true)
        let previewFindOK = findReadyOK
            && f1Cur == 1 && f1Total == 1
            && f2Cur == 1 && f2Total >= 1
            && f3Cur == 1 && f3Total == 2
            && f4Cur == 2 && f4Total == 2
        return (editorPDFOK && plainPDFOK && livePDFOK, previewFindOK)
    }

    // 16. Clipboard PNG paste via pasteFromPasteboard (isolated pasteboard) saves to assets/ & renders in Split Preview
    private static func verifyClipboardImagePaste(
        doc: SuttoDocument,
        wc: SuttoWindowController,
        tempDir: URL
    ) async -> Bool {
        let clipDocURL = tempDir.appendingPathComponent("clip-paste.md")
        doc.undoManager?.removeAllActions()
        wc.loadInitialText("# Clip Paste\n")
        await saveDocumentAsync(doc, to: clipDocURL)
        ensureDisplayMode(.split, on: wc)
        wc.textView.setSelectedRange(NSRange(location: (wc.textView.string as NSString).length, length: 0))
        let imgPB = NSPasteboard.withUniqueName()
        imgPB.clearContents()
        imgPB.setData(tinyPNGBytes, forType: .png)
        wc.textView.pasteFromPasteboard(imgPB)
        imgPB.releaseGlobally()
        let pastedRefOK = wc.textView.string.contains("![](assets/sutto-")
        let pastedImgRenderedOK = await waitUntil(attempts: 25, intervalMs: 80) {
            await evalPreviewBool(
                wc,
                "(() => { const imgs = Array.from(document.querySelectorAll('img')); return imgs.length === 1 && imgs[0].complete && imgs[0].naturalWidth === 1; })()"
            )
        }
        return pastedRefOK && pastedImgRenderedOK
    }

    private nonisolated static func writeMinimalValidMP4(to url: URL) async -> Bool {
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 16,
            AVVideoHeightKey: 16
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 16,
                kCVPixelBufferHeightKey as String: 16
            ]
        )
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
}
