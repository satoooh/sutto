import AppKit
import SuttoCore

extension SuttoWindowController {
    @IBAction public func toggleWrapLines(_ sender: Any?) {
        preferencesStore.update { $0.wrapLinesEnabled.toggle() }
    }

    private func insertBlockMarkdownSnippet(_ snippet: String, in rawRange: NSRange, breakUndo: Bool) {
        let currentNS = textView.string as NSString
        let safeLoc = max(0, min(rawRange.location, currentNS.length))
        let safeLen = max(0, min(rawRange.length, currentNS.length - safeLoc))
        let targetRange = NSRange(location: safeLoc, length: safeLen)
        let targetEnd = safeLoc + safeLen

        var wrapped = snippet
        if safeLoc > 0 && currentNS.character(at: safeLoc - 1) != 0x0A {
            wrapped = "\n" + wrapped
        }
        if targetEnd < currentNS.length && currentNS.character(at: targetEnd) != 0x0A {
            wrapped += "\n"
        }
        if breakUndo { textView.breakUndoCoalescing() }
        textView.insertText(wrapped, replacementRange: targetRange)
        if breakUndo { textView.breakUndoCoalescing() }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }

    public func handleMediaDropped(_ urls: [URL], insertionIndex: Int? = nil) {
        guard !urls.isEmpty else { return }
        for url in urls {
            allowedDroppedMediaURLs.insert(url.resolvingSymlinksInPath().standardizedFileURL)
        }
        let docURL = (document as? SuttoDocument)?.fileURL
        let snippet = MediaAttachmentPolicy.markdownSnippet(for: urls, relativeTo: docURL)
        guard !snippet.isEmpty else { return }

        syncPreviewMediaContext()
        let targetIndex = insertionIndex ?? textView.selectedRange().location
        insertBlockMarkdownSnippet(snippet, in: NSRange(location: targetIndex, length: 0), breakUndo: false)
    }

    public func handleClipboardImagePasted(_ pngData: Data, replacementRange: NSRange? = nil) {
        let docURL = (document as? SuttoDocument)?.fileURL
        do {
            let result = try ClipboardImagePolicy.savePNGData(pngData, forDocumentURL: docURL)
            allowedDroppedMediaURLs.insert(result.savedURL.resolvingSymlinksInPath().standardizedFileURL)
            syncPreviewMediaContext()
            insertBlockMarkdownSnippet(
                result.markdownSnippet,
                in: replacementRange ?? textView.selectedRange(),
                breakUndo: true
            )
        } catch {
            NSApp.presentError(error)
        }
    }

    public func applyMigratedUntitledImages(updatedText: String, migratedURLs: [URL]) {
        for url in migratedURLs {
            allowedDroppedMediaURLs.insert(url.resolvingSymlinksInPath().standardizedFileURL)
        }
        isProgrammaticEditorLoad = true
        textView.reloadTextPreservingViewport(updatedText, snapSelection: false)
        isProgrammaticEditorLoad = false

        documentGeneration &+= 1
        syncPreviewMediaContext()
        if modeStateMachine.mode.showsPreview {
            refreshActivePreview(forceFullRefresh: true)
        }
    }

    private func makeExportSnapshot() -> SuttoExportController.ExportSnapshot {
        let doc = document as? SuttoDocument
        let title = doc?.displayName ?? L10n.tr("doc.untitled", fallback: "Untitled")
        let isMarkdown = (previewInterpretation == .markdown)
        // Use the live WKWebView ONLY when preview is actively showing the exact current generation & settings
        let canUseLivePreview = modeStateMachine.mode.showsPreview
            && isMarkdown
            && markdownPreview.isWebViewReady
            && markdownPreview.lastAppliedGeneration == documentGeneration
            && markdownPreview.lastAppliedSettings == currentSettings
        return SuttoExportController.ExportSnapshot(
            title: title,
            markdown: editorText,
            isMarkdown: isMarkdown,
            fontSize: textView.currentFontSize,
            settings: currentSettings,
            livePreviewWebView: canUseLivePreview ? markdownPreview.webView : nil,
            livePreviewGeneration: canUseLivePreview ? documentGeneration : nil,
            documentDirectory: doc?.fileURL?.deletingLastPathComponent(),
            allowedDroppedURLs: allowedDroppedMediaURLs,
            previewPresentation: previewPresentation,
            documentTitle: currentMindMapFallbackTitle()
        )
    }

    public func generateExportPDFDataForTesting() async -> Data? {
        await exportController.generatePDFData(snapshot: makeExportSnapshot())
    }

    @IBAction public func togglePreview(_ sender: Any?) {
        if modeStateMachine.handle(.togglePreview, isComposingIME: textView.hasMarkedText()) {
            applyDisplayModeTransition(animatedControl: false)
        }
    }

    @IBAction public func toggleSplitView(_ sender: Any?) {
        if modeStateMachine.handle(.toggleSplit, isComposingIME: textView.hasMarkedText()) {
            applyDisplayModeTransition(animatedControl: false)
        }
    }

    @IBAction public func togglePreviewAsMarkdown(_ sender: Any?) {
        userOverrodePreviewInterpretation = true
        previewInterpretation = (previewInterpretation == .markdown) ? .plainText : .markdown
        if previewInterpretation == .plainText {
            exitMindMapModeIfNeeded()
            dismissPreviewFindBar()
        }
        syncEditorMarkdownBehavior()
        syncMindMapToolbarVisibility()
        if modeStateMachine.mode.showsPreview {
            refreshActivePreview(forceFullRefresh: true)
        }
    }

    @IBAction public func toggleMindMapView(_ sender: Any?) {
        guard previewInterpretation == .markdown,
              MarkdownPreviewController.hasBundledExtensionsDirectory()
        else {
            return
        }
        if !currentSettings.markmapEnabled {
            currentSettings = extensionStore.update { $0.markmapEnabled = true }
            syncMindMapToolbarVisibility()
        }

        previewPresentation = (previewPresentation == .mindmap) ? .document : .mindmap
        mindMapButton.setSelected(previewPresentation == .mindmap, animated: true)

        if previewPresentation == .mindmap {
            dismissPreviewFindBar()
            lastSentMindMapGeneration = 0
            if !modeStateMachine.mode.showsPreview {
                if modeStateMachine.handle(.togglePreview, isComposingIME: textView.hasMarkedText()) {
                    applyDisplayModeTransition(animatedControl: false)
                }
            } else {
                pushMindMapPresentationIfNeeded(force: true)
            }
        } else {
            markdownPreview.setMindMapMode(active: false, treeJSON: nil)
            if modeStateMachine.mode.showsPreview {
                scrollSyncState.reset()
                syncPreviewScroll(toSourceLine: textView.viewportTopSourceLine())
            }
        }
        updateMeltingHeaderOpacity()
    }

    @IBAction public func showQuickOutline(_ sender: Any?) {
        goToLineOverlayView?.dismiss(restoreFocus: false)
        if !outlineOverlayView.isHidden {
            outlineOverlayView.dismiss(notify: true)
            return
        }
        guard previewInterpretation == .markdown, !textView.hasMarkedText() else { return }
        let headings = MarkdownOutlineExtractor.extractHeadings(from: editorText)
        let currentLine = modeStateMachine.mode.showsEditor ? textView.caretSourceLine() : 0
        outlineOverlayView.present(headings: headings, currentLine: currentLine)
    }

    @IBAction public func showGoToLine(_ sender: Any?) {
        outlineOverlayView.dismiss(notify: false)
        if let overlay = goToLineOverlayView, !overlay.isHidden {
            overlay.dismiss(restoreFocus: true)
            return
        }
        if textView.hasMarkedText() {
            pendingPostIME.showGoToLine = true
            return
        }
        let currentLine = textView.caretSourceLine() + 1
        let totalLines = textView.totalSourceLineCount()
        ensureGoToLineOverlayView()?.present(currentLine: currentLine, totalLines: totalLines)
    }

    public func showStatusNotice(_ message: String, durationSeconds: TimeInterval = 2.0) {
        zoomPillView.showMessage(message, durationSeconds: durationSeconds)
    }

    public func commitGoToLineForTesting(_ input: String) -> Int? {
        guard let overlay = ensureGoToLineOverlayView() else { return nil }
        let totalLines = textView.totalSourceLineCount()
        overlay.present(currentLine: textView.caretSourceLine() + 1, totalLines: totalLines)
        guard let zeroBased = overlay.commitTextForTesting(input) else {
            overlay.dismiss(restoreFocus: false)
            return nil
        }
        overlay.dismiss(restoreFocus: false)
        jumpToSourceLineFromOverlay(zeroBased)
        return zeroBased
    }

    public func testGoToLineEscapePreservesResponder() -> Bool {
        guard let overlay = ensureGoToLineOverlayView() else { return false }
        let prior = window?.firstResponder
        overlay.present(currentLine: 1, totalLines: textView.totalSourceLineCount())
        _ = overlay.dispatchCommandForTesting(#selector(NSResponder.cancelOperation(_:)))
        return overlay.isHidden && window?.firstResponder === prior
    }

    func jumpToSourceLineFromOverlay(_ zeroBasedLine: Int) {
        textView.jumpToSourceLine(zeroBasedLine)
        updateSavedSelectionFromEditor()
        if modeStateMachine.mode.showsEditor {
            window?.makeFirstResponder(textView)
        }
        if modeStateMachine.mode.showsPreview {
            scrollSyncState.reset()
            syncPreviewScroll(toSourceLine: zeroBasedLine)
        }
    }

    public func jumpToHeadingFragment(_ fragment: String) {
        if textView.hasMarkedText() {
            pendingPostIME.fragmentJump = fragment
            return
        }
        guard let target = MarkdownRenderer.findHeadingTarget(
            matchingFragment: fragment,
            in: editorText,
            settings: currentSettings,
            decodePercentEncoding: false
        ) else {
            return
        }
        textView.jumpToUTF16Offset(target.utf16Start)
        updateSavedSelectionFromEditor()
        if modeStateMachine.mode.showsPreview {
            if markdownPreview.renderedBlocks.isEmpty {
                pendingPostIME.fragmentJump = fragment
            } else {
                scrollSyncState.reset()
                syncPreviewScroll(toSourceLine: target.lineStart)
            }
        }
    }

    func openRelativeMarkdownLink(_ resolved: MediaAttachmentPolicy.ResolvedRelativeMarkdownLink) {
        guard resolved.verifyCurrentFileIdentity() else { return }
        NSDocumentController.shared.openDocument(
            withContentsOf: resolved.fileURL,
            display: true
        ) { doc, _, error in
            Task { @MainActor in
                if let error {
                    NSApp.presentError(error)
                    return
                }
                if let fragment = resolved.fragment,
                   let suttoDoc = doc as? SuttoDocument,
                   let wc = suttoDoc.windowControllers.first as? SuttoWindowController
                {
                    wc.jumpToHeadingFragment(fragment)
                }
            }
        }
    }

    func jumpToOutlineHeading(_ heading: MarkdownHeadingItem) {
        textView.jumpToUTF16Offset(heading.utf16Start)
        updateSavedSelectionFromEditor()
        if modeStateMachine.mode.showsEditor {
            window?.makeFirstResponder(textView)
        }
        if modeStateMachine.mode.showsPreview {
            scrollSyncState.reset()
            syncPreviewScroll(toSourceLine: heading.lineStart)
        }
    }

    @IBAction public func zoomIn(_ sender: Any?) {
        textView.zoomIn()
        zoomPillView.showZoomScale(textView.zoomScale)
    }

    @IBAction public func zoomOut(_ sender: Any?) {
        textView.zoomOut()
        zoomPillView.showZoomScale(textView.zoomScale)
    }

    @IBAction public func resetZoom(_ sender: Any?) {
        textView.resetZoom()
        zoomPillView.showZoomScale(textView.zoomScale)
    }

    @IBAction public func showDocumentStats(_ sender: Any?) {
        let stats = DocumentStats.compute(for: editorText)
        let summary = L10n.format(
            "stats.pill.summary",
            fallback: "%ld chars · %ld words · %ld lines · %ld min read",
            stats.charactersExcludingNewlines,
            stats.words,
            stats.lines,
            stats.estimatedReadingMinutes
        )
        zoomPillView.showMessage(summary, durationSeconds: 4.0)
    }

    @IBAction public func copyAsRichText(_ sender: Any?) {
        copyAsRichText(to: .general)
    }

    public func copyAsRichText(to pasteboard: NSPasteboard) {
        let source = activeMarkdownExportSelectionOrFull()
        exportController.copyAsRichText(markdown: source, settings: currentSettings, pasteboard: pasteboard)
        zoomPillView.showMessage(L10n.tr("status.copiedRichText", fallback: "Copied as Rich Text"), durationSeconds: 1.5)
    }

    @IBAction public func copyAsHTML(_ sender: Any?) {
        copyAsHTML(to: .general)
    }

    public func copyAsHTML(to pasteboard: NSPasteboard) {
        let source = activeMarkdownExportSelectionOrFull()
        exportController.copyAsHTML(markdown: source, settings: currentSettings, pasteboard: pasteboard)
        zoomPillView.showMessage(L10n.tr("status.copiedHTML", fallback: "Copied as HTML"), durationSeconds: 1.5)
    }

    @IBAction public func exportAsPDF(_ sender: Any?) {
        guard let window else { return }
        let doc = document as? SuttoDocument
        let rawName = doc?.fileURL?.deletingPathExtension().lastPathComponent
            ?? doc?.defaultDraftName()
            ?? L10n.tr("doc.untitled", fallback: "Untitled")
        exportController.exportPDF(
            window: window,
            suggestedBaseName: rawName,
            snapshotProvider: { [weak self] in
                guard let self else {
                    return SuttoExportController.ExportSnapshot(
                        title: rawName,
                        markdown: "",
                        isMarkdown: true,
                        fontSize: SuttoTextView.defaultFontSize,
                        settings: .defaults,
                        livePreviewWebView: nil,
                        livePreviewGeneration: nil,
                        documentDirectory: nil,
                        allowedDroppedURLs: []
                    )
                }
                return self.makeExportSnapshot()
            }
        ) { [weak self] ok in
            if ok {
                self?.zoomPillView.showMessage(L10n.tr("status.exportedPDF", fallback: "Exported PDF"), durationSeconds: 1.8)
            }
        }
    }

    @IBAction public func printDocument(_ sender: Any?) {
        guard let window else { return }
        exportController.printDocument(window: window, snapshot: makeExportSnapshot())
    }

    func dismissPreviewFindBar(updateChrome: Bool = true) {
        previewFindBar.dismiss(notify: false)
        markdownPreview.clearFindInPreview()
        if updateChrome {
            updateHeaderChromeGeometry()
        }
    }

    func stepPreviewFind(delta: Int) {
        markdownPreview.stepFindInPreview(delta: delta) { [weak self] cur, total, capped in
            self?.previewFindBar.updateMatchCount(current: cur, total: total, capped: capped)
        }
    }

    private func stepOrPresentPreviewFind(delta: Int) {
        if previewFindBar.isHidden {
            previewFindBar.present()
            updateHeaderChromeGeometry()
        } else {
            stepPreviewFind(delta: delta)
        }
    }

    @IBAction public func performSuttoFindAction(_ sender: Any?) {
        let rawTag = (sender as? NSMenuItem)?.tag ?? Int(NSTextFinder.Action.showFindInterface.rawValue)
        let action = NSTextFinder.Action(rawValue: rawTag) ?? .showFindInterface

        let isMarkdownPreviewTarget: Bool = {
            guard modeStateMachine.mode.showsPreview, previewInterpretation == .markdown else { return false }
            if modeStateMachine.mode == .preview { return true }
            // In Split mode, route strictly by actual focus so editor Cmd+F is never hijacked
            if let responderView = window?.firstResponder as? NSView {
                if responderView === previewFindBar || responderView.isDescendant(of: previewFindBar) {
                    return true
                }
                if let wv = markdownPreview.webView,
                   responderView === wv || responderView.isDescendant(of: wv)
                {
                    return true
                }
            }
            return false
        }()

        if isMarkdownPreviewTarget && action != .showReplaceInterface {
            switch action {
            case .nextMatch:
                stepOrPresentPreviewFind(delta: 1)
            case .previousMatch:
                stepOrPresentPreviewFind(delta: -1)
            default:
                previewFindBar.present()
                updateHeaderChromeGeometry()
            }
            return
        }

        if modeStateMachine.mode == .preview,
           previewInterpretation == .plainText,
           let plainTV = plainTextReadView?.textView
        {
            plainTV.performFindPanelAction(sender)
            return
        }

        textView.performFindPanelAction(sender)
    }

    private func activeMarkdownExportSelectionOrFull() -> String {
        if modeStateMachine.mode.showsEditor,
           let fr = window?.firstResponder as? NSView,
           fr === textView || fr.isDescendant(of: textView)
        {
            let sel = textView.selectedRange()
            let ns = editorText as NSString
            if sel.length > 0 && sel.location + sel.length <= ns.length {
                return ns.substring(with: sel)
            }
        }
        return editorText
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(togglePreviewAsMarkdown(_:)):
            menuItem.state = (previewInterpretation == .markdown) ? .on : .off
            return true
        case #selector(toggleMindMapView(_:)):
            menuItem.state = (previewPresentation == .mindmap) ? .on : .off
            return previewInterpretation == .markdown && MarkdownPreviewController.hasBundledExtensionsDirectory()
        case #selector(toggleWrapLines(_:)):
            menuItem.state = preferencesStore.load().wrapLinesEnabled ? .on : .off
            return true
        case #selector(showQuickOutline(_:)), #selector(copyAsRichText(_:)), #selector(copyAsHTML(_:)):
            return previewInterpretation == .markdown
        case #selector(performSuttoFindAction(_:)):
            if menuItem.tag == Int(NSTextFinder.Action.showReplaceInterface.rawValue) {
                return modeStateMachine.mode.showsEditor
            }
            if previewPresentation == .mindmap && modeStateMachine.mode == .preview {
                return false
            }
            return true
        default:
            return true
        }
    }
}
