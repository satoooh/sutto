import AppKit
import SuttoCore

private extension NSToolbarItem.Identifier {
    static let suttoModeSwitcher = NSToolbarItem.Identifier("sutto.toolbar.modeSwitcher")
}

private enum PipelineCommand: Sendable {
    case activate(snapshot: String, generation: UInt64, settings: ExtensionSettings, isComposingIME: Bool, forceFullRefresh: Bool)
    case enqueueDelta(EditDelta)
    case resyncSnapshot(snapshot: String, generation: UInt64)
    case setIMEComposing(Bool)
    case updateSettings(ExtensionSettings)
    case deactivate
}

private final class SuttoSplitView: NSSplitView {
    private var isDividerHovered = false
    private var dividerTrackingArea: NSTrackingArea?

    override var dividerThickness: CGFloat { 1.0 }

    override var dividerColor: NSColor {
        isDividerHovered ? SuttoTheme.accentTint.withAlphaComponent(0.55) : SuttoTheme.hairlineSeparator
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = dividerTrackingArea {
            removeTrackingArea(existing)
            dividerTrackingArea = nil
        }
        let bothVisible = arrangedSubviews.count == 2
            && !arrangedSubviews[0].isHidden
            && !arrangedSubviews[1].isHidden
        guard bothVisible else {
            if isDividerHovered {
                isDividerHovered = false
                needsDisplay = true
            }
            return
        }
        let divX = arrangedSubviews[0].frame.maxX
        let hitRect = NSRect(x: max(0, divX - 4), y: 0, width: 9, height: bounds.height)
        let area = NSTrackingArea(
            rect: hitRect,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        dividerTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isDividerHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isDividerHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let bothVisible = arrangedSubviews.count == 2
            && !arrangedSubviews[0].isHidden
            && !arrangedSubviews[1].isHidden
        if event.clickCount == 2, bothVisible {
            let pt = convert(event.locationInWindow, from: nil)
            let divX = arrangedSubviews[0].frame.maxX
            if abs(pt.x - divX) <= 6 {
                let half = floor(bounds.width * 0.5)
                if half > 100 {
                    setPosition(half, ofDividerAt: 0)
                    updateTrackingAreas()
                    return
                }
            }
        }
        super.mouseDown(with: event)
        updateTrackingAreas()
    }
}

private final class DropHighlightOverlayView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 2
        layer?.opacity = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

@MainActor
public final class SuttoWindowController: NSWindowController, NSTextViewDelegate, NSWindowDelegate, NSToolbarDelegate, NSSplitViewDelegate, NSMenuItemValidation {
    public let textView: SuttoTextView
    public let markdownPreview: MarkdownPreviewController

    private let splitView: NSSplitView
    private let editorScrollView: NSScrollView
    private let previewHostView: NSView
    private var plainTextReadView: PlainTextReadView?
    private let modeControl: SuttoModeControl
    private let dropOverlayView: DropHighlightOverlayView

    private let pipeline: PreviewPipeline
    private let commandContinuation: AsyncStream<PipelineCommand>.Continuation
    private var commandConsumerTask: Task<Void, Never>?

    private var modeStateMachine = DisplayModeStateMachine()
    private var scrollSyncState = ScrollSyncState()
    private var previewInterpretation: PreviewInterpretation
    private var userOverrodePreviewInterpretation = false
    private var documentGeneration: UInt64 = 1

    private var savedSelectedRanges: [NSValue] = [NSValue(range: NSRange(location: 0, length: 0))]
    private var savedSelectionAffinity: NSSelectionAffinity = .downstream
    private var lastEditorScrollOriginY: CGFloat = 0
    private var isProgrammaticEditorLoad = false
    private var currentSettings: ExtensionSettings

    nonisolated(unsafe) private var scrollObserver: NSObjectProtocol?
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?
    nonisolated(unsafe) private var appearanceObservation: NSKeyValueObservation?

    public init(document: SuttoDocument) {
        let contentRect = NSRect(x: 0, y: 0, width: 920, height: 680)
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 480, height: 340)
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = false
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

        let dropOverlayView = DropHighlightOverlayView(frame: contentRect.insetBy(dx: 8, dy: 8))
        rootContainer.addSubview(dropOverlayView)

        window.contentView = rootContainer

        let modeControl = SuttoModeControl(specs: [
            .init(
                title: L10n.tr("toolbar.mode.edit", fallback: "Edit"),
                inactiveSymbolName: "square.and.pencil",
                activeSymbolName: "square.and.pencil",
                shortcutHint: "⌘R",
                accessibilityTitle: L10n.tr("toolbar.mode.edit", fallback: "Edit")
            ),
            .init(
                title: L10n.tr("toolbar.mode.split", fallback: "Split"),
                inactiveSymbolName: "rectangle.split.2x1",
                activeSymbolName: "rectangle.split.2x1.fill",
                shortcutHint: "⇧⌘R",
                accessibilityTitle: L10n.tr("toolbar.mode.split", fallback: "Split")
            ),
            .init(
                title: L10n.tr("toolbar.mode.preview", fallback: "Preview"),
                inactiveSymbolName: "doc.richtext",
                activeSymbolName: "doc.richtext.fill",
                shortcutHint: "⌘R",
                accessibilityTitle: L10n.tr("toolbar.mode.preview", fallback: "Preview")
            )
        ])

        let pipeline = PreviewPipeline(documentID: document.documentID)
        let (stream, continuation) = AsyncStream<PipelineCommand>.makeStream()

        self.splitView = splitView
        self.editorScrollView = editorScrollView
        self.textView = textView
        self.previewHostView = previewHostView
        self.modeControl = modeControl
        self.dropOverlayView = dropOverlayView
        self.markdownPreview = MarkdownPreviewController(documentID: document.documentID)
        self.pipeline = pipeline
        self.commandContinuation = continuation
        self.previewInterpretation = document.documentFormat.defaultPreviewInterpretation
        self.currentSettings = ExtensionSettingsStore().load()

        super.init(window: window)

        window.delegate = self
        splitView.delegate = self
        modeControl.onSelectSegment = { [weak self] index in
            self?.modeSegmentChanged(index) ?? false
        }
        modeControl.shortcutHintProvider = { [weak self] index in
            guard let self else { return nil }
            switch (self.modeStateMachine.mode, index) {
            case (.editor, 1), (.preview, 1), (.split, 1):
                return "⇧⌘R"
            case (.editor, 2), (.split, 2):
                return "⌘R"
            case (.preview, 0):
                return "⌘R"
            default:
                return nil
            }
        }

        let toolbar = NSToolbar(identifier: "SuttoMinimalToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.showsBaselineSeparator = true
        window.toolbar = toolbar

        textView.delegate = self
        textView.onCompositionEnded = { [weak self] in
            guard let self else { return }
            (self.document as? SuttoDocument)?.handleIMECompositionEnded()
            if self.modeStateMachine.commitIMEComposition() {
                self.applyDisplayModeTransition()
            }
        }
        textView.onIMEStateChanged = { [weak self] composing in
            self?.commandContinuation.yield(.setIMEComposing(composing))
        }
        textView.onZoomChanged = { [weak self] fontSize in
            guard let self else { return }
            self.markdownPreview.updateZoom(scale: self.textView.zoomScale)
            if let plain = self.plainTextReadView, !plain.isHidden {
                plain.setText(self.editorText, fontSize: fontSize)
            }
        }
        textView.onFileDragHighlightChanged = { [weak self] active in
            self?.setDropHighlightVisible(active)
        }
        textView.onFilesDropped = { urls in
            for url in urls {
                NSDocumentController.shared.openDocument(
                    withContentsOf: url,
                    display: true
                ) { _, _, error in
                    if let error {
                        Task { @MainActor in
                            NSApp.presentError(error)
                        }
                    }
                }
            }
        }

        markdownPreview.onUserManualScroll = { [weak self] _ in
            self?.scrollSyncState.userScrolledPreviewManually()
        }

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

        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: editorScrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleEditorScrolled()
            }
        }

        settingsObserver = NotificationCenter.default.addObserver(
            forName: AppDelegate.extensionSettingsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reloadExtensionSettings()
            }
        }

        appearanceObservation = window.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.markdownPreview.updateAppearance(isDark: self.isWindowDarkMode)
                self.updateSurfaceColorsForAppearance()
            }
        }
        updateSurfaceColorsForAppearance()
    }

    deinit {
        if let observer = scrollObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = settingsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        appearanceObservation?.invalidate()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public var currentDisplayMode: DisplayMode {
        modeStateMachine.mode
    }

    public var editorText: String {
        textView.string
    }

    public var isWindowDarkMode: Bool {
        guard let appearance = window?.effectiveAppearance ?? NSApp.effectiveAppearance as NSAppearance? else {
            return false
        }
        return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    public func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        (document as? NSDocument)?.undoManager
    }

    public func windowDidResignKey(_ notification: Notification) {
        modeControl.dismissTooltipImmediately()
    }

    public func windowWillClose(_ notification: Notification) {
        modeControl.dismissTooltipImmediately()
        textView.onEditDelta = nil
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
        documentGeneration &+= 1

        if modeStateMachine.mode.showsPreview {
            refreshActivePreview(forceFullRefresh: true)
        }
    }

    public func documentFormatDidUpdate(_ format: DocumentFileFormat) {
        guard !userOverrodePreviewInterpretation else { return }
        let next = format.defaultPreviewInterpretation
        guard next != previewInterpretation else { return }
        previewInterpretation = next
        if modeStateMachine.mode.showsPreview {
            refreshActivePreview(forceFullRefresh: true)
        }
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
        if let doc = document as? SuttoDocument {
            doc.editorTextDidChange()
        }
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
        if modeStateMachine.mode.showsPreview {
            refreshActivePreview(forceFullRefresh: true)
        }
    }

    private func modeSegmentChanged(_ selectedIndex: Int) -> Bool {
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
            applyDisplayModeTransition(animatedControl: true)
            return true
        }
        return false
    }

    @IBAction public func zoomIn(_ sender: Any?) {
        textView.zoomIn()
    }

    @IBAction public func zoomOut(_ sender: Any?) {
        textView.zoomOut()
    }

    @IBAction public func resetZoom(_ sender: Any?) {
        textView.resetZoom()
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(togglePreviewAsMarkdown(_:)) {
            menuItem.state = (previewInterpretation == .markdown) ? .on : .off
            return true
        }
        return true
    }

    private func syncModeControl(animated: Bool) {
        switch modeStateMachine.mode {
        case .editor:
            modeControl.setSelectedSegment(0, animated: animated)
        case .split:
            modeControl.setSelectedSegment(1, animated: animated)
        case .preview:
            modeControl.setSelectedSegment(2, animated: animated)
        }
    }

    private func updateSurfaceColorsForAppearance() {
        let appearance = window?.effectiveAppearance ?? NSApp.effectiveAppearance
        appearance.performAsCurrentDrawingAppearance {
            previewHostView.layer?.backgroundColor = SuttoTheme.canvasBackground.cgColor
            dropOverlayView.layer?.borderColor = SuttoTheme.accentTint.withAlphaComponent(0.65).cgColor
            dropOverlayView.layer?.backgroundColor = SuttoTheme.accentTint.withAlphaComponent(0.06).cgColor
        }
        splitView.needsDisplay = true
    }

    private func setDropHighlightVisible(_ visible: Bool) {
        if let parentBounds = dropOverlayView.superview?.bounds {
            dropOverlayView.frame = parentBounds.insetBy(dx: 8, dy: 8)
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(visible ? 0.16 : 0.14)
        CATransaction.setAnimationTimingFunction(SuttoTheme.easeOutTimingFunction)
        dropOverlayView.layer?.opacity = visible ? 1.0 : 0.0
        CATransaction.commit()
    }

    private func applyDisplayModeTransition(animatedControl: Bool = false) {
        let mode = modeStateMachine.mode
        syncModeControl(animated: animatedControl)

        if !editorScrollView.isHidden {
            savedSelectedRanges = textView.selectedRanges
            savedSelectionAffinity = textView.selectionAffinity
        }

        let editorTopLine = textView.viewportTopSourceLine()
        let wasShowingPreview = !previewHostView.isHidden

        switch mode {
        case .editor:
            editorScrollView.isHidden = false
            previewHostView.isHidden = true
            textView.usesCenteredMeasure = true
            textView.updateAdaptiveInsets()
            textView.onEditDelta = nil
            markdownPreview.markHidden()
            commandContinuation.yield(.deactivate)

            let maxLen = (textView.string as NSString).length
            let clampedRanges: [NSValue] = savedSelectedRanges.map { val in
                let r = val.rangeValue
                let safeLoc = min(r.location, maxLen)
                let safeLen = min(r.length, maxLen - safeLoc)
                return NSValue(range: NSRange(location: safeLoc, length: safeLen))
            }
            if !clampedRanges.isEmpty {
                textView.setSelectedRanges(clampedRanges, affinity: savedSelectionAffinity, stillSelecting: false)
            }
            window?.makeFirstResponder(textView)

        case .preview:
            editorScrollView.isHidden = true
            previewHostView.isHidden = false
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
            window?.makeFirstResponder(textView)
        }
    }

    private func installEditorDeltaHookIfNeeded() {
        guard modeStateMachine.mode.showsPreview else {
            textView.onEditDelta = nil
            return
        }
        textView.onEditDelta = { [weak self] oldRange, replacement in
            guard let self, !self.isProgrammaticEditorLoad else { return }
            self.documentGeneration &+= 1
            let gen = self.documentGeneration

            if self.previewInterpretation == .plainText {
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

    private func refreshActivePreview(forceFullRefresh: Bool) {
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
            }
            if readView.superview !== previewHostView {
                previewHostView.addSubview(readView)
            }
            readView.frame = previewHostView.bounds
            readView.isHidden = false
            readView.setText(editorText, fontSize: textView.currentFontSize)
            installEditorDeltaHookIfNeeded()
            return
        }

        plainTextReadView?.isHidden = true
        if markdownPreview.containerView.superview !== previewHostView {
            markdownPreview.containerView.frame = previewHostView.bounds
            previewHostView.addSubview(markdownPreview.containerView)
        }
        markdownPreview.ensureWebViewCreated(isDark: isWindowDarkMode, zoomScale: textView.zoomScale)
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
    }

    private func handlePipelineOutput(_ output: PreviewRenderOutput) {
        guard modeStateMachine.mode.showsPreview,
              previewInterpretation == .markdown
        else {
            return
        }
        let isFirst = markdownPreview.renderedBlocks.isEmpty
        markdownPreview.applyRenderOutput(output)
        if isFirst {
            let topLine = textView.viewportTopSourceLine()
            syncPreviewScroll(toSourceLine: topLine)
        }
    }

    private func handleEditorScrolled() {
        guard modeStateMachine.mode.showsPreview && modeStateMachine.mode.showsEditor else { return }
        let newOriginY = editorScrollView.contentView.bounds.origin.y
        guard abs(newOriginY - lastEditorScrollOriginY) >= 0.5 else { return }
        lastEditorScrollOriginY = newOriginY

        _ = scrollSyncState.editorScrolled()
        if previewInterpretation == .plainText {
            let docH = textView.bounds.height
            let visH = editorScrollView.contentView.bounds.height
            let maxY = max(1, docH - visH)
            let frac = Double(newOriginY / maxY)
            plainTextReadView?.scrollToFraction(frac)
        } else {
            let topLine = textView.viewportTopSourceLine()
            syncPreviewScroll(toSourceLine: topLine)
        }
    }

    private func syncPreviewScroll(toSourceLine line: Int) {
        guard !scrollSyncState.isAutoFollowPaused else { return }
        if previewInterpretation == .plainText {
            let docH = textView.bounds.height
            let visH = editorScrollView.contentView.bounds.height
            let maxY = max(1, docH - visH)
            let frac = Double(editorScrollView.contentView.bounds.origin.y / maxY)
            plainTextReadView?.scrollToFraction(frac)
            return
        }
        if let target = ScrollSyncState.target(forSourceLine: line, in: markdownPreview.renderedBlocks) {
            markdownPreview.scrollToTarget(target)
        }
    }

    private func reloadExtensionSettings() {
        currentSettings = ExtensionSettingsStore().load()
        commandContinuation.yield(.updateSettings(currentSettings))
    }

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, .suttoModeSwitcher]
    }

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, .suttoModeSwitcher]
    }

    public func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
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
