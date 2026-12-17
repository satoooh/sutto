import AppKit
import Darwin
import ImageIO
import SuttoCore
import UniformTypeIdentifiers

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
    private var preDragSelectedRanges: [NSValue]?
    private var preDragSelectionAffinity: NSSelectionAffinity = .downstream
    private var cachedDragClassification: (mediaURLs: [URL], documentURLs: [URL], intent: EditorDropIntent?)?
    private var lastPublishedDropIntent: EditorDropIntent?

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

    private func rebuildCachedTextAttributes() {
        let f = editorFont(size: currentFontSize)
        let p = editorParagraphStyle(fontSize: currentFontSize)
        cachedFont = f
        cachedParagraphStyle = p
        cachedTextAttributes = [
            .font: f,
            .foregroundColor: SuttoTheme.primaryInk,
            .paragraphStyle: p
        ]
    }

    private func currentTextAttributes() -> [NSAttributedString.Key: Any] {
        if cachedTextAttributes.isEmpty {
            rebuildCachedTextAttributes()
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

        rebuildCachedTextAttributes()
        let attributes = cachedTextAttributes
        let newFont = cachedFont ?? editorFont(size: clamped)
        typingAttributes = attributes
        defaultParagraphStyle = cachedParagraphStyle ?? editorParagraphStyle(fontSize: clamped)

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

    private func currentFenceIndex(for nsText: NSString) -> MarkdownFenceIndex {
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

        // Clear previously applied rendering attributes cleanly (zero NSTextStorage / Undo mutation)
        if let prev = lastHighlightedRange {
            let safeLoc = min(prev.location, totalLen)
            let safeEnd = min(prev.location + prev.length, totalLen)
            if safeEnd > safeLoc,
               let startLoc = contentStorage.location(docStart, offsetBy: safeLoc),
               let endLoc = contentStorage.location(docStart, offsetBy: safeEnd),
               let clearRange = NSTextRange(location: startLoc, end: endLoc)
            {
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

        if let sLoc = contentStorage.location(docStart, offsetBy: baseRange.location),
           let eLoc = contentStorage.location(docStart, offsetBy: baseRange.location + baseRange.length),
           let clearRange = NSTextRange(location: sLoc, end: eLoc)
        {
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
            guard let startLoc = contentStorage.location(docStart, offsetBy: clipped.location),
                  let endLoc = contentStorage.location(docStart, offsetBy: clipped.location + clipped.length),
                  let textRange = NSTextRange(location: startLoc, end: endLoc)
            else { continue }

            appliedUnion = NSUnionRange(appliedUnion, clipped)

            switch span.kind {
            case .syntaxMarker:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.syntaxMarkerInk, for: textRange)
            case .heading:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.syntaxHeadingInk, for: textRange)
            case .strong:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.syntaxStrongInk, for: textRange)
            case .emphasis:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.syntaxEmphasisInk, for: textRange)
            case .strikethrough:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.secondaryInk, for: textRange)
                layoutManager.addRenderingAttribute(.backgroundColor, value: SuttoTheme.syntaxStrikeBackground, for: textRange)
            case .inlineCode:
                layoutManager.addRenderingAttribute(.backgroundColor, value: SuttoTheme.syntaxCodeBackground, for: textRange)
            case .codeFence:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.syntaxMarkerInk, for: textRange)
            case .codeBlock:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.syntaxCodeBlockInk, for: textRange)
            case .blockquote:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.secondaryInk, for: textRange)
            case .linkText:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.syntaxLinkInk, for: textRange)
            case .linkURL:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.syntaxMarkerInk, for: textRange)
            case .taskChecked:
                layoutManager.addRenderingAttribute(.foregroundColor, value: SuttoTheme.accentTint, for: textRange)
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
              let storage = contentStorage.textStorage
        else {
            return caretSourceLine()
        }

        let startLoc: NSTextLocation
        if let viewportRange = layoutManager.textViewportLayoutController.viewportRange {
            startLoc = viewportRange.location
        } else {
            return caretSourceLine()
        }

        let utf16Offset = contentStorage.offset(from: contentStorage.documentRange.location, to: startLoc)
        return lineNumber(forUTF16Offset: utf16Offset, in: storage.string as NSString)
    }

    public func caretSourceLine() -> Int {
        guard let storage = textContentStorage?.textStorage else { return 0 }
        let caret = selectedRange().location
        return lineNumber(forUTF16Offset: caret, in: storage.string as NSString)
    }

    public func scrollToSourceLine(_ targetLine: Int) {
        guard let storage = textContentStorage?.textStorage else { return }
        let ns = storage.string as NSString
        let total = ns.length
        if targetLine <= 0 || total == 0 {
            scrollRangeToVisible(NSRange(location: 0, length: 0))
            return
        }
        var currentLine = 0
        var idx = 0
        while idx < total && currentLine < targetLine {
            let nl = ns.range(of: "\n", options: [], range: NSRange(location: idx, length: total - idx))
            if nl.location == NSNotFound {
                idx = total
                break
            }
            idx = nl.location + 1
            currentLine += 1
        }
        scrollRangeToVisible(NSRange(location: min(idx, total), length: 0))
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
        } else if safeEnd < safeStart {
            safeEnd = safeStart
        }
        return NSRange(location: safeStart, length: safeEnd - safeStart)
    }

    private func applySmartEdit(_ edit: SmartEditResult) {
        // Pure selection movement (e.g. Markdown table Tab/Shift+Tab): never dirty document or push no-op Undo.
        if edit.replacementRange.length == 0 && edit.replacementText.isEmpty {
            setSelectedRange(clampToComposedCharacterBoundaries(edit.newSelectedRange))
            return
        }
        breakUndoCoalescing()
        guard shouldChangeText(in: edit.replacementRange, replacementString: edit.replacementText) else { return }
        if let contentStorage = textContentStorage, let storage = contentStorage.textStorage {
            contentStorage.performEditingTransaction {
                storage.replaceCharacters(in: edit.replacementRange, with: edit.replacementText)
            }
        } else {
            textStorage?.replaceCharacters(in: edit.replacementRange, with: edit.replacementText)
        }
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

    public override func insertTab(_ sender: Any?) {
        if isSmartMarkdownEditingEnabled, isEditable, !hasMarkedText() {
            let ns = string as NSString
            let sel = selectedRange()
            let inFence = currentFenceIndex(for: ns).isInsideNonMarkdownCodeFence(atUTF16Offset: sel.location)
            if let tableEdit = SmartMarkdownEditor.handleTableTab(in: ns, selectedRange: sel, isBacktab: false, isInsideCodeFence: inFence) {
                applySmartEdit(tableEdit)
                return
            }
            if let edit = SmartMarkdownEditor.handleTab(
                in: ns,
                selectedRange: sel,
                isBacktab: false,
                isInsideCodeFence: inFence,
                tabWidth: tabWidth.rawValue
            ) {
                applySmartEdit(edit)
                return
            }
        }
        super.insertTab(sender)
    }

    public override func insertBacktab(_ sender: Any?) {
        if isSmartMarkdownEditingEnabled, isEditable, !hasMarkedText() {
            let ns = string as NSString
            let sel = selectedRange()
            let inFence = currentFenceIndex(for: ns).isInsideNonMarkdownCodeFence(atUTF16Offset: sel.location)
            if let tableEdit = SmartMarkdownEditor.handleTableTab(in: ns, selectedRange: sel, isBacktab: true, isInsideCodeFence: inFence) {
                applySmartEdit(tableEdit)
                return
            }
            if let edit = SmartMarkdownEditor.handleTab(
                in: ns,
                selectedRange: sel,
                isBacktab: true,
                isInsideCodeFence: inFence,
                tabWidth: tabWidth.rawValue
            ) {
                applySmartEdit(edit)
                return
            }
        }
        super.insertBacktab(sender)
    }

    @IBAction public func toggleBold(_ sender: Any?) {
        guard isSmartMarkdownEditingEnabled, !hasMarkedText() else { return }
        let sel = selectedRange()
        if sel.length > 0,
           let edit = SmartMarkdownEditor.wrapSelection(in: string as NSString, selectedRange: sel, prefix: "**", suffix: "**")
        {
            applySmartEdit(edit)
        } else {
            applySmartEdit(SmartEditResult(
                replacementRange: sel,
                replacementText: "****",
                newSelectedRange: NSRange(location: sel.location + 2, length: 0)
            ))
        }
    }

    @IBAction public func toggleItalic(_ sender: Any?) {
        guard isSmartMarkdownEditingEnabled, !hasMarkedText() else { return }
        let sel = selectedRange()
        if sel.length > 0,
           let edit = SmartMarkdownEditor.wrapSelection(in: string as NSString, selectedRange: sel, prefix: "*", suffix: "*")
        {
            applySmartEdit(edit)
        } else {
            applySmartEdit(SmartEditResult(
                replacementRange: sel,
                replacementText: "**",
                newSelectedRange: NSRange(location: sel.location + 1, length: 0)
            ))
        }
    }

    @IBAction public func toggleInlineCode(_ sender: Any?) {
        guard isSmartMarkdownEditingEnabled, !hasMarkedText() else { return }
        let sel = selectedRange()
        if sel.length > 0,
           let edit = SmartMarkdownEditor.wrapSelection(in: string as NSString, selectedRange: sel, prefix: "`", suffix: "`")
        {
            applySmartEdit(edit)
        } else {
            applySmartEdit(SmartEditResult(
                replacementRange: sel,
                replacementText: "``",
                newSelectedRange: NSRange(location: sel.location + 1, length: 0)
            ))
        }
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

    public override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)) || item.action == #selector(pasteAsPlainText(_:)) {
            if isEditable && isSmartMarkdownEditingEnabled && !hasMarkedText() {
                if Self.pasteboardHasPasteableMedia(NSPasteboard.general) {
                    return true
                }
            }
        }
        return super.validateUserInterfaceItem(item)
    }

    public override func paste(_ sender: Any?) {
        pasteAsPlainText(sender)
    }

    public override func pasteAsPlainText(_ sender: Any?) {
        pasteFromPasteboard(NSPasteboard.general)
    }

    public func pasteFromPasteboard(_ pb: NSPasteboard) {
        let rawString = pb.string(forType: .string)

        // Check Finder-copied media file URLs before plain text when `.string` is absent or only lists the filenames
        if isSmartMarkdownEditingEnabled, !hasMarkedText(),
           let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        {
            let mediaURLs = urls.filter { url in
                guard url.isFileURL, !url.hasDirectoryPath else { return false }
                let cat = MediaAttachmentPolicy.classify(url: url)
                return cat == .image || cat == .video
            }
            if !mediaURLs.isEmpty {
                let isFilenameOnlyString: Bool
                if let s = rawString {
                    let trimmedLines = s
                        .components(separatedBy: .newlines)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    let expectedNames = Set(mediaURLs.map { $0.lastPathComponent })
                    let expectedPaths = Set(mediaURLs.map { $0.path })
                    isFilenameOnlyString = !trimmedLines.isEmpty && trimmedLines.allSatisfy {
                        expectedNames.contains($0) || expectedPaths.contains($0)
                    }
                } else {
                    isFilenameOnlyString = true
                }
                if isFilenameOnlyString {
                    onMediaDropped?(mediaURLs, selectedRange().location)
                    return
                }
            }
        }

        if let raw = rawString {
            if isSmartMarkdownEditingEnabled, !hasMarkedText(), selectedRange().length > 0 {
                let ns = string as NSString
                let sel = selectedRange()
                let inFence = currentFenceIndex(for: ns).isInsideNonMarkdownCodeFence(atUTF16Offset: sel.location)
                if let linkEdit = SmartMarkdownEditor.linkifySelection(
                    in: ns,
                    selectedRange: sel,
                    urlString: raw,
                    requireValidURL: true,
                    isInsideCodeFence: inFence
                ) {
                    applySmartEdit(linkEdit)
                    return
                }
            }
            let normalized = DocumentCodec.normalizeToLF(raw)
            insertText(normalized, replacementRange: selectedRange())
            return
        }

        // Clipboard image paste (screenshots / Copy Image) into Markdown when no plain text is present
        guard isSmartMarkdownEditingEnabled, !hasMarkedText() else { return }
        if let pngData = Self.extractSafeClipboardPNGData(from: pb) {
            onClipboardImagePasted?(pngData, selectedRange())
        }
    }

    private static let maxClipboardImageDimension = 12_000

    private static func pasteboardHasPasteableMedia(_ pb: NSPasteboard) -> Bool {
        if let types = pb.types, types.contains(.png) || types.contains(.tiff) {
            return true
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            return urls.contains { url in
                guard url.isFileURL, !url.hasDirectoryPath else { return false }
                let cat = MediaAttachmentPolicy.classify(url: url)
                return cat == .image || cat == .video
            }
        }
        return false
    }

    /// Validates image dimensions via ImageIO BEFORE decoding full pixels and always normalizes
    /// the output into genuine PNG bytes (even if a TIFF payload was mislabeled as `.png`).
    private static func extractSafeClipboardPNGData(from pb: NSPasteboard) -> Data? {
        let candidates: [(NSPasteboard.PasteboardType, Int)] = [
            (.png, ClipboardImagePolicy.maxImageBytes),
            (.tiff, ClipboardImagePolicy.maxImageBytes * 4)
        ]
        for (pbType, maxInputBytes) in candidates {
            guard let raw = pb.data(forType: pbType),
                  !raw.isEmpty,
                  raw.count <= maxInputBytes,
                  let source = CGImageSourceCreateWithData(raw as CFData, nil),
                  CGImageSourceGetCount(source) > 0,
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0,
                  width <= maxClipboardImageDimension,
                  height <= maxClipboardImageDimension
            else {
                continue
            }

            // If input is genuinely PNG and already within size cap, preserve bytes directly
            if let sourceType = CGImageSourceGetType(source) as String?,
               sourceType == UTType.png.identifier,
               raw.count <= ClipboardImagePolicy.maxImageBytes
            {
                return raw
            }

            // Otherwise transcode cleanly to genuine PNG via ImageIO
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            let outData = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(outData, UTType.png.identifier as CFString, 1, nil) else {
                continue
            }
            CGImageDestinationAddImage(dest, cgImage, nil)
            guard CGImageDestinationFinalize(dest),
                  outData.length > 0,
                  outData.length <= ClipboardImagePolicy.maxImageBytes
            else {
                continue
            }
            return outData as Data
        }
        return nil
    }

    public override func unmarkText() {
        let wasMarked = hasMarkedText()
        super.unmarkText()
        if wasMarked {
            onIMEStateChanged?(false)
            onCompositionEnded?()
            scheduleViewportSyntaxHighlight()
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
            let normalized = DocumentCodec.normalizeToLF(str)
            super.insertText(normalized, replacementRange: replacementRange)
        } else if let attr = string as? NSAttributedString {
            let normalized = DocumentCodec.normalizeToLF(attr.string)
            super.insertText(normalized, replacementRange: replacementRange)
        } else {
            super.insertText(string, replacementRange: replacementRange)
        }
        if wasMarked && !hasMarkedText() {
            onIMEStateChanged?(false)
            onCompositionEnded?()
            scheduleViewportSyntaxHighlight()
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
            onIMEStateChanged?(isNowMarked)
            if notifiedComposingTrue && !isNowMarked {
                onCompositionEnded?()
            }
        }
    }

    public override func doCommand(by selector: Selector) {
        let wasMarked = hasMarkedText()
        super.doCommand(by: selector)
        if wasMarked && !hasMarkedText() {
            onIMEStateChanged?(false)
            onCompositionEnded?()
        }
    }

    public override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        var types = super.acceptableDragTypes
        if !types.contains(.fileURL) {
            types.append(.fileURL)
        }
        return types
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let classified = classifyDroppedFiles(sender)
        cachedDragClassification = classified
        if let intent = classified.intent {
            if preDragSelectedRanges == nil {
                preDragSelectedRanges = selectedRanges
                preDragSelectionAffinity = selectionAffinity
            }
            publishDropIntent(intent)
            if !classified.mediaURLs.isEmpty && !hasMarkedText() {
                updateDropInsertionCaret(for: sender)
            }
            return .copy
        }
        return super.draggingEntered(sender)
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let classified = cachedDragClassification ?? classifyDroppedFiles(sender)
        if let intent = classified.intent {
            publishDropIntent(intent)
            if !classified.mediaURLs.isEmpty && !hasMarkedText() {
                updateDropInsertionCaret(for: sender)
            }
            return .copy
        }
        return super.draggingUpdated(sender)
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) {
        restoreSelectionIfCancelled()
        cachedDragClassification = nil
        publishDropIntent(nil)
        super.draggingExited(sender)
    }

    public override func draggingEnded(_ sender: NSDraggingInfo) {
        restoreSelectionIfCancelled()
        cachedDragClassification = nil
        publishDropIntent(nil)
        super.draggingEnded(sender)
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let classified = cachedDragClassification ?? classifyDroppedFiles(sender)
        cachedDragClassification = nil
        preDragSelectedRanges = nil
        publishDropIntent(nil)
        if !classified.mediaURLs.isEmpty {
            let localPoint = convert(sender.draggingLocation, from: nil)
            let dropIndex = min(characterIndexForInsertion(at: localPoint), (string as NSString).length)
            onMediaDropped?(classified.mediaURLs, dropIndex)
            if !classified.documentURLs.isEmpty {
                onFilesDropped?(classified.documentURLs)
            }
            return true
        }
        if !classified.documentURLs.isEmpty {
            onFilesDropped?(classified.documentURLs)
            return true
        }
        return super.performDragOperation(sender)
    }

    private func publishDropIntent(_ intent: EditorDropIntent?) {
        guard intent != lastPublishedDropIntent else { return }
        lastPublishedDropIntent = intent
        onDropIntentChanged?(intent)
    }

    private func restoreSelectionIfCancelled() {
        guard let saved = preDragSelectedRanges else { return }
        preDragSelectedRanges = nil
        guard !hasMarkedText() else { return }
        let maxLen = (string as NSString).length
        let clamped: [NSValue] = saved.map { val in
            let r = val.rangeValue
            let loc = min(r.location, maxLen)
            let len = min(r.length, maxLen - loc)
            return NSValue(range: NSRange(location: loc, length: len))
        }
        if !clamped.isEmpty {
            setSelectedRanges(clamped, affinity: preDragSelectionAffinity, stillSelecting: false)
        }
    }

    private func updateDropInsertionCaret(for info: NSDraggingInfo) {
        let localPoint = convert(info.draggingLocation, from: nil)
        let idx = min(characterIndexForInsertion(at: localPoint), (string as NSString).length)
        if selectedRange().location != idx || selectedRange().length != 0 {
            setSelectedRange(NSRange(location: idx, length: 0))
        }
    }

    private func classifyDroppedFiles(_ info: NSDraggingInfo) -> (mediaURLs: [URL], documentURLs: [URL], intent: EditorDropIntent?) {
        let urls = extractDroppedFileURLs(info)
        guard !urls.isEmpty else { return ([], [], nil) }
        var images = 0
        var videos = 0
        var mediaURLs: [URL] = []
        var docURLs: [URL] = []
        for url in urls {
            switch MediaAttachmentPolicy.classify(url: url) {
            case .image:
                images += 1
                mediaURLs.append(url)
            case .video:
                videos += 1
                mediaURLs.append(url)
            case .document:
                docURLs.append(url)
            case .unsupported:
                break
            }
        }
        if !mediaURLs.isEmpty && !docURLs.isEmpty {
            return (
                mediaURLs,
                docURLs,
                .insertMediaAndOpenDocuments(mediaCount: mediaURLs.count, docCount: docURLs.count)
            )
        }
        if !mediaURLs.isEmpty {
            let intent: EditorDropIntent
            if images > 0 && videos == 0 {
                intent = .insertImages(images)
            } else if videos > 0 && images == 0 {
                intent = .insertVideos(videos)
            } else {
                intent = .insertMedia(mediaURLs.count)
            }
            return (mediaURLs, docURLs, intent)
        }
        if !docURLs.isEmpty {
            return ([], docURLs, .openDocuments(docURLs.count))
        }
        return ([], [], nil)
    }

    private func extractDroppedFileURLs(_ info: NSDraggingInfo) -> [URL] {
        let classes: [AnyClass] = [NSURL.self]
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        guard let urls = info.draggingPasteboard.readObjects(forClasses: classes, options: options) as? [URL] else {
            return []
        }
        return urls.filter { !$0.hasDirectoryPath }
    }
}
