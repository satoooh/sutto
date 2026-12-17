import AppKit
import SuttoCore

extension NSToolbarItem.Identifier {
    static let suttoModeSwitcher = NSToolbarItem.Identifier("sutto.toolbar.modeSwitcher")
    static let suttoMindMapToggle = NSToolbarItem.Identifier("sutto.toolbar.mindMapToggle")
}

struct PendingPostIMEActions {
    var plainTextNeedsResync = false
    var showGoToLine = false
    var fragmentJump: String?
}

@MainActor
public final class SuttoWindowController: NSWindowController, NSTextViewDelegate, NSWindowDelegate, NSToolbarDelegate, NSSplitViewDelegate, NSMenuItemValidation {
    public let textView: SuttoTextView
    public let markdownPreview: MarkdownPreviewController

    private let splitView: SuttoSplitView
    let editorScrollView: NSScrollView
    let previewHostView: NSView
    var plainTextReadView: PlainTextReadView?
    private let modeControl: SuttoModeControl
    let mindMapButton = SuttoMindMapToggleButton()
    private let meltingHeaderView: SuttoMeltingHeaderView
    private var readOnlyBannerView: SuttoReadOnlyBannerView?
    let zoomPillView: SuttoZoomPillView
    let previewFindBar: SuttoPreviewFindBar
    let outlineOverlayView: SuttoOutlineOverlayView
    var goToLineOverlayView: SuttoGoToLineOverlayView?
    private let dropOverlayView: DropHighlightOverlayView
    let exportController = SuttoExportController()
    var previewScrollOffsetY: CGFloat = 0

    let pipeline: PreviewPipeline
    let commandContinuation: AsyncStream<PipelineCommand>.Continuation
    var commandConsumerTask: Task<Void, Never>?

    var modeStateMachine = DisplayModeStateMachine()
    var scrollSyncState = ScrollSyncState()
    var previewInterpretation: PreviewInterpretation
    var previewPresentation: PreviewPresentation = .document
    var userOverrodePreviewInterpretation = false
    var documentGeneration: UInt64 = 1
    var lastSentMindMapGeneration: UInt64 = 0
    var lastSentMindMapTitle: String = ""

    var savedSelectedRanges: [NSValue] = [NSValue(range: NSRange(location: 0, length: 0))]
    var savedSelectionAffinity: NSSelectionAffinity = .downstream
    var lastEditorScrollOriginY: CGFloat = 0
    var isProgrammaticEditorLoad = false
    var isComposingIME = false
    var pendingPostIME = PendingPostIMEActions()
    var currentSettings: ExtensionSettings
    let preferencesStore = AppPreferencesStore()
    let extensionStore = ExtensionSettingsStore()
    var allowedDroppedMediaURLs: Set<URL> = []
    let observerBag = ObserverBag()
    private var activeDropIntent: EditorDropIntent?

    var isIMEActive: Bool {
        isComposingIME || textView.hasMarkedText()
    }

    public init(document: SuttoDocument) {
        let contentRect = NSRect(x: 0, y: 0, width: 920, height: 680)
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 520, height: 360)
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unifiedCompact
        window.backgroundColor = SuttoTheme.canvasBackground
        window.isRestorable = false
        window.center()

        let splitView = SuttoSplitView(frame: contentRect)
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.autoresizingMask = [.width, .height]
        splitView.wantsLayer = true

        let editorScrollView = NSScrollView(frame: contentRect)
        editorScrollView.hasVerticalScroller = true
        editorScrollView.hasHorizontalScroller = false
        editorScrollView.autohidesScrollers = true
        editorScrollView.scrollerStyle = .overlay
        editorScrollView.automaticallyAdjustsContentInsets = false
        editorScrollView.borderType = .noBorder
        editorScrollView.autoresizingMask = [.width, .height]
        editorScrollView.drawsBackground = true
        editorScrollView.backgroundColor = SuttoTheme.canvasBackground
        editorScrollView.contentView.postsBoundsChangedNotifications = true

        let textView = SuttoTextView.makeTextKit2Editor(frame: contentRect)
        editorScrollView.documentView = textView

        let previewHostView = NSView(frame: contentRect)
        previewHostView.autoresizingMask = [.width, .height]
        previewHostView.wantsLayer = true

        splitView.addArrangedSubview(editorScrollView)
        splitView.addArrangedSubview(previewHostView)
        previewHostView.isHidden = true

        let rootContainer = NSView(frame: contentRect)
        rootContainer.autoresizingMask = [.width, .height]
        splitView.frame = rootContainer.bounds
        rootContainer.addSubview(splitView)

        let meltingHeaderView = SuttoMeltingHeaderView(frame: NSRect(x: 0, y: contentRect.height - 40, width: contentRect.width, height: 40))
        rootContainer.addSubview(meltingHeaderView)

        let zoomPillView = SuttoZoomPillView(frame: NSRect(x: (contentRect.width - 440) * 0.5, y: contentRect.height - 84, width: 440, height: 36))
        zoomPillView.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin]
        rootContainer.addSubview(zoomPillView)

        let previewFindBar = SuttoPreviewFindBar(frame: NSRect(x: contentRect.width - 328, y: contentRect.height - 82, width: 312, height: 36))
        previewFindBar.autoresizingMask = [.minXMargin, .minYMargin]
        rootContainer.addSubview(previewFindBar)

        let outlineOverlayView = SuttoOutlineOverlayView(frame: contentRect)
        rootContainer.addSubview(outlineOverlayView)

        let dropOverlayView = DropHighlightOverlayView(frame: contentRect.insetBy(dx: 8, dy: 8))
        rootContainer.addSubview(dropOverlayView)

        window.contentView = rootContainer

        let editTitle = L10n.tr("toolbar.mode.edit", fallback: "Edit")
        let splitTitle = L10n.tr("toolbar.mode.split", fallback: "Split")
        let previewTitle = L10n.tr("toolbar.mode.preview", fallback: "Preview")
        let modeControl = SuttoModeControl(specs: [
            .init(title: editTitle, symbolName: "square.and.pencil", shortcutHint: "⌘R", accessibilityTitle: editTitle),
            .init(title: splitTitle, symbolName: "rectangle.split.2x1", shortcutHint: "⇧⌘R", accessibilityTitle: splitTitle),
            .init(title: previewTitle, symbolName: "eye", shortcutHint: "⌘R", accessibilityTitle: previewTitle)
        ])

        let pipeline = PreviewPipeline(documentID: document.documentID)
        let (stream, continuation) = AsyncStream<PipelineCommand>.makeStream()

        self.splitView = splitView
        self.editorScrollView = editorScrollView
        self.textView = textView
        self.previewHostView = previewHostView
        self.modeControl = modeControl
        self.meltingHeaderView = meltingHeaderView
        self.zoomPillView = zoomPillView
        self.previewFindBar = previewFindBar
        self.outlineOverlayView = outlineOverlayView
        self.dropOverlayView = dropOverlayView
        self.markdownPreview = MarkdownPreviewController(documentID: document.documentID)
        self.pipeline = pipeline
        self.commandContinuation = continuation
        self.previewInterpretation = document.documentFormat.defaultPreviewInterpretation
        self.currentSettings = extensionStore.load()

        super.init(window: window)

        window.delegate = self
        splitView.delegate = self
        configureToolbarAndControls(on: window)
        wireChildCallbacks()
        startPipelineConsumer(stream: stream)
        registerObservers(on: window)

        syncPreviewMediaContext()
        syncEditorMarkdownBehavior()
        updateSurfaceColorsForAppearance()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureToolbarAndControls(on window: NSWindow) {
        modeControl.onSelectSegment = { [weak self] index, isPointer in
            self?.modeSegmentChanged(index, isPointer: isPointer) ?? false
        }
        modeControl.shortcutHintProvider = { [weak self] index in
            guard let self else { return nil }
            switch (self.modeStateMachine.mode, index) {
            case (.editor, 1), (.preview, 1):
                return "⇧⌘R"
            case (.editor, 2), (.preview, 0), (.split, 2):
                return "⌘R"
            case (.split(let prev), 0):
                return prev == .editor ? "⇧⌘R" : nil
            default:
                return nil
            }
        }

        let toolbar = NSToolbar(identifier: "SuttoMinimalToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.showsBaselineSeparator = false
        window.toolbar = toolbar
        mindMapButton.onToggle = { [weak self] in
            self?.toggleMindMapView(nil)
        }
        syncMindMapToolbarVisibility()
        updateHeaderChromeGeometry()
    }

    private func wireChildCallbacks() {
        textView.delegate = self
        textView.onCompositionEnded = { [weak self] in
            guard let self else { return }
            self.isComposingIME = false
            self.flushPlainTextAfterIMEIfNeeded()
            (self.document as? SuttoDocument)?.handleIMECompositionEnded()
            if self.modeStateMachine.commitIMEComposition() {
                self.applyDisplayModeTransition()
            }
            if self.pendingPostIME.showGoToLine {
                self.pendingPostIME.showGoToLine = false
                self.showGoToLine(nil)
            }
            if let fragment = self.pendingPostIME.fragmentJump,
               !self.modeStateMachine.mode.showsPreview || !self.markdownPreview.renderedBlocks.isEmpty
            {
                self.pendingPostIME.fragmentJump = nil
                self.jumpToHeadingFragment(fragment)
            }
        }
        textView.onIMEStateChanged = { [weak self] composing in
            guard let self else { return }
            self.isComposingIME = composing
            if !composing {
                self.flushPlainTextAfterIMEIfNeeded()
            }
            self.commandContinuation.yield(.setIMEComposing(composing))
        }
        textView.onZoomChanged = { [weak self] fontSize in
            guard let self else { return }
            self.markdownPreview.updateZoom(scale: self.textView.zoomScale)
            if let plain = self.plainTextReadView, !plain.isHidden {
                if self.isIMEActive {
                    self.pendingPostIME.plainTextNeedsResync = true
                } else {
                    plain.setText(self.editorText, fontSize: fontSize)
                }
            }
        }
        textView.onDropIntentChanged = { [weak self] intent in
            self?.setDropIntent(intent)
        }
        textView.onMediaDropped = { [weak self] urls, dropIndex in
            self?.handleMediaDropped(urls, insertionIndex: dropIndex)
        }
        textView.onClipboardImagePasted = { [weak self] pngData, replacementRange in
            self?.handleClipboardImagePasted(pngData, replacementRange: replacementRange)
        }
        textView.onFilesDropped = { urls in
            for url in urls {
                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                    if let error {
                        Task { @MainActor in NSApp.presentError(error) }
                    }
                }
            }
        }

        markdownPreview.onUserManualScroll = { [weak self] _ in
            self?.scrollSyncState.userScrolledPreviewManually()
        }
        markdownPreview.onScrollOffsetChanged = { [weak self] scrollY in
            guard let self else { return }
            self.previewScrollOffsetY = scrollY
            self.updateMeltingHeaderOpacity()
        }
        markdownPreview.onToggleTask = { [weak self] generation, blockIndex, blockHash, relUTF16, checked in
            self?.handlePreviewTaskToggle(
                generation: generation,
                blockIndex: blockIndex,
                blockHash: blockHash,
                relUTF16: relUTF16,
                checked: checked
            )
        }
        markdownPreview.onJumpToBlock = { [weak self] generation, blockIndex in
            self?.jumpFromPreviewToBlock(generation: generation, blockIndex: blockIndex)
        }
        markdownPreview.onJumpToLine = { [weak self] lineStart, utf16Start in
            self?.jumpFromPreviewToLine(lineStart: lineStart, utf16Start: utf16Start)
        }
        markdownPreview.onFindCountUpdated = { [weak self] cur, total, capped in
            self?.previewFindBar.updateMatchCount(current: cur, total: total, capped: capped)
        }
        markdownPreview.onOpenRelativeMarkdown = { [weak self] resolved in
            self?.openRelativeMarkdownLink(resolved)
        }

        outlineOverlayView.onSelectHeading = { [weak self] heading in
            self?.jumpToOutlineHeading(heading)
        }
        outlineOverlayView.onDismiss = { [weak self] in
            guard let self else { return }
            if self.modeStateMachine.mode.showsEditor {
                self.window?.makeFirstResponder(self.textView)
            }
        }

        previewFindBar.onQueryChanged = { [weak self] query in
            guard let self else { return }
            self.markdownPreview.findInPreview(query: query) { [weak self] cur, total, capped in
                self?.previewFindBar.updateMatchCount(current: cur, total: total, capped: capped)
            }
        }
        previewFindBar.onFindNext = { [weak self] in
            self?.stepPreviewFind(delta: 1)
        }
        previewFindBar.onFindPrevious = { [weak self] in
            self?.stepPreviewFind(delta: -1)
        }
        previewFindBar.onDismiss = { [weak self] in
            self?.markdownPreview.clearFindInPreview()
            self?.updateHeaderChromeGeometry()
        }
    }

    private func registerObservers(on window: NSWindow) {
        observerBag.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: editorScrollView.contentView
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleEditorScrolled() }
        }
        observerBag.addObserver(forName: AppDelegate.extensionSettingsDidChangeNotification) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadExtensionSettings() }
        }
        observerBag.addObserver(forName: AppDelegate.appPreferencesDidChangeNotification) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.syncPreviewMediaContext()
                self.syncEditorMarkdownBehavior()
                self.syncAppearance()
            }
        }
        observerBag.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            center: NSWorkspace.shared.notificationCenter
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateSurfaceColorsForAppearance() }
        }
        observerBag.addObserver(forName: NSColor.systemColorsDidChangeNotification) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncAppearance() }
        }
        observerBag.store(window.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.syncAppearance() }
        })
        observerBag.store(window.observe(\.contentLayoutRect, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.updateHeaderChromeGeometry() }
        })
    }

    public var currentDisplayMode: DisplayMode {
        modeStateMachine.mode
    }

    public var editorText: String {
        textView.string
    }

    public var plainTextPreviewText: String? {
        plainTextReadView?.textView.string
    }

    public var isWindowDarkMode: Bool {
        (window?.effectiveAppearance ?? NSApp.effectiveAppearance).isDarkAppearance
    }

    public func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        (document as? NSDocument)?.undoManager
    }

    public func windowDidResize(_ notification: Notification) {
        updateHeaderChromeGeometry()
    }

    public func windowDidResignKey(_ notification: Notification) {
        modeControl.dismissTooltipImmediately()
        mindMapButton.dismissTooltipImmediately()
    }

    public func windowWillClose(_ notification: Notification) {
        modeControl.dismissTooltipImmediately()
        mindMapButton.dismissTooltipImmediately()
        zoomPillView.hideImmediately()
        previewFindBar.dismiss(notify: false)
        outlineOverlayView.dismiss(notify: false)
        goToLineOverlayView?.dismiss(restoreFocus: false)
        textView.onEditDelta = nil
        allowedDroppedMediaURLs.removeAll()
        observerBag.invalidateAll()
        markdownPreview.cleanupOnClose()
        commandContinuation.yield(.deactivate)
        commandContinuation.finish()
        commandConsumerTask?.cancel()
    }

    public func loadInitialText(_ text: String) {
        isProgrammaticEditorLoad = true
        textView.setPlainStringPreservingAttributes(text)
        let zeroRange = [NSValue(range: NSRange(location: 0, length: 0))]
        textView.setSelectedRanges(zeroRange, affinity: .downstream, stillSelecting: false)
        savedSelectedRanges = zeroRange
        savedSelectionAffinity = .downstream
        isProgrammaticEditorLoad = false

        if let doc = document as? SuttoDocument, !userOverrodePreviewInterpretation {
            previewInterpretation = doc.documentFormat.defaultPreviewInterpretation
        }
        syncPreviewMediaContext()
        syncEditorMarkdownBehavior()
        syncMindMapToolbarVisibility()
        documentGeneration &+= 1

        if modeStateMachine.mode.showsPreview {
            refreshActivePreview(forceFullRefresh: true)
        }
    }

    public func applyExternalCleanReload(_ text: String) {
        isProgrammaticEditorLoad = true
        let restored = textView.reloadTextPreservingViewport(text, snapSelection: true)
        if !restored.ranges.isEmpty {
            savedSelectedRanges = restored.ranges
            savedSelectionAffinity = restored.affinity
        }
        isProgrammaticEditorLoad = false

        documentGeneration &+= 1
        if modeStateMachine.mode.showsPreview {
            if previewInterpretation == .markdown && markdownPreview.lastAppliedGeneration != 0 {
                commandContinuation.yield(.resyncSnapshot(snapshot: editorText, generation: documentGeneration))
            } else {
                refreshActivePreview(forceFullRefresh: true)
            }
        }
    }

    public func documentFormatDidUpdate(_ format: DocumentFileFormat) {
        syncPreviewMediaContext()
        if !userOverrodePreviewInterpretation {
            let next = format.defaultPreviewInterpretation
            if next != previewInterpretation {
                previewInterpretation = next
                if next == .plainText {
                    exitMindMapModeIfNeeded()
                }
                syncEditorMarkdownBehavior()
                syncMindMapToolbarVisibility()
                if modeStateMachine.mode.showsPreview {
                    refreshActivePreview(forceFullRefresh: true)
                }
                return
            }
        }
        syncEditorMarkdownBehavior()
        syncMindMapToolbarVisibility()
    }

    func syncEditorMarkdownBehavior() {
        let isMarkdownPreview = (previewInterpretation == .markdown)
        let isMarkdownFormat = (document as? SuttoDocument)?.documentFormat != .plainText
        let prefs = preferencesStore.load()
        textView.isMarkdownSyntaxHighlightingEnabled = isMarkdownPreview && prefs.syntaxHighlightingEnabled
        textView.isSmartMarkdownEditingEnabled = isMarkdownFormat
        textView.editorFontStyle = prefs.editorFontStyle
        textView.editorLineWidth = prefs.editorLineWidth
        textView.tabWidth = prefs.tabWidth
        textView.wrapLinesEnabled = prefs.wrapLinesEnabled
        markdownPreview.updateColumnWidth(maxPx: prefs.editorLineWidth.previewColumnMaxPx)
    }

    private func ensureReadOnlyBannerView() -> SuttoReadOnlyBannerView? {
        if let existing = readOnlyBannerView {
            return existing
        }
        guard let root = window?.contentView else { return nil }
        let titleH = currentTitlebarHeight
        let banner = SuttoReadOnlyBannerView(frame: NSRect(
            x: 0,
            y: root.bounds.height - titleH - SuttoReadOnlyBannerView.barHeight,
            width: root.bounds.width,
            height: SuttoReadOnlyBannerView.barHeight
        ))
        banner.onSelectEncoding = { [weak self] encoding in
            (self?.document as? SuttoDocument)?.switchReadOnlyEncoding(to: encoding)
        }
        banner.onSaveUTF8Copy = { [weak self] in
            (self?.document as? SuttoDocument)?.saveUTF8Copy(nil)
        }
        root.addSubview(banner, positioned: .above, relativeTo: meltingHeaderView)
        readOnlyBannerView = banner
        return banner
    }

    func ensureGoToLineOverlayView() -> SuttoGoToLineOverlayView? {
        if let existing = goToLineOverlayView {
            return existing
        }
        guard let root = window?.contentView else { return nil }
        let overlay = SuttoGoToLineOverlayView(frame: root.bounds)
        overlay.onJumpToLine = { [weak self] zeroBasedLine in
            self?.jumpToSourceLineFromOverlay(zeroBasedLine)
        }
        overlay.onDismissFallbackFocus = { [weak self] in
            guard let self else { return }
            if self.modeStateMachine.mode.showsEditor {
                self.window?.makeFirstResponder(self.textView)
            }
        }
        root.addSubview(overlay, positioned: .above, relativeTo: outlineOverlayView)
        goToLineOverlayView = overlay
        return overlay
    }

    public func applyReadOnlyEncodingState(_ encoding: FallbackTextEncoding?) {
        let isReadOnly = (encoding != nil)
        textView.isEditable = !isReadOnly
        markdownPreview.setReadOnly(isReadOnly)
        if let encoding {
            ensureReadOnlyBannerView()?.configure(encoding: encoding)
        } else {
            readOnlyBannerView?.configure(encoding: nil)
        }
        updateHeaderChromeGeometry()
    }

    public override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeFirstResponder(textView)
    }

    public func textDidChange(_ notification: Notification) {
        guard !isProgrammaticEditorLoad else { return }
        if textView.onEditDelta == nil {
            documentGeneration &+= 1
        }
        if modeStateMachine.mode == .editor {
            modeControl.setWritingQuietMode(true, animated: true)
            mindMapButton.setWritingQuietMode(true, animated: true)
        }
        (document as? SuttoDocument)?.editorTextDidChange()
    }

    func updateSavedSelectionFromEditor() {
        savedSelectedRanges = textView.selectedRanges
        savedSelectionAffinity = textView.selectionAffinity
    }

    private func modeSegmentChanged(_ selectedIndex: Int, isPointer: Bool) -> Bool {
        let target: DisplayMode
        switch selectedIndex {
        case 0:
            target = .editor
        case 1:
            let prev: SingleDisplayMode = modeStateMachine.mode == .preview ? .preview : .editor
            target = .split(previousSingle: prev)
        default:
            target = .preview
        }
        if modeStateMachine.handle(.selectMode(target), isComposingIME: textView.hasMarkedText()) {
            applyDisplayModeTransition(animatedControl: isPointer, restoreEditorFocus: isPointer)
            return true
        }
        return false
    }

    private func syncModeControl(animated: Bool) {
        modeControl.setWritingQuietMode(false, animated: animated)
        mindMapButton.setWritingQuietMode(false, animated: animated)
        switch modeStateMachine.mode {
        case .editor:
            modeControl.setSelectedSegment(0, animated: animated)
        case .split:
            modeControl.setSelectedSegment(1, animated: animated)
        case .preview:
            modeControl.setSelectedSegment(2, animated: animated)
        }
    }

    private var currentTitlebarHeight: CGFloat {
        guard let window else { return 38.0 }
        let h = window.frame.height - window.contentLayoutRect.height
        return max(34.0, h > 1 ? h : 38.0)
    }

    var currentTopChromeHeight: CGFloat {
        let bannerH: CGFloat = (readOnlyBannerView?.isHidden == false) ? SuttoReadOnlyBannerView.barHeight : 0
        return currentTitlebarHeight + bannerH
    }

    func updateHeaderChromeGeometry() {
        guard let root = window?.contentView else { return }
        let titleH = currentTitlebarHeight
        let topChromeH = currentTopChromeHeight
        meltingHeaderView.frame = NSRect(x: 0, y: root.bounds.height - titleH, width: root.bounds.width, height: titleH)
        readOnlyBannerView?.frame = NSRect(x: 0, y: root.bounds.height - topChromeH, width: root.bounds.width, height: SuttoReadOnlyBannerView.barHeight)
        let findBarW: CGFloat = min(312, max(220, root.bounds.width - 32))
        previewFindBar.frame = NSRect(x: root.bounds.width - findBarW - 16, y: root.bounds.height - topChromeH - 44, width: findBarW, height: 36)
        let pillContainerW = min(max(160, root.bounds.width - 32), 460)
        // Drop pill cleanly below the top-right find bar when both could overlap horizontally
        let pillWouldOverlapFindBar = !previewFindBar.isHidden && (root.bounds.width - pillContainerW) * 0.5 + pillContainerW > previewFindBar.frame.minX - 8
        let pillY = root.bounds.height - topChromeH - (pillWouldOverlapFindBar ? 92 : 48)
        zoomPillView.frame = NSRect(x: floor((root.bounds.width - pillContainerW) * 0.5), y: pillY, width: pillContainerW, height: 36)
        let desiredInsets = NSEdgeInsets(top: topChromeH, left: 0, bottom: 0, right: 0)
        if abs(editorScrollView.contentInsets.top - topChromeH) >= 0.5 {
            let wasAtTop = editorScrollView.contentView.bounds.origin.y <= -editorScrollView.contentInsets.top + 1.0
            editorScrollView.contentInsets = desiredInsets
            if wasAtTop {
                editorScrollView.contentView.scroll(to: NSPoint(x: 0, y: -topChromeH))
                editorScrollView.reflectScrolledClipView(editorScrollView.contentView)
            }
        }
        plainTextReadView?.setTopContentInset(topChromeH)
        markdownPreview.updateHeaderInset(topChromeH + 24.0)
        updateMeltingHeaderOpacity()
    }

    func updateMeltingHeaderOpacity() {
        let editorScrolled = max(0, editorScrollView.contentView.bounds.origin.y + editorScrollView.contentInsets.top)
        let effectiveScroll: CGFloat = switch modeStateMachine.mode {
        case .editor:
            editorScrolled
        case .preview:
            previewPaneScrollOffset
        case .split:
            max(editorScrolled, previewPaneScrollOffset)
        }
        meltingHeaderView.setScrollOffset(effectiveScroll)
    }

    private func syncAppearance() {
        let appearance = window?.effectiveAppearance ?? NSApp.effectiveAppearance
        markdownPreview.updateAppearance(
            isDark: appearance.isDarkAppearance,
            accentHex: SuttoTheme.accentHexCSS(for: appearance)
        )
        updateSurfaceColorsForAppearance()
    }

    private func updateSurfaceColorsForAppearance() {
        let appearance = window?.effectiveAppearance ?? NSApp.effectiveAppearance
        appearance.performAsCurrentDrawingAppearance {
            previewHostView.layer?.backgroundColor = SuttoTheme.canvasBackground.cgColor
        }
        dropOverlayView.updateAppearanceColors()
        outlineOverlayView.updateAppearanceColors()
        goToLineOverlayView?.updateAppearanceColors()
        readOnlyBannerView?.updateAppearanceColors()
        previewFindBar.updateAppearanceColors()
        meltingHeaderView.updateAppearanceColors()
        modeControl.refreshAccessibilityTheme()
        mindMapButton.refreshAccessibilityTheme()
        splitView.refreshDividerColors()
        textView.scheduleViewportSyntaxHighlight()
    }

    private func setDropIntent(_ intent: EditorDropIntent?) {
        guard intent != activeDropIntent else { return }
        activeDropIntent = intent
        if let intent {
            dropOverlayView.updateIntent(intent)
        }
        let visible = (intent != nil)
        if let parentBounds = dropOverlayView.superview?.bounds {
            dropOverlayView.frame = parentBounds.insetBy(dx: 8, dy: 8)
        }
        let duration: CFTimeInterval = SuttoTheme.shouldReduceMotion ? 0.0 : (visible ? 0.14 : 0.12)
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(SuttoTheme.easeOutTimingFunction)
        dropOverlayView.layer?.opacity = visible ? 1.0 : 0.0
        CATransaction.commit()
    }

    func applyDisplayModeTransition(animatedControl: Bool = false, restoreEditorFocus: Bool = true) {
        let mode = modeStateMachine.mode
        syncModeControl(animated: animatedControl)

        if !editorScrollView.isHidden {
            updateSavedSelectionFromEditor()
        }

        let editorTopLine = textView.viewportTopSourceLine()
        let wasShowingPreview = !previewHostView.isHidden

        switch mode {
        case .editor:
            dismissPreviewFindBar(updateChrome: false)
            editorScrollView.isHidden = false
            previewHostView.isHidden = true
            splitView.adjustSubviews()
            textView.usesCenteredMeasure = true
            textView.updateAdaptiveInsets()
            textView.onEditDelta = nil
            markdownPreview.markHidden()
            commandContinuation.yield(.deactivate)

            textView.restoreClampedSelection(savedSelectedRanges, affinity: savedSelectionAffinity)
            if restoreEditorFocus {
                window?.makeFirstResponder(textView)
            }

        case .preview:
            editorScrollView.isHidden = true
            previewHostView.isHidden = false
            splitView.adjustSubviews()
            scrollSyncState.reset()
            installEditorDeltaHookIfNeeded()
            refreshActivePreview(forceFullRefresh: !wasShowingPreview && markdownPreview.lastAppliedGeneration != documentGeneration)
            syncPreviewScroll(toSourceLine: editorTopLine)

        case .split:
            editorScrollView.isHidden = false
            previewHostView.isHidden = false
            textView.usesCenteredMeasure = false
            splitView.adjustSubviews()
            let half = floor(splitView.bounds.width * 0.5)
            if half > 100 {
                splitView.setPosition(half, ofDividerAt: 0)
            }
            textView.updateAdaptiveInsets()
            lastEditorScrollOriginY = editorScrollView.contentView.bounds.origin.y
            scrollSyncState.reset()
            installEditorDeltaHookIfNeeded()
            refreshActivePreview(forceFullRefresh: !wasShowingPreview && markdownPreview.lastAppliedGeneration != documentGeneration)
            syncPreviewScroll(toSourceLine: editorTopLine)
            if restoreEditorFocus {
                window?.makeFirstResponder(textView)
            }
        }
        updateMeltingHeaderOpacity()
    }

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, .suttoMindMapToggle, .suttoModeSwitcher]
    }

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        shouldShowMindMapToolbarButton
            ? [.flexibleSpace, .suttoMindMapToggle, .suttoModeSwitcher]
            : [.flexibleSpace, .suttoModeSwitcher]
    }

    public func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        if itemIdentifier == .suttoMindMapToggle {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.view = mindMapButton
            item.label = L10n.tr("toolbar.mindMap.tooltip", fallback: "Mind Map View")
            return item
        }
        guard itemIdentifier == .suttoModeSwitcher else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.view = modeControl
        item.label = L10n.tr("toolbar.mode.label", fallback: "View Mode")
        return item
    }

    public func splitView(
        _ splitView: NSSplitView,
        constrainMinCoordinate proposedMinimumPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        max(proposedMinimumPosition, 220)
    }

    public func splitView(
        _ splitView: NSSplitView,
        constrainMaxCoordinate proposedMaximumPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        min(proposedMaximumPosition, splitView.bounds.width - 220)
    }

    public func splitViewDidResizeSubviews(_ notification: Notification) {
        splitView.updateTrackingAreas()
    }
}
