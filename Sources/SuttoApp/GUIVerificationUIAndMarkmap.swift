import AppKit
import PDFKit
import SuttoCore
import WebKit

extension BenchAndCaptureRunner {
    // 19. Settings window UI audit (geometry, hitTest, non-overlap, theme cards, switches)
    static func verifySettingsWindowUI(documentWindowController wc: SuttoWindowController) async -> Bool {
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

                let probePoints = [
                    NSPoint(x: rectInContent.midX, y: rectInContent.midY),
                    NSPoint(x: rectInContent.minX + rectInContent.width * 0.25, y: rectInContent.midY),
                    NSPoint(x: rectInContent.minX + rectInContent.width * 0.75, y: rectInContent.midY)
                ]
                for pt in probePoints {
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

            for i in 0..<rectsInContent.count {
                for j in (i + 1)..<rectsInContent.count {
                    let inter = rectsInContent[i].1.intersection(rectsInContent[j].1)
                    if !inter.isNull && inter.width > 1.0 && inter.height > 1.0 {
                        fputs("SUTTO_SETTINGS_E2E_FAIL: \(tab.rawValue) overlap between \(rectsInContent[i].0) and \(rectsInContent[j].0): \(inter)\n", stderr)
                        return false
                    }
                }
            }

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

        // 1b. CLI install button enabled, Caps Lock Cmd+1 tab switch, screen-bottom clamping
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
            await sleepMs(220)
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

        func verifyThemeTransition(
            card: NSControl,
            viaAccessibilityPress: Bool,
            expectedPref: AppearancePreference,
            expectedNSAppearance: NSAppearance.Name,
            expectedWebTheme: String,
            label: String
        ) async -> Bool {
            let triggerOK = viaAccessibilityPress ? card.accessibilityPerformPress() : { card.performClick(nil); return true }()
            await sleepMs(120)
            let selectedAX = (settingsWC.appearancePickerForTesting.accessibilitySelectedChildren() as? [NSObject])?.first === card
            let webOK = await evalPreviewBool(wc, "document.documentElement.getAttribute('data-theme') === '\(expectedWebTheme)'")
            let ok = triggerOK
                && selectedAX
                && prefsStore.load().appearance == expectedPref
                && NSApp.appearance?.bestMatch(from: [.darkAqua, .aqua]) == expectedNSAppearance
                && webOK
            if !ok {
                fputs("SUTTO_SETTINGS_E2E_FAIL: \(label) theme card failed to apply ax=\(selectedAX)\n", stderr)
            }
            return ok
        }

        guard await verifyThemeTransition(card: darkCard, viaAccessibilityPress: false, expectedPref: .dark, expectedNSAppearance: .darkAqua, expectedWebTheme: "dark", label: "Dark"),
              await verifyThemeTransition(card: lightCard, viaAccessibilityPress: true, expectedPref: .light, expectedNSAppearance: .aqua, expectedWebTheme: "light", label: "Light")
        else { return false }

        systemCard.performClick(nil)
        await sleepMs(80)
        if prefsStore.load().appearance != .system || NSApp.appearance != nil {
            fputs("SUTTO_SETTINGS_E2E_FAIL: System theme card click failed to reset\n", stderr)
            return false
        }

        // 3. Verify Editing switches on General tab
        func verifyPrefSwitch(_ toggle: NSSwitch, keyPath: KeyPath<AppPreferences, Bool>) -> Bool {
            let orig = prefsStore.load()[keyPath: keyPath]
            toggle.performClick(nil)
            let toggled = prefsStore.load()[keyPath: keyPath] == !orig
            toggle.performClick(nil)
            let restored = prefsStore.load()[keyPath: keyPath] == orig
            return toggled && restored
        }

        let generalSwitchesOK = verifyPrefSwitch(settingsWC.syntaxHighlightSwitchForTesting, keyPath: \.syntaxHighlightingEnabled)
            && verifyPrefSwitch(settingsWC.autosaveSwitchForTesting, keyPath: \.autosaveEnabled)
            && verifyPrefSwitch(settingsWC.autoReloadSwitchForTesting, keyPath: \.autoReloadCleanFilesEnabled)
        if !generalSwitchesOK {
            fputs("SUTTO_SETTINGS_E2E_FAIL: General switches failed persistence check\n", stderr)
            return false
        }

        // 4. Verify Preview switches (Remote Media + KaTeX / Alerts / Mermaid / Markmap)
        settingsWC.selectTab(.preview, animated: false)
        sWin.layoutIfNeeded()

        if !verifyPrefSwitch(settingsWC.remoteMediaSwitchForTesting, keyPath: \.loadRemoteMediaEnabled) {
            fputs("SUTTO_SETTINGS_E2E_FAIL: Remote media switch failed\n", stderr)
            return false
        }

        if MarkdownPreviewController.hasBundledExtensionsDirectory() {
            let origExt = extStore.load()
            let extSwitches: [(String, NSSwitch, KeyPath<ExtensionSettings, Bool>)] = [
                ("math", settingsWC.mathSwitchForTesting, \.texMathEnabled),
                ("alerts", settingsWC.alertsSwitchForTesting, \.githubAlertsEnabled),
                ("mermaid", settingsWC.mermaidSwitchForTesting, \.mermaidEnabled),
                ("markmap", settingsWC.markmapSwitchForTesting, \.markmapEnabled)
            ]
            var results: [String: Bool] = [:]
            for (name, toggle, keyPath) in extSwitches {
                toggle.performClick(nil)
                results[name] = extStore.load()[keyPath: keyPath] == !origExt[keyPath: keyPath]
            }
            for (_, toggle, _) in extSwitches {
                toggle.performClick(nil)
            }
            let restoredOK = extStore.load() == origExt
            let allExtOK = results.values.allSatisfy { $0 } && restoredOK
            if !allExtOK {
                fputs("SUTTO_SETTINGS_E2E_FAIL: Extension switches failed math=\(results["math"] ?? false) alerts=\(results["alerts"] ?? false) mermaid=\(results["mermaid"] ?? false) markmap=\(results["markmap"] ?? false) restored=\(restoredOK)\n", stderr)
                return false
            }
        }

        return true
    }

    static func verifyCompactModeControlAndQuietTyping(documentWindowController wc: SuttoWindowController) -> Bool {
        guard let modeControl = wc.window?.toolbar?.items.compactMap({ $0.view as? SuttoModeControl }).first else {
            fputs("SUTTO_MODE_E2E_FAIL: SuttoModeControl not found in toolbar\n", stderr)
            return false
        }
        let toolbarItemCount = wc.window?.toolbar?.items.count ?? 0
        if toolbarItemCount != 2 {
            fputs("SUTTO_MODE_E2E_FAIL: expected 2 toolbar items (flexibleSpace + modeControl), got \(toolbarItemCount)\n", stderr)
            return false
        }
        if modeControl.bounds.width > 100 || modeControl.bounds.width < 72 || abs(modeControl.bounds.height - 26.0) > 1.0 {
            fputs("SUTTO_MODE_E2E_FAIL: compact modeControl unexpected bounds=\(modeControl.bounds)\n", stderr)
            return false
        }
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

    // 20. v1.8.0: Go to Line (⌘L) full-width/overflow/escape focus, per-doc remote media button & relative .md link
    static func verifyGoToLineAndRelativeLinks(
        doc: SuttoDocument,
        wc: SuttoWindowController,
        tempDir: URL
    ) async -> (Bool, Bool, Bool) {
        let goToLineDoc = (1...25).map { "Line \($0)" }.joined(separator: "\n")
        wc.loadInitialText(goToLineDoc)
        let jumpedLine12 = wc.commitGoToLineForTesting("１２") == 11 && wc.textView.caretSourceLine() == 11
        let clampedHigh = wc.commitGoToLineForTesting("99999999999999999999") == 24 && wc.textView.caretSourceLine() == 24
        let rejectedNeg = wc.commitGoToLineForTesting("-3") == nil
        let clampedLow = wc.commitGoToLineForTesting("0") == 0 && wc.textView.caretSourceLine() == 0
        ensureDisplayMode(.split, on: wc)
        var escapePreservedResponder = true
        if let wv = wc.markdownPreview.webView {
            _ = wc.window?.makeFirstResponder(wv)
            escapePreservedResponder = wc.testGoToLineEscapePreservesResponder()
        }
        let goToLineOK = jumpedLine12 && clampedHigh && rejectedNeg && clampedLow && escapePreservedResponder

        updatePreferences { $0.loadRemoteMediaEnabled = false }
        let linkedDocURL = tempDir.appendingPathComponent("linked-target.md")
        try? "# Linked Target\n\n## Second Section\n\nBody text.\n".write(to: linkedDocURL, atomically: true, encoding: .utf8)
        let hostDocURL = tempDir.appendingPathComponent("host-v18.md")
        wc.loadInitialText("# Host\n\n![Remote Pic](https://example.invalid/pic.png)\n\n[Read Linked](linked-target.md#second-section)\n")
        await saveDocumentAsync(doc, to: hostDocURL)
        ensureDisplayMode(.split, on: wc)

        var allowBtnVisibleOK = false
        var relMdLinkVisibleOK = false
        _ = await waitUntil(attempts: 25, intervalMs: 80) {
            allowBtnVisibleOK = await evalPreviewBool(wc, "document.querySelectorAll('.sutto-remote-allow-btn').length === 1")
            relMdLinkVisibleOK = await evalPreviewBool(wc, "document.querySelectorAll('a.sutto-relative-md-link').length === 1")
            return allowBtnVisibleOK && relMdLinkVisibleOK
        }

        _ = await evalPreviewBool(wc, "(() => { const a = document.querySelector('a.sutto-relative-md-link'); if (!a) return false; a.click(); return true; })()")
        let relMdOpenedAndJumpedOK = await waitUntil(attempts: 25, intervalMs: 80) {
            guard let openedDoc = NSDocumentController.shared.document(for: linkedDocURL) as? SuttoDocument,
                  let openedWC = openedDoc.windowControllers.first as? SuttoWindowController,
                  openedWC.textView.caretSourceLine() == 2
            else { return false }
            openedWC.togglePreview(nil)
            openedWC.togglePreview(nil)
            let preserved = openedWC.textView.caretSourceLine() == 2
            openedDoc.close()
            return preserved
        }

        _ = await evalPreviewBool(wc, "(() => { const b = document.querySelector('.sutto-remote-allow-btn'); if (!b) return false; b.click(); return true; })()")
        let rebuiltCSPAllowsHTTPS = await waitUntil(attempts: 25, intervalMs: 80) {
            await evalCSPContent(webView: wc.markdownPreview.webView).contains("img-src sutto-asset: https:;")
        }
        let perDocRemoteOK = allowBtnVisibleOK
            && rebuiltCSPAllowsHTTPS
            && wc.markdownPreview.effectiveRemoteMediaEnabled
            && !AppPreferencesStore().load().loadRemoteMediaEnabled
        return (goToLineOK, perDocRemoteOK, relMdLinkVisibleOK && relMdOpenedAndJumpedOK)
    }

    // 21. v1.9.0: Footnotes + YAML Frontmatter + Task aria-label + Edit-mode KaTeX/Mermaid PDF parity + Wrap Lines TK2 + Non-UTF-8 read-only copy
    static func verifyV19Features(
        wc: SuttoWindowController,
        tempDir: URL
    ) async -> (Bool, Bool, Bool, Bool) {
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
        ensureDisplayMode(.editor, on: wc)
        updateExtensions {
            $0.texMathEnabled = true
            $0.mermaidEnabled = true
        }
        wc.loadInitialText(v19MD)
        let editModeMathPDF = await wc.generateExportPDFDataForTesting()
        let editModeMathPDFOK: Bool = {
            guard let data = editModeMathPDF, data.count > 2000,
                  let pdfDoc = PDFDocument(data: data),
                  pdfDoc.pageCount >= 1
            else { return false }
            let pdfText = pdfDoc.string ?? ""
            return pdfText.contains("Overview")
                && !pdfText.contains("graph TD")
                && !pdfText.contains("Round-->Square")
                && !pdfText.contains("$E = mc^2$")
        }()

        wc.toggleSplitView(nil)
        let v19PreviewOK = await waitUntil(attempts: 25, intervalMs: 80) {
            await evalPreviewBool(wc, """
                (() => {
                    const fm = document.querySelector('details.sutto-frontmatter');
                    const fnRef = document.querySelector('#sutto-fnref-1-1 a[href="#sutto-fn-1"]');
                    const fnItem = document.querySelector('#sutto-fn-1');
                    const cb = document.querySelector('li.task-list-item > input[type="checkbox"]');
                    const ariaOK = !!(cb && (cb.getAttribute('aria-label') || '').includes('Accessible task item'));
                    const fnScrollOK = !!(window.__sutto && window.__sutto.scrollToFragment('sutto-fn-1'));
                    return !!fm && !!fnRef && !!fnItem && ariaOK && fnScrollOK;
                })()
                """)
        }

        wc.textView.wrapLinesEnabled = false
        let unwrappedTK2 = wc.textView.isUsingTextKit2
            && wc.textView.isHorizontallyResizable == true
            && wc.textView.enclosingScrollView?.hasHorizontalScroller == true
        wc.textView.wrapLinesEnabled = true
        let wrapToggleOK = unwrappedTK2
            && wc.textView.isUsingTextKit2
            && wc.textView.isHorizontallyResizable == false
            && wc.textView.enclosingScrollView?.hasHorizontalScroller == false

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
        let roSaveAsBlocked = await saveDocumentAsync(roDoc, to: sjisOrigURL, ofType: "public.plain-text") != nil
        let roSameFileCopyBlocked = (try? roDoc.writeUTF8Copy(to: sjisOrigURL)) == nil
        let roSymlinkCopyBlocked = (try? roDoc.writeUTF8Copy(to: sjisLinkURL)) == nil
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

        return (editModeMathPDFOK, v19PreviewOK, wrapToggleOK, readOnlyEncodingOK)
    }

    // 22. Markmap embedded blocks, whole-document mind map view, interactive fold/layout, PDF export
    static func verifyMarkmapEndToEnd(
        windowController wc: SuttoWindowController,
        captureDir: String?
    ) async -> Bool {
        guard MarkdownPreviewController.hasBundledExtensionsDirectory() else {
            return true
        }
        let prevSettings = ExtensionSettingsStore().load()
        updateExtensions { $0.markmapEnabled = true }
        await sleepMs(120)

        let captureURL: URL? = captureDir.map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let captureURL {
            try? FileManager.default.createDirectory(at: captureURL, withIntermediateDirectories: true)
        }

        let toolbarShowOK = (wc.window?.toolbar?.items.count ?? 0) == 3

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

        let embeddedRenderedOK = await waitUntil(attempts: 35, intervalMs: 90) {
            await evalPreviewBool(wc, """
                (() => {
                    const svg = document.querySelector('.sutto-markmap-block svg.sutto-markmap-svg');
                    if (!svg) return false;
                    const nodes = svg.querySelectorAll('.mm-node').length;
                    const foreign = svg.querySelectorAll('foreignObject').length;
                    const fallback = document.querySelectorAll('.sutto-markmap-block .sutto-markmap-source').length;
                    return nodes >= 10 && foreign === 0 && fallback === 0;
                })()
                """)
        }

        if let captureURL, let win = wc.window {
            win.displayIfNeeded()
            await sleepMs(180)
            _ = await captureWindowPNG(window: win, webView: wc.markdownPreview.webView, to: captureURL.appendingPathComponent("markmap-embedded-split-light.png"))
        }

        let embeddedInteractiveOK = await evalPreviewBool(wc, """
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
            """)

        wc.window?.appearance = NSAppearance(named: .darkAqua)
        wc.markdownPreview.updateAppearance(isDark: true)
        await sleepMs(200)
        if let captureURL, let win = wc.window {
            win.displayIfNeeded()
            _ = await captureWindowPNG(window: win, webView: wc.markdownPreview.webView, to: captureURL.appendingPathComponent("markmap-embedded-split-dark.png"))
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

        // An edit before a map moves source links without rebuilding the SVG.
        let savedMap = await evalPreviewBool(wc, """
            (() => {
                const map = document.querySelector('.sutto-markmap-block');
                const svg = map?.querySelector('svg.sutto-markmap-svg');
                if (!svg || !map._suttoMarkmap) return false;
                svg.dataset.beforeEdit = String(map._suttoMarkmap.treeData.root.utf16Start);
                return true;
            })()
            """)
        let insertAt = (embeddedDoc as NSString).range(of: "標準的").location
        wc.textView.insertText("🌱", replacementRange: NSRange(location: insertAt, length: 0))
        let movedMapOK = await waitUntil(attempts: 35, intervalMs: 90) {
            await evalPreviewBool(wc, """
                (() => {
                    const map = document.querySelector('.sutto-markmap-block');
                    const svg = map?.querySelector('svg.sutto-markmap-svg[data-before-edit]');
                    if (!svg || !map._suttoMarkmap) return false;
                    const tree = map._suttoMarkmap.treeData;
                    return tree.root.utf16Start === Number(svg.dataset.beforeEdit) + 2
                        && JSON.stringify(tree) === JSON.stringify(JSON.parse(map.dataset.markmapTree));
                })()
                """)
        }

        let unchangedOK = await evalPreviewBool(wc, """
            (() => {
                const api = window.__sutto;
                const generation = api.isExtensionsIdle().generation;
                const before = api.getMetrics().patchCount;
                const result = api.applyPatch({ generation, isFullRefresh: false, patch: { hunks: [] } });
                return !result.skipped && api.getMetrics().patchCount === before;
            })()
            """)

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
        await sleepMs(150)
        wc.toggleMindMapView(nil)

        let wholeDocRenderedOK = await waitUntil(attempts: 35, intervalMs: 90) {
            await evalPreviewBool(wc, """
                (() => {
                    if (!document.body.classList.contains('sutto-mindmap-active')) return false;
                    const svg = document.querySelector('#sutto-mindmap-root svg.sutto-markmap-svg');
                    if (!svg) return false;
                    const nodes = svg.querySelectorAll('.mm-node').length;
                    const layoutBtn = document.querySelector('#sutto-mindmap-root .sutto-markmap-hud-btn[data-action="layout"]');
                    return nodes >= 15 && layoutBtn && layoutBtn.dataset.layout === 'balanced';
                })()
                """)
        }

        if let captureURL, let win = wc.window {
            win.displayIfNeeded()
            await sleepMs(220)
            _ = await captureWindowPNG(window: win, webView: wc.markdownPreview.webView, to: captureURL.appendingPathComponent("markmap-wholedoc-split-light.png"))
        }

        wc.togglePreview(nil)
        await sleepMs(320)
        let fullPreviewWidthOK = wc.window.flatMap { win in
            wc.markdownPreview.webView.map { $0.frame.width >= win.contentLayoutRect.width - 2.0 }
        } ?? false
        if let captureURL, let win = wc.window {
            win.displayIfNeeded()
            _ = await captureWindowPNG(window: win, webView: wc.markdownPreview.webView, to: captureURL.appendingPathComponent("markmap-wholedoc-preview-light.png"))
        }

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
            let normalized = (pdfDoc.string ?? "").replacingOccurrences(of: " ", with: "")
            return box.width > box.height && normalized.contains("Suttoプロダクト戦略2026") && normalized.contains("品質と運用")
        }()

        _ = await evalPreviewBool(wc, """
            (() => {
                const toggle = document.querySelector('#sutto-mindmap-root .mm-node.mm-depth-1 .mm-toggle');
                if (toggle) toggle.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
                return true;
            })()
            """)
        await sleepMs(180)
        if let captureURL, let win = wc.window {
            win.appearance = NSAppearance(named: .darkAqua)
            wc.markdownPreview.updateAppearance(isDark: true)
            await sleepMs(200)
            win.displayIfNeeded()
            _ = await captureWindowPNG(window: win, webView: wc.markdownPreview.webView, to: captureURL.appendingPathComponent("markmap-wholedoc-folded-dark.png"))
        }

        updateExtensions { $0 = prevSettings }
        await sleepMs(150)
        let revertedToolbarOK = (wc.window?.toolbar?.items.count ?? 0) == 2
        let revertedDomOK = await evalPreviewBool(wc, "!document.body.classList.contains('sutto-mindmap-active')")

        let ok = toolbarShowOK
            && embeddedRenderedOK
            && embeddedInteractiveOK
            && savedMap && movedMapOK
            && unchangedOK
            && embeddedPDFOK
            && wholeDocRenderedOK
            && fullPreviewWidthOK
            && wholeDocPDFOK
            && revertedToolbarOK
            && revertedDomOK
        if !ok {
            fputs("SUTTO_MARKMAP_E2E_FAIL toolbar=\(toolbarShowOK) embedded=\(embeddedRenderedOK) interactive=\(embeddedInteractiveOK) moved=\(savedMap && movedMapOK) unchanged=\(unchangedOK) embedded_pdf=\(embeddedPDFOK) wholedoc=\(wholeDocRenderedOK) full_preview_w=\(fullPreviewWidthOK) wholedoc_pdf=\(wholeDocPDFOK) rev_toolbar=\(revertedToolbarOK) rev_dom=\(revertedDomOK)\n", stderr)
        }
        return ok
    }
}
