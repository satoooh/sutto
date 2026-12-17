import AppKit
import SuttoCore

enum PipelineCommand: Sendable {
    case activate(snapshot: String, generation: UInt64, settings: ExtensionSettings, isComposingIME: Bool, forceFullRefresh: Bool)
    case enqueueDelta(EditDelta)
    case resyncSnapshot(snapshot: String, generation: UInt64)
    case setIMEComposing(Bool)
    case updateSettings(ExtensionSettings)
    case deactivate
}

extension SuttoWindowController {
    func startPipelineConsumer(stream: AsyncStream<PipelineCommand>) {
        let pipeline = self.pipeline
        commandConsumerTask = Task { [weak self] in
            await pipeline.setOutputHandler { [weak self] output in
                Task { @MainActor [weak self] in
                    self?.handlePipelineOutput(output)
                }
            }
            for await cmd in stream {
                switch cmd {
                case .activate(let snapshot, let generation, let settings, let isComposing, let forceFull):
                    await pipeline.activate(
                        snapshot: snapshot,
                        generation: generation,
                        settings: settings,
                        isComposingIME: isComposing,
                        forceFullRefresh: forceFull
                    )
                case .enqueueDelta(let delta):
                    let ok = await pipeline.enqueueDelta(delta)
                    if !ok {
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            self.commandContinuation.yield(
                                .resyncSnapshot(snapshot: self.editorText, generation: self.documentGeneration)
                            )
                        }
                    }
                case .resyncSnapshot(let snapshot, let generation):
                    await pipeline.resyncSnapshot(snapshot, generation: generation)
                case .setIMEComposing(let composing):
                    await pipeline.setIMEComposing(composing)
                case .updateSettings(let settings):
                    await pipeline.updateSettings(settings)
                case .deactivate:
                    await pipeline.deactivate()
                }
            }
        }
    }

    var previewPaneScrollOffset: CGFloat {
        if previewInterpretation == .plainText, let plain = plainTextReadView {
            return max(0, plain.contentView.bounds.origin.y + plain.contentInsets.top)
        }
        if previewPresentation == .mindmap {
            return 0
        }
        return previewScrollOffsetY
    }

    public func syncPreviewMediaContext() {
        let docDir = (document as? SuttoDocument)?.fileURL?.deletingLastPathComponent()
        let remoteEnabled = preferencesStore.load().loadRemoteMediaEnabled
        markdownPreview.updateMediaContext(
            documentDirectory: docDir,
            allowedDroppedURLs: allowedDroppedMediaURLs,
            loadRemoteMediaEnabled: remoteEnabled
        )
    }

    func flushPlainTextAfterIMEIfNeeded() {
        guard pendingPostIME.plainTextNeedsResync, !isIMEActive else { return }
        pendingPostIME.plainTextNeedsResync = false
        if modeStateMachine.mode.showsPreview,
           previewInterpretation == .plainText,
           let plain = plainTextReadView,
           !plain.isHidden
        {
            plain.setText(editorText, fontSize: textView.currentFontSize)
        }
    }

    func installEditorDeltaHookIfNeeded() {
        guard modeStateMachine.mode.showsPreview else {
            textView.onEditDelta = nil
            return
        }
        textView.onEditDelta = { [weak self] oldRange, replacement in
            guard let self, !self.isProgrammaticEditorLoad else { return }
            self.documentGeneration &+= 1
            let gen = self.documentGeneration

            if self.previewInterpretation == .plainText {
                if self.isIMEActive {
                    self.pendingPostIME.plainTextNeedsResync = true
                    return
                }
                if let plain = self.plainTextReadView,
                   !plain.applyDelta(oldRange: oldRange, replacement: replacement, fontSize: self.textView.currentFontSize)
                {
                    plain.setText(self.editorText, fontSize: self.textView.currentFontSize)
                }
                return
            }

            let delta = EditDelta(
                utf16Location: oldRange.location,
                utf16Length: oldRange.length,
                replacement: replacement,
                generation: gen
            )
            self.commandContinuation.yield(.enqueueDelta(delta))
        }
    }

    func refreshActivePreview(forceFullRefresh: Bool) {
        if previewInterpretation == .plainText {
            markdownPreview.markHidden()
            markdownPreview.containerView.removeFromSuperview()
            commandContinuation.yield(.deactivate)

            let readView: PlainTextReadView
            if let existing = plainTextReadView {
                readView = existing
            } else {
                readView = PlainTextReadView(frame: previewHostView.bounds)
                readView.autoresizingMask = [.width, .height]
                plainTextReadView = readView
                observerBag.addObserver(
                    forName: NSView.boundsDidChangeNotification,
                    object: readView.contentView
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.updateMeltingHeaderOpacity()
                    }
                }
            }
            if readView.superview !== previewHostView {
                previewHostView.addSubview(readView)
            }
            readView.frame = previewHostView.bounds
            readView.isHidden = false
            readView.setTopContentInset(currentTopChromeHeight)
            if isIMEActive {
                pendingPostIME.plainTextNeedsResync = true
            } else {
                readView.setText(editorText, fontSize: textView.currentFontSize)
            }
            installEditorDeltaHookIfNeeded()
            updateMeltingHeaderOpacity()
            return
        }

        plainTextReadView?.isHidden = true
        if markdownPreview.containerView.superview !== previewHostView {
            markdownPreview.containerView.frame = previewHostView.bounds
            previewHostView.addSubview(markdownPreview.containerView)
        }
        let appearance = window?.effectiveAppearance ?? NSApp.effectiveAppearance
        markdownPreview.ensureWebViewCreated(
            isDark: appearance.isDarkAppearance,
            zoomScale: textView.zoomScale,
            accentHex: SuttoTheme.accentHexCSS(for: appearance),
            headerInset: currentTopChromeHeight + 24.0
        )
        installEditorDeltaHookIfNeeded()

        let snapshot = editorText
        let gen = documentGeneration
        let settings = currentSettings
        let composing = textView.hasMarkedText()
        let needsFull = forceFullRefresh || markdownPreview.lastAppliedGeneration != gen

        commandContinuation.yield(
            .activate(
                snapshot: snapshot,
                generation: gen,
                settings: settings,
                isComposingIME: composing,
                forceFullRefresh: needsFull
            )
        )
        if previewPresentation == .mindmap {
            pushMindMapPresentationIfNeeded(force: true)
        }
    }

    func handlePipelineOutput(_ output: PreviewRenderOutput) {
        guard modeStateMachine.mode.showsPreview,
              previewInterpretation == .markdown
        else {
            return
        }
        let isFirst = markdownPreview.renderedBlocks.isEmpty
        markdownPreview.applyRenderOutput(output)
        if previewPresentation == .mindmap {
            pushMindMapPresentationIfNeeded(force: false)
        }
        if let pendingFrag = pendingPostIME.fragmentJump, !markdownPreview.renderedBlocks.isEmpty {
            pendingPostIME.fragmentJump = nil
            jumpToHeadingFragment(pendingFrag)
        } else if isFirst && previewPresentation == .document {
            let topLine = textView.viewportTopSourceLine()
            syncPreviewScroll(toSourceLine: topLine)
        }
    }

    func currentMindMapFallbackTitle() -> String {
        if let doc = document as? SuttoDocument {
            if let url = doc.fileURL {
                let stem = url.deletingPathExtension().lastPathComponent
                if !stem.isEmpty { return stem }
            }
            if !doc.displayName.isEmpty {
                return doc.displayName
            }
        }
        return L10n.tr("doc.untitled", fallback: "Untitled")
    }

    func pushMindMapPresentationIfNeeded(force: Bool) {
        guard previewPresentation == .mindmap,
              previewInterpretation == .markdown,
              modeStateMachine.mode.showsPreview
        else {
            return
        }
        let title = currentMindMapFallbackTitle()
        guard force || lastSentMindMapGeneration != documentGeneration || lastSentMindMapTitle != title else {
            return
        }
        let parsed = MarkmapParser.parse(editorText, fallbackTitle: title)
        let json = MarkmapParser.encodeJSON(parsed)
        lastSentMindMapGeneration = documentGeneration
        lastSentMindMapTitle = title
        markdownPreview.setMindMapMode(active: true, treeJSON: json)
    }

    func exitMindMapModeIfNeeded(updateHeader: Bool = false) {
        guard previewPresentation == .mindmap else { return }
        previewPresentation = .document
        mindMapButton.setSelected(false, animated: false)
        markdownPreview.setMindMapMode(active: false, treeJSON: nil)
        if updateHeader {
            updateMeltingHeaderOpacity()
        }
    }

    var shouldShowMindMapToolbarButton: Bool {
        currentSettings.markmapEnabled
            && previewInterpretation == .markdown
            && MarkdownPreviewController.hasBundledExtensionsDirectory()
    }

    func syncMindMapToolbarVisibility() {
        guard let toolbar = window?.toolbar else { return }
        let existingIdx = toolbar.items.firstIndex { $0.itemIdentifier == .suttoMindMapToggle }
        if shouldShowMindMapToolbarButton {
            if existingIdx == nil {
                let insertIdx = toolbar.items.firstIndex { $0.itemIdentifier == .suttoModeSwitcher } ?? toolbar.items.count
                toolbar.insertItem(withItemIdentifier: .suttoMindMapToggle, at: insertIdx)
            }
        } else if let idx = existingIdx {
            toolbar.removeItem(at: idx)
        }
        mindMapButton.setSelected(previewPresentation == .mindmap, animated: false)
    }

    func normalizedEditorScrollFraction() -> Double {
        let minY = -editorScrollView.contentInsets.top
        let docH = textView.bounds.height
        let visH = editorScrollView.contentView.bounds.height
        let maxY = max(minY, docH - visH)
        let span = maxY - minY
        guard span > 1.0 else { return 0.0 }
        let currentY = editorScrollView.contentView.bounds.origin.y
        return min(max(Double((currentY - minY) / span), 0.0), 1.0)
    }

    func handleEditorScrolled() {
        updateMeltingHeaderOpacity()
        textView.scheduleViewportSyntaxHighlight()
        guard modeStateMachine.mode.showsPreview && modeStateMachine.mode.showsEditor else { return }
        let newOriginY = editorScrollView.contentView.bounds.origin.y
        guard abs(newOriginY - lastEditorScrollOriginY) >= 0.5 else { return }
        lastEditorScrollOriginY = newOriginY

        _ = scrollSyncState.editorScrolled()
        if previewInterpretation == .plainText {
            plainTextReadView?.scrollToFraction(normalizedEditorScrollFraction())
        } else {
            syncPreviewScroll(toSourceLine: textView.viewportTopSourceLine())
        }
    }

    func syncPreviewScroll(toSourceLine line: Int) {
        guard !scrollSyncState.isAutoFollowPaused else { return }
        if previewInterpretation == .plainText {
            plainTextReadView?.scrollToFraction(normalizedEditorScrollFraction())
            return
        }
        if let target = ScrollSyncState.target(forSourceLine: line, in: markdownPreview.renderedBlocks) {
            markdownPreview.scrollToTarget(target)
        }
    }

    func reloadExtensionSettings() {
        currentSettings = extensionStore.load()
        if !currentSettings.markmapEnabled {
            exitMindMapModeIfNeeded(updateHeader: true)
        }
        syncMindMapToolbarVisibility()
        commandContinuation.yield(.updateSettings(currentSettings))
    }

    func ensureEditorVisible() {
        if modeStateMachine.mode == .preview {
            if modeStateMachine.handle(.togglePreview, isComposingIME: false) {
                applyDisplayModeTransition(animatedControl: false, restoreEditorFocus: true)
            }
        }
    }

    func jumpFromPreviewToBlock(generation: UInt64, blockIndex: Int) {
        guard generation == documentGeneration,
              generation == markdownPreview.lastAppliedGeneration,
              modeStateMachine.mode.showsPreview,
              previewInterpretation == .markdown,
              !textView.hasMarkedText(),
              blockIndex >= 0,
              blockIndex < markdownPreview.appliedBlocks.count
        else { return }

        let targetOffset = markdownPreview.appliedBlocks[blockIndex].utf16Start
        ensureEditorVisible()
        textView.jumpToUTF16Offset(targetOffset)
        window?.makeFirstResponder(textView)
    }

    func jumpFromPreviewToLine(lineStart: Int, utf16Start: Int) {
        guard modeStateMachine.mode.showsPreview,
              previewInterpretation == .markdown,
              !textView.hasMarkedText()
        else { return }

        ensureEditorVisible()
        let ns = textView.string as NSString
        if utf16Start > 0 && utf16Start <= ns.length {
            textView.jumpToUTF16Offset(utf16Start)
        } else if lineStart >= 0 {
            textView.jumpToSourceLine(lineStart)
        } else {
            textView.jumpToUTF16Offset(0)
        }
        window?.makeFirstResponder(textView)
    }

    func handlePreviewTaskToggle(
        generation: UInt64,
        blockIndex: Int,
        blockHash: String,
        relUTF16: Int,
        checked: Bool
    ) {
        func rollbackCheckbox() {
            markdownPreview.syncCheckbox(blockIndex: blockIndex, relUTF16: relUTF16, checked: !checked)
        }

        guard generation == documentGeneration,
              generation == markdownPreview.lastAppliedGeneration,
              modeStateMachine.mode.showsPreview,
              previewInterpretation == .markdown,
              !textView.hasMarkedText(),
              blockIndex >= 0,
              blockIndex < markdownPreview.appliedBlocks.count
        else {
            rollbackCheckbox()
            return
        }

        let block = markdownPreview.appliedBlocks[blockIndex]
        guard String(block.contentHash, radix: 16) == blockHash else {
            rollbackCheckbox()
            return
        }

        let ns = textView.string as NSString
        guard let edit = MarkdownTaskToggler.toggleTask(
            in: ns,
            blockUTF16Start: block.utf16Start,
            blockUTF16End: block.utf16End,
            relativeUTF16: relUTF16,
            desiredChecked: checked
        ) else {
            rollbackCheckbox()
            return
        }

        let priorRanges = textView.selectedRanges
        let priorAffinity = textView.selectionAffinity
        if textView.shouldChangeText(in: edit.replacementRange, replacementString: edit.replacementText) {
            textView.replaceTextInTransaction(in: edit.replacementRange, with: edit.replacementText)
            textView.didChangeText()
            textView.setSelectedRanges(priorRanges, affinity: priorAffinity, stillSelecting: false)
            savedSelectedRanges = priorRanges
            savedSelectionAffinity = priorAffinity
        } else {
            rollbackCheckbox()
        }
    }
}
