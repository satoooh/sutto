import AppKit
import Darwin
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

    private var lineStartsUTF16: [Int] = [0]
    private var lineIndexDirty: Bool = false
    private var cachedFont: NSFont?
    private var cachedParagraphStyle: NSParagraphStyle?
    private var cachedTextAttributes: [NSAttributedString.Key: Any] = [:]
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
        NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    public func editorParagraphStyle(fontSize: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.60
        style.paragraphSpacing = 0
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
        if usesCenteredMeasure {
            let maxMeasure = min(availableWidth - 64, max(640, currentFontSize * 46.0))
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
        }
    }

    public override func paste(_ sender: Any?) {
        pasteAsPlainText(sender)
    }

    public override func pasteAsPlainText(_ sender: Any?) {
        guard let raw = NSPasteboard.general.string(forType: .string) else {
            return
        }
        let normalized = DocumentCodec.normalizeToLF(raw)
        insertText(normalized, replacementRange: selectedRange())
    }

    public override func unmarkText() {
        let wasMarked = hasMarkedText()
        super.unmarkText()
        if wasMarked {
            onIMEStateChanged?(false)
            onCompositionEnded?()
        }
    }

    public override func insertText(_ string: Any, replacementRange: NSRange) {
        let wasMarked = hasMarkedText()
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
