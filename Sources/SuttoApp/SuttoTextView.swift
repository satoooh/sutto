import AppKit
import SuttoCore

public enum EditorDropIntent: Equatable, Sendable {
    case openDocuments(Int)
    case insertImages(Int)
    case insertVideos(Int)
    case insertMedia(Int)
    case insertMediaAndOpenDocuments(mediaCount: Int, docCount: Int)
}

@MainActor
public final class SuttoTextView: NSTextView, NSTextStorageDelegate {
    public var onFilesDropped: (([URL]) -> Void)?
    public var onMediaDropped: (([URL], Int) -> Void)?
    public var onClipboardImagePasted: ((Data, NSRange) -> Void)?
    public var onDropIntentChanged: ((EditorDropIntent?) -> Void)?
    public var onCompositionEnded: (() -> Void)?
    public var onIMEStateChanged: ((Bool) -> Void)?
    public var onEditDelta: ((NSRange, String) -> Void)?
    public var onZoomChanged: ((CGFloat) -> Void)?

    public static let defaultFontSize: CGFloat = 14.0
    public static let minFontSize: CGFloat = 10.0
    public static let maxFontSize: CGFloat = 40.0

    public private(set) var currentFontSize: CGFloat = SuttoTextView.defaultFontSize
    public private(set) var didFallbackToTextKit1: Bool = false
    public var usesCenteredMeasure: Bool = true {
        didSet {
            if usesCenteredMeasure != oldValue {
                updateAdaptiveInsets()
            }
        }
    }
    public var isMarkdownSyntaxHighlightingEnabled: Bool = true {
        didSet {
            if isMarkdownSyntaxHighlightingEnabled != oldValue {
                scheduleViewportSyntaxHighlight(immediate: true)
            }
        }
    }
    public var isSmartMarkdownEditingEnabled: Bool = true
    public var editorFontStyle: EditorFontStyle = .systemMono {
        didSet {
            if editorFontStyle != oldValue {
                applyFontSize(currentFontSize)
            }
        }
    }
    public var editorLineWidth: EditorLineWidth = .standard {
        didSet {
            if editorLineWidth != oldValue {
                updateAdaptiveInsets()
            }
        }
    }
    public var tabWidth: TabWidthPreference = .two {
        didSet {
            if tabWidth != oldValue {
                applyFontSize(currentFontSize)
            }
        }
    }
    public var wrapLinesEnabled: Bool = true {
        didSet {
            if wrapLinesEnabled != oldValue {
                applyLineWrapping()
            }
        }
    }

    private var lineStartsUTF16: [Int] = [0]
    private var lineIndexDirty: Bool = false
    private var fenceIndex: MarkdownFenceIndex?
    private var cachedFont: NSFont?
    private var cachedParagraphStyle: NSParagraphStyle?
    private var cachedTextAttributes: [NSAttributedString.Key: Any] = [:]
    private var lastHighlightedRange: NSRange?
    private var highlightScheduled = false
    private let observerBag = ObserverBag()

    // Drag-session state (used by SuttoTextView+DragAndPaste.swift)
    var preDragSelectedRanges: [NSValue]?
    var preDragSelectionAffinity: NSSelectionAffinity = .downstream
    var cachedDragClassification: (mediaURLs: [URL], documentURLs: [URL], intent: EditorDropIntent?)?
    var lastPublishedDropIntent: EditorDropIntent?

    public static func makeTextKit2Editor(frame: NSRect) -> SuttoTextView {
        let contentStorage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        contentStorage.addTextLayoutManager(layoutManager)

        let container = NSTextContainer(
            size: NSSize(width: max(frame.width, 320), height: .greatestFiniteMagnitude)
        )
        container.widthTracksTextView = true
        container.heightTracksTextView = false
        layoutManager.textContainer = container

        let textView = SuttoTextView(frame: frame, textContainer: container)
        textView.configureEditorDefaults()
        return textView
    }

    private func configureEditorDefaults() {
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        smartInsertDeleteEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isEditable = true
        isSelectable = true

        isHorizontallyResizable = false
        isVerticallyResizable = true
        autoresizingMask = [.width]
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        minSize = NSSize(width: 0, height: 0)

        textContainerInset = NSSize(width: 32, height: 24)
        backgroundColor = SuttoTheme.canvasBackground
        drawsBackground = true
        insertionPointColor = SuttoTheme.accentTint

        textContentStorage?.textStorage?.delegate = self

        observerBag.addObserver(
            forName: NSTextView.willSwitchToNSLayoutManagerNotification,
            object: self
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.didFallbackToTextKit1 = true
                fputs("WARNING: SuttoTextView fell back to TextKit 1\n", stderr)
            }
        }

        applyFontSize(currentFontSize)
        registerForDraggedTypes([.fileURL])
    }

    public func editorFont(size: CGFloat) -> NSFont {
        switch editorFontStyle {
        case .systemMono:
            return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        case .proportional:
            return NSFont.systemFont(ofSize: size, weight: .regular)
        case .menlo:
            return NSFont(name: "Menlo", size: size) ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }

    private func applyLineWrapping() {
        guard let container = textContainer else { return }
        let scrollView = enclosingScrollView
        if wrapLinesEnabled {
            scrollView?.hasHorizontalScroller = false
            isHorizontallyResizable = false
            autoresizingMask = [.width]
            container.widthTracksTextView = true
            let w = max(scrollView?.contentSize.width ?? bounds.width, 320)
            container.containerSize = NSSize(width: w, height: .greatestFiniteMagnitude)
            setFrameSize(NSSize(width: w, height: bounds.height))
        } else {
            scrollView?.hasHorizontalScroller = true
            isHorizontallyResizable = true
            autoresizingMask = [.width, .height]
            container.widthTracksTextView = false
            container.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        }
        updateAdaptiveInsets()
        scheduleViewportSyntaxHighlight()
    }

    public func editorParagraphStyle(fontSize: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.60
        style.paragraphSpacing = 0
        let font = editorFont(size: fontSize)
        let spaceAdvance = max(4, (" " as NSString).size(withAttributes: [.font: font]).width)
        style.tabStops = []
        style.defaultTabInterval = ceil(spaceAdvance * CGFloat(tabWidth.rawValue))
        return style
    }

    @discardableResult
    private func rebuildCachedTextAttributes() -> (font: NSFont, paragraphStyle: NSParagraphStyle, attributes: [NSAttributedString.Key: Any]) {
        let f = editorFont(size: currentFontSize)
        let p = editorParagraphStyle(fontSize: currentFontSize)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: f,
            .foregroundColor: SuttoTheme.primaryInk,
            .paragraphStyle: p
        ]
        cachedFont = f
        cachedParagraphStyle = p
        cachedTextAttributes = attrs
        return (f, p, attrs)
    }

    private func currentTextAttributes() -> [NSAttributedString.Key: Any] {
        if cachedTextAttributes.isEmpty {
            return rebuildCachedTextAttributes().attributes
        }
        return cachedTextAttributes
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateAdaptiveInsets()
    }

    public func updateAdaptiveInsets() {
        let availableWidth = enclosingScrollView?.contentSize.width ?? bounds.width
        guard availableWidth > 80 else { return }
        let sideInset: CGFloat
        if usesCenteredMeasure && wrapLinesEnabled {
            let scaledTarget = CGFloat(editorLineWidth.maxEditorWidthPt) * (currentFontSize / Self.defaultFontSize)
            let maxMeasure = min(availableWidth - 64, max(520, scaledTarget))
            sideInset = max(32, floor((availableWidth - maxMeasure) * 0.5))
        } else {
            sideInset = 24
        }
        let target = NSSize(width: sideInset, height: 24)
        if abs(textContainerInset.width - target.width) >= 1 || abs(textContainerInset.height - target.height) >= 1 {
            textContainerInset = target
        }
    }

    public var zoomScale: Double {
        Double(currentFontSize / Self.defaultFontSize)
    }

    public func applyFontSize(_ size: CGFloat) {
        let clamped = min(max(size, Self.minFontSize), Self.maxFontSize)
        currentFontSize = clamped

        let (newFont, newParagraphStyle, attributes) = rebuildCachedTextAttributes()
        typingAttributes = attributes
        defaultParagraphStyle = newParagraphStyle

        if let contentStorage = textContentStorage,
           let storage = contentStorage.textStorage,
           storage.length > 0
        {
            undoManager?.disableUndoRegistration()
            contentStorage.performEditingTransaction {
                storage.addAttributes(attributes, range: NSRange(location: 0, length: storage.length))
            }
            undoManager?.enableUndoRegistration()
        }
        font = newFont
        updateAdaptiveInsets()
        scheduleViewportSyntaxHighlight(immediate: true)
        onZoomChanged?(clamped)
    }

    public func zoomIn() {
        applyFontSize(currentFontSize + 1)
    }

    public func zoomOut() {
        applyFontSize(currentFontSize - 1)
    }

    public func resetZoom() {
        applyFontSize(Self.defaultFontSize)
    }

    public func setPlainStringPreservingAttributes(_ text: String) {
        let normalized = DocumentCodec.normalizeToLF(text)
        let attributes = currentTextAttributes()
        undoManager?.disableUndoRegistration()
        if let contentStorage = textContentStorage, let storage = contentStorage.textStorage {
            contentStorage.performEditingTransaction {
                storage.replaceCharacters(
                    in: NSRange(location: 0, length: storage.length),
                    with: NSAttributedString(string: normalized, attributes: attributes)
                )
            }
        } else {
            string = normalized
        }
        typingAttributes = attributes
        undoManager?.enableUndoRegistration()
        lineIndexDirty = true
        fenceIndex = nil
        lastHighlightedRange = nil
        scheduleViewportSyntaxHighlight(immediate: true)
    }

    func replaceTextInTransaction(in range: NSRange, with replacement: String) {
        if let contentStorage = textContentStorage, let storage = contentStorage.textStorage {
            contentStorage.performEditingTransaction {
                storage.replaceCharacters(in: range, with: replacement)
            }
        } else {
            textStorage?.replaceCharacters(in: range, with: replacement)
        }
    }

    @discardableResult
    func restoreClampedSelection(
        _ ranges: [NSValue],
        affinity: NSSelectionAffinity,
        snapToComposedCharacters: Bool = false
    ) -> [NSValue] {
        let clamped: [NSValue]
        if snapToComposedCharacters {
            var snapped: [NSRange] = []
            for val in ranges {
                let candidate = clampToComposedCharacterBoundaries(val.rangeValue)
                if let last = snapped.last {
                    let lastEnd = last.location + last.length
                    if candidate.location <= lastEnd {
                        let mergedEnd = max(lastEnd, candidate.location + candidate.length)
                        snapped[snapped.count - 1] = NSRange(location: last.location, length: mergedEnd - last.location)
                        continue
                    }
                }
                snapped.append(candidate)
            }
            clamped = snapped.map { NSValue(range: $0) }
        } else {
            let maxLen = (string as NSString).length
            clamped = ranges.map { val in
                let r = val.rangeValue
                let loc = max(0, min(r.location, maxLen))
                let len = max(0, min(r.length, maxLen - loc))
                return NSValue(range: NSRange(location: loc, length: len))
            }
        }
        if !clamped.isEmpty {
            setSelectedRanges(clamped, affinity: affinity, stillSelecting: false)
        }
        return clamped
    }

    @discardableResult
    func reloadTextPreservingViewport(_ text: String, snapSelection: Bool) -> (ranges: [NSValue], affinity: NSSelectionAffinity) {
        let scrollView = enclosingScrollView
        let savedOrigin = scrollView?.contentView.bounds.origin
        let priorRanges = selectedRanges
        let priorAffinity = selectionAffinity

        setPlainStringPreservingAttributes(text)
        let clamped = restoreClampedSelection(
            priorRanges,
            affinity: priorAffinity,
            snapToComposedCharacters: snapSelection
        )
        if let scrollView, let savedOrigin {
            scrollView.contentView.scroll(to: savedOrigin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        return (clamped, priorAffinity)
    }

    func currentFenceIndex(for nsText: NSString) -> MarkdownFenceIndex {
        if let cached = fenceIndex {
            return cached
        }
        let built = MarkdownFenceIndex(text: nsText)
        fenceIndex = built
        return built
    }

    public func scheduleViewportSyntaxHighlight(immediate: Bool = false) {
        if immediate {
            highlightScheduled = false
            applyViewportSyntaxHighlightNow()
            return
        }
        guard !highlightScheduled else { return }
        highlightScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.highlightScheduled = false
            self.applyViewportSyntaxHighlightNow()
        }
    }

    public func applyViewportSyntaxHighlightNow() {
        guard isUsingTextKit2,
              let layoutManager = textLayoutManager,
              let contentStorage = textContentStorage,
              let storage = contentStorage.textStorage
        else { return }

        let totalLen = storage.length
        let docRange = contentStorage.documentRange
        let docStart = docRange.location

        if !isMarkdownSyntaxHighlightingEnabled || totalLen == 0 {
            layoutManager.setRenderingAttributes([:], for: docRange)
            lastHighlightedRange = nil
            setNeedsDisplay(visibleRect)
            return
        }

        func textRange(for nsRange: NSRange) -> NSTextRange? {
            guard nsRange.length > 0,
                  let startLoc = contentStorage.location(docStart, offsetBy: nsRange.location),
                  let endLoc = contentStorage.location(docStart, offsetBy: nsRange.location + nsRange.length)
            else { return nil }
            return NSTextRange(location: startLoc, end: endLoc)
        }

        // Clear previously applied rendering attributes cleanly (zero NSTextStorage / Undo mutation)
        if let prev = lastHighlightedRange {
            let safeLoc = min(prev.location, totalLen)
            let safeEnd = min(prev.location + prev.length, totalLen)
            if let clearRange = textRange(for: NSRange(location: safeLoc, length: max(0, safeEnd - safeLoc))) {
                layoutManager.setRenderingAttributes([:], for: clearRange)
            }
            lastHighlightedRange = nil
        }

        let baseRange: NSRange
        if let vp = layoutManager.textViewportLayoutController.viewportRange {
            let vpStart = contentStorage.offset(from: docStart, to: vp.location)
            let vpEnd = contentStorage.offset(from: docStart, to: vp.endLocation)
            let pad = 2048
            let lo = max(0, vpStart - pad)
            let hi = min(totalLen, max(vpEnd, vpStart) + pad)
            let cappedLen = min(max(0, hi - lo), MarkdownSyntaxHighlighter.maxViewportScanUTF16)
            baseRange = NSRange(location: lo, length: cappedLen)
        } else {
            baseRange = NSRange(location: 0, length: min(totalLen, 4096))
        }
        guard baseRange.length > 0 else { return }

        if let clearRange = textRange(for: baseRange) {
            layoutManager.setRenderingAttributes([:], for: clearRange)
        }

        let nsText = storage.string as NSString
        let activeFenceIndex = currentFenceIndex(for: nsText)
        let spans = MarkdownSyntaxHighlighter.highlightSpans(
            in: nsText,
            visibleRange: baseRange,
            fenceIndex: activeFenceIndex
        )
        let marked = hasMarkedText() ? markedRange() : NSRange(location: NSNotFound, length: 0)
        var appliedUnion = baseRange

        for span in spans {
            let clipped = NSIntersectionRange(span.range, baseRange)
            guard clipped.length > 0, clipped.location >= 0, clipped.location + clipped.length <= totalLen else { continue }
            if marked.location != NSNotFound && NSIntersectionRange(clipped, marked).length > 0 {
                continue
            }
            guard let range = textRange(for: clipped) else { continue }

            appliedUnion = NSUnionRange(appliedUnion, clipped)

            switch span.kind {
            case .syntaxMarker, .codeFence, .linkURL:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.syntaxMarkerInk, for: range)
            case .heading:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.syntaxHeadingInk, for: range)
            case .strong:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.syntaxStrongInk, for: range)
            case .emphasis:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.syntaxEmphasisInk, for: range)
            case .strikethrough:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.secondaryInk, for: range)
                layoutManager.addRenderingAttribute(.backgroundColor, value: SuttoTheme.syntaxStrikeBackground, for: range)
            case .inlineCode:
                layoutManager.addRenderingAttribute(.backgroundColor, value: SuttoTheme.syntaxCodeBackground, for: range)
            case .codeBlock:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.syntaxCodeBlockInk, for: range)
            case .blockquote:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.secondaryInk, for: range)
            case .linkText:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.syntaxLinkInk, for: range)
            case .taskChecked:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.accentTint, for: range)
            }
        }

        lastHighlightedRange = appliedUnion
        setNeedsDisplay(visibleRect)
    }

    public func jumpToUTF16Offset(_ utf16Offset: Int) {
        guard let storage = textContentStorage?.textStorage else { return }
        let ns = storage.string as NSString
        let total = ns.length
        var clamped = max(0, min(utf16Offset, total))
        if clamped < total {
            clamped = ns.rangeOfComposedCharacterSequence(at: clamped).location
        }
        let targetRange = NSRange(location: clamped, length: 0)
        setSelectedRange(targetRange)
        scrollRangeToVisible(targetRange)
        scheduleViewportSyntaxHighlight()
    }

    public func totalSourceLineCount() -> Int {
        guard let storage = textContentStorage?.textStorage else { return 1 }
        rebuildLineIndexIfNeeded(from: storage.string as NSString)
        return max(1, lineStartsUTF16.count)
    }

    public func jumpToSourceLine(_ targetLine: Int) {
        guard let storage = textContentStorage?.textStorage else { return }
        let ns = storage.string as NSString
        rebuildLineIndexIfNeeded(from: ns)
        let clampedIndex = max(0, min(targetLine, max(0, lineStartsUTF16.count - 1)))
        let utf16Offset = clampedIndex < lineStartsUTF16.count ? lineStartsUTF16[clampedIndex] : ns.length
        let targetRange = NSRange(location: min(utf16Offset, ns.length), length: 0)
        setSelectedRange(targetRange)
        scrollRangeToVisible(targetRange)
        scheduleViewportSyntaxHighlight()
    }

    public var isUsingTextKit2: Bool {
        !didFallbackToTextKit1 && textLayoutManager != nil && textContentStorage != nil
    }

    public func viewportTopSourceLine() -> Int {
        guard let contentStorage = textContentStorage,
              let layoutManager = textLayoutManager,
              let storage = contentStorage.textStorage,
              let viewportRange = layoutManager.textViewportLayoutController.viewportRange
        else {
            return caretSourceLine()
        }
        let utf16Offset = contentStorage.offset(from: contentStorage.documentRange.location, to: viewportRange.location)
        return lineNumber(forUTF16Offset: utf16Offset, in: storage.string as NSString)
    }

    public func caretSourceLine() -> Int {
        guard let storage = textContentStorage?.textStorage else { return 0 }
        let caret = selectedRange().location
        return lineNumber(forUTF16Offset: caret, in: storage.string as NSString)
    }

    private func rebuildLineIndexIfNeeded(from ns: NSString) {
        guard lineIndexDirty else { return }
        lineIndexDirty = false
        lineStartsUTF16.removeAll(keepingCapacity: true)
        lineStartsUTF16.append(0)
        let total = ns.length
        var idx = 0
        while idx < total {
            let nl = ns.range(of: "\n", options: [], range: NSRange(location: idx, length: total - idx))
            if nl.location == NSNotFound {
                break
            }
            idx = nl.location + 1
            lineStartsUTF16.append(idx)
        }
    }

    private func lineNumber(forUTF16Offset offset: Int, in ns: NSString) -> Int {
        rebuildLineIndexIfNeeded(from: ns)
        let clamped = max(0, min(offset, ns.length))
        var lo = 0
        var hi = lineStartsUTF16.count
        while lo + 1 < hi {
            let mid = lo + (hi - lo) / 2
            if lineStartsUTF16[mid] <= clamped {
                lo = mid
            } else {
                hi = mid
            }
        }
        return lo
    }

    public nonisolated func textStorage(
        _ textStorage: NSTextStorage,
        willProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated {
            guard let storage = self.textContentStorage?.textStorage else { return }
            self.lineIndexDirty = true
            self.fenceIndex = nil
            if editedRange.length > 0 {
                let existingFont = storage.attribute(.font, at: editedRange.location, effectiveRange: nil) as? NSFont
                if existingFont != self.cachedFont || editedRange.length > 1 {
                    let attributes = currentTextAttributes()
                    storage.addAttributes(attributes, range: editedRange)
                }
            }
            if let callback = self.onEditDelta {
                let oldLength = max(0, editedRange.length - delta)
                let oldRange = NSRange(location: editedRange.location, length: oldLength)
                let replacement = editedRange.length > 0
                    ? (storage.string as NSString).substring(with: editedRange)
                    : ""
                callback(oldRange, replacement)
            }
            if self.isMarkdownSyntaxHighlightingEnabled {
                self.scheduleViewportSyntaxHighlight()
            }
        }
    }

    private func clampToComposedCharacterBoundaries(_ range: NSRange) -> NSRange {
        let ns = string as NSString
        let maxLen = ns.length
        var safeStart = max(0, min(range.location, maxLen))
        var safeEnd = max(safeStart, min(range.location + range.length, maxLen))
        if safeStart < maxLen {
            let seq = ns.rangeOfComposedCharacterSequence(at: safeStart)
            if safeStart > seq.location {
                safeStart = seq.location
            }
        }
        if safeEnd > safeStart && safeEnd < maxLen {
            let seq = ns.rangeOfComposedCharacterSequence(at: safeEnd)
            if safeEnd > seq.location {
                safeEnd = min(maxLen, seq.location + seq.length)
            }
        }
        return NSRange(location: safeStart, length: safeEnd - safeStart)
    }

    func applySmartEdit(_ edit: SmartEditResult) {
        // Pure selection movement (e.g. Markdown table Tab/Shift+Tab): never dirty document or push no-op Undo.
        if edit.replacementRange.length == 0 && edit.replacementText.isEmpty {
            setSelectedRange(clampToComposedCharacterBoundaries(edit.newSelectedRange))
            return
        }
        breakUndoCoalescing()
        guard shouldChangeText(in: edit.replacementRange, replacementString: edit.replacementText) else { return }
        replaceTextInTransaction(in: edit.replacementRange, with: edit.replacementText)
        didChangeText()
        breakUndoCoalescing()
        setSelectedRange(clampToComposedCharacterBoundaries(edit.newSelectedRange))
    }

    public override func insertNewline(_ sender: Any?) {
        if isSmartMarkdownEditingEnabled, isEditable, !hasMarkedText() {
            let ns = string as NSString
            let sel = selectedRange()
            let inFence = currentFenceIndex(for: ns).isInsideNonMarkdownCodeFence(atUTF16Offset: sel.location)
            if let tableEdit = SmartMarkdownEditor.handleTableNewline(in: ns, selectedRange: sel, isInsideCodeFence: inFence) {
                applySmartEdit(tableEdit)
                return
            }
            if let edit = SmartMarkdownEditor.handleNewline(in: ns, selectedRange: sel, isInsideCodeFence: inFence) {
                applySmartEdit(edit)
                return
            }
        }
        super.insertNewline(sender)
    }

    private func handleSmartTab(isBacktab: Bool) -> Bool {
        guard isSmartMarkdownEditingEnabled, isEditable, !hasMarkedText() else { return false }
        let ns = string as NSString
        let sel = selectedRange()
        let inFence = currentFenceIndex(for: ns).isInsideNonMarkdownCodeFence(atUTF16Offset: sel.location)
        if let tableEdit = SmartMarkdownEditor.handleTableTab(in: ns, selectedRange: sel, isBacktab: isBacktab, isInsideCodeFence: inFence) {
            applySmartEdit(tableEdit)
            return true
        }
        if let edit = SmartMarkdownEditor.handleTab(
            in: ns,
            selectedRange: sel,
            isBacktab: isBacktab,
            isInsideCodeFence: inFence,
            tabWidth: tabWidth.rawValue
        ) {
            applySmartEdit(edit)
            return true
        }
        return false
    }

    public override func insertTab(_ sender: Any?) {
        if !handleSmartTab(isBacktab: false) {
            super.insertTab(sender)
        }
    }

    public override func insertBacktab(_ sender: Any?) {
        if !handleSmartTab(isBacktab: true) {
            super.insertBacktab(sender)
        }
    }

    private func toggleInlineDelimiter(_ delimiter: String) {
        guard isSmartMarkdownEditingEnabled, !hasMarkedText() else { return }
        let sel = selectedRange()
        if sel.length > 0,
           let edit = SmartMarkdownEditor.wrapSelection(in: string as NSString, selectedRange: sel, prefix: delimiter, suffix: delimiter)
        {
            applySmartEdit(edit)
        } else {
            applySmartEdit(SmartEditResult(
                replacementRange: sel,
                replacementText: delimiter + delimiter,
                newSelectedRange: NSRange(location: sel.location + (delimiter as NSString).length, length: 0)
            ))
        }
    }

    @IBAction public func toggleBold(_ sender: Any?) {
        toggleInlineDelimiter("**")
    }

    @IBAction public func toggleItalic(_ sender: Any?) {
        toggleInlineDelimiter("*")
    }

    @IBAction public func toggleInlineCode(_ sender: Any?) {
        toggleInlineDelimiter("`")
    }

    @IBAction public func insertMarkdownLink(_ sender: Any?) {
        guard isSmartMarkdownEditingEnabled, !hasMarkedText() else { return }
        let sel = selectedRange()
        let clipboard = NSPasteboard.general.string(forType: .string)
        if sel.length > 0,
           let edit = SmartMarkdownEditor.linkifySelection(in: string as NSString, selectedRange: sel, urlString: clipboard, requireValidURL: false)
        {
            applySmartEdit(edit)
        } else {
            let urlText = clipboard.flatMap { SmartMarkdownEditor.isValidHTTPURL($0) ? $0.trimmingCharacters(in: .whitespacesAndNewlines) : nil } ?? "https://"
            applySmartEdit(SmartEditResult(
                replacementRange: sel,
                replacementText: "[](\(urlText))",
                newSelectedRange: NSRange(location: sel.location + 1, length: 0)
            ))
        }
    }

    private func notifyIMECompositionEnded(highlight: Bool) {
        onIMEStateChanged?(false)
        onCompositionEnded?()
        if highlight {
            scheduleViewportSyntaxHighlight()
        }
    }

    public override func unmarkText() {
        let wasMarked = hasMarkedText()
        super.unmarkText()
        if wasMarked {
            notifyIMECompositionEnded(highlight: true)
        }
    }

    public override func insertText(_ string: Any, replacementRange: NSRange) {
        let wasMarked = hasMarkedText()
        if isSmartMarkdownEditingEnabled,
           !wasMarked,
           replacementRange.location == NSNotFound,
           selectedRange().length > 0,
           let typed = (string as? String) ?? (string as? NSAttributedString)?.string,
           typed.count == 1
        {
            let pair: (String, String)? = switch typed {
            case "`": ("`", "`")
            case "(": ("(", ")")
            case "[": ("[", "]")
            case "*": ("*", "*")
            case "~": ("~", "~")
            default: nil
            }
            if let (p, s) = pair,
               let edit = SmartMarkdownEditor.wrapSelection(
                   in: self.string as NSString,
                   selectedRange: selectedRange(),
                   prefix: p,
                   suffix: s,
                   toggleIfWrapped: false
               )
            {
                applySmartEdit(edit)
                return
            }
        }
        if let str = string as? String {
            super.insertText(DocumentCodec.normalizeToLF(str), replacementRange: replacementRange)
        } else if let attr = string as? NSAttributedString {
            super.insertText(DocumentCodec.normalizeToLF(attr.string), replacementRange: replacementRange)
        } else {
            super.insertText(string, replacementRange: replacementRange)
        }
        if wasMarked && !hasMarkedText() {
            notifyIMECompositionEnded(highlight: true)
        }
    }

    public override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let wasMarked = hasMarkedText()
        let incomingNonEmpty: Bool
        if let str = string as? String {
            incomingNonEmpty = !str.isEmpty
        } else if let attr = string as? NSAttributedString {
            incomingNonEmpty = attr.length > 0
        } else {
            incomingNonEmpty = true
        }
        var notifiedComposingTrue = wasMarked
        if !wasMarked && incomingNonEmpty {
            onIMEStateChanged?(true)
            notifiedComposingTrue = true
        }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        let isNowMarked = hasMarkedText()
        if isNowMarked != notifiedComposingTrue {
            if isNowMarked {
                onIMEStateChanged?(true)
            } else {
                notifyIMECompositionEnded(highlight: false)
            }
        }
    }

    public override func doCommand(by selector: Selector) {
        let wasMarked = hasMarkedText()
        super.doCommand(by: selector)
        if wasMarked && !hasMarkedText() {
            notifyIMECompositionEnded(highlight: false)
        }
    }
}
