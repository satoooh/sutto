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

@MainActor
public final class SuttoWindowController: NSWindowController, NSTextViewDelegate, NSWindowDelegate, NSToolbarDelegate, NSSplitViewDelegate, NSMenuItemValidation {
    public let textView: SuttoTextView
    public let markdownPreview: MarkdownPreviewController

    private let splitView: NSSplitView
    private let editorScrollView: NSScrollView
    private let previewHostView: NSView
    private var plainTextReadView: PlainTextReadView?
    private let modeSegmentedControl: NSSegmentedControl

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
        window.isRestorable = false
        window.center()

        let splitView = NSSplitView(frame: contentRect)
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.autoresizingMask = [.width, .height]

        let editorScrollView = NSScrollView(frame: contentRect)
        editorScrollView.hasVerticalScroller = true
        editorScrollView.hasHorizontalScroller = false
        editorScrollView.autohidesScrollers = true
        editorScrollView.borderType = .noBorder
        editorScrollView.autoresizingMask = [.width, .height]
        editorScrollView.drawsBackground = true
        editorScrollView.backgroundColor = .textBackgroundColor
        editorScrollView.contentView.postsBoundsChangedNotifications = true

        let textView = SuttoTextView.makeTextKit2Editor(frame: contentRect)
        editorScrollView.documentView = textView

        let previewHostView = NSView(frame: contentRect)
        previewHostView.autoresizingMask = [.width, .height]

        splitView.addArrangedSubview(editorScrollView)
        splitView.addArrangedSubview(previewHostView)
        previewHostView.isHidden = true

        window.contentView = splitView

        let segmented = NSSegmentedControl(
            labels: ["Edit", "Split", "Preview"],
            trackingMode: .selectOne,
            target: nil,
            action: nil
        )
        segmented.segmentStyle = .automatic
        segmented.selectedSegment = 0

        let pipeline = PreviewPipeline(documentID: document.documentID)
        let (stream, continuation) = AsyncStream<PipelineCommand>.makeStream()

        self.splitView = splitView
        self.editorScrollView = editorScrollView
        self.textView = textView
        self.previewHostView = previewHostView
        self.modeSegmentedControl = segmented
        self.markdownPreview = MarkdownPreviewController(documentID: document.documentID)
        self.pipeline = pipeline
        self.commandContinuation = continuation
        self.previewInterpretation = document.documentFormat.defaultPreviewInterpretation
        self.currentSettings = ExtensionSettingsStore().load()

        super.init(window: window)

        window.delegate = self
        splitView.delegate = self
        segmented.target = self
        segmented.action = #selector(modeSegmentChanged(_:))

        let toolbar = NSToolbar(identifier: "SuttoMinimalToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.showsBaselineSeparator = false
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
            }
        }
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

    public func windowWillClose(_ notification: Notification) {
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
            applyDisplayModeTransition()
        }
    }

    @IBAction public func toggleSplitView(_ sender: Any?) {
        if modeStateMachine.handle(.toggleSplit, isComposingIME: textView.hasMarkedText()) {
            applyDisplayModeTransition()
        }
    }

    @IBAction public func togglePreviewAsMarkdown(_ sender: Any?) {
        userOverrodePreviewInterpretation = true
        previewInterpretation = (previewInterpretation == .markdown) ? .plainText : .markdown
        if modeStateMachine.mode.showsPreview {
            refreshActivePreview(forceFullRefresh: true)
        }
    }

    @objc private func modeSegmentChanged(_ sender: NSSegmentedControl) {
        let target: DisplayMode
        switch sender.selectedSegment {
        case 0:
            target = .editor
        case 1:
            let prev: SingleDisplayMode = modeStateMachine.mode == .preview ? .preview : .editor
            target = .split(previousSingle: prev)
        default:
            target = .preview
        }
        if modeStateMachine.handle(.selectMode(target), isComposingIME: textView.hasMarkedText()) {
            applyDisplayModeTransition()
        } else {
            syncModeSegmentedControl()
        }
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

    private func syncModeSegmentedControl() {
        switch modeStateMachine.mode {
        case .editor:
            modeSegmentedControl.selectedSegment = 0
        case .split:
            modeSegmentedControl.selectedSegment = 1
        case .preview:
            modeSegmentedControl.selectedSegment = 2
        }
    }

    private func applyDisplayModeTransition() {
        let mode = modeStateMachine.mode
        syncModeSegmentedControl()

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
            splitView.adjustSubviews()
            let half = floor(splitView.bounds.width * 0.5)
            if half > 100 {
                splitView.setPosition(half, ofDividerAt: 0)
            }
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
        item.view = modeSegmentedControl
        item.label = "View Mode"
        item.toolTip = "Switch between Edit, Split (⇧⌘R), and Preview (⌘R)"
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
}
