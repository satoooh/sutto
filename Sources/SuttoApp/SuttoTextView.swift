import AppKit
import Darwin
import SuttoCore

@MainActor
public final class SuttoTextView: NSTextView, NSTextStorageDelegate {
    public var onFilesDropped: (([URL]) -> Void)?
    public var onCompositionEnded: (() -> Void)?

    public static let defaultFontSize: CGFloat = 15
    public static let minFontSize: CGFloat = 10
    public static let maxFontSize: CGFloat = 40

    public private(set) var currentFontSize: CGFloat = SuttoTextView.defaultFontSize
    public private(set) var didFallbackToTextKit1: Bool = false

    nonisolated(unsafe) private var fallbackObserver: NSObjectProtocol?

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

    deinit {
        if let observer = fallbackObserver {
            NotificationCenter.default.removeObserver(observer)
        }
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
        backgroundColor = .textBackgroundColor
        drawsBackground = true
        insertionPointColor = .labelColor

        textContentStorage?.textStorage?.delegate = self

        fallbackObserver = NotificationCenter.default.addObserver(
            forName: NSTextView.willSwitchToNSLayoutManagerNotification,
            object: self,
            queue: .main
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
        style.lineHeightMultiple = 1.55
        style.paragraphSpacing = round(fontSize * 0.15)
        return style
    }

    private func currentTextAttributes() -> [NSAttributedString.Key: Any] {
        [
            .font: editorFont(size: currentFontSize),
            .foregroundColor: NSColor.textColor,
            .paragraphStyle: editorParagraphStyle(fontSize: currentFontSize)
        ]
    }

    public func applyFontSize(_ size: CGFloat) {
        let clamped = min(max(size, Self.minFontSize), Self.maxFontSize)
        currentFontSize = clamped

        let attributes = currentTextAttributes()
        let newFont = editorFont(size: clamped)
        typingAttributes = attributes
        defaultParagraphStyle = editorParagraphStyle(fontSize: clamped)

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
    }

    public var isUsingTextKit2: Bool {
        !didFallbackToTextKit1 && textLayoutManager != nil && textContentStorage != nil
    }

    public nonisolated func textStorage(
        _ textStorage: NSTextStorage,
        willProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters), editedRange.length > 0 else { return }
        MainActor.assumeIsolated {
            let attributes = currentTextAttributes()
            self.textContentStorage?.textStorage?.addAttributes(attributes, range: editedRange)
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
            onCompositionEnded?()
        }
    }

    public override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let wasMarked = hasMarkedText()
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        if wasMarked && !hasMarkedText() {
            onCompositionEnded?()
        }
    }

    public override func doCommand(by selector: Selector) {
        let wasMarked = hasMarkedText()
        super.doCommand(by: selector)
        if wasMarked && !hasMarkedText() {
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
        if hasDroppedFiles(sender) {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if hasDroppedFiles(sender) {
            return .copy
        }
        return super.draggingUpdated(sender)
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = extractDroppedFileURLs(sender)
        if !urls.isEmpty {
            onFilesDropped?(urls)
            return true
        }
        return super.performDragOperation(sender)
    }

    private func hasDroppedFiles(_ info: NSDraggingInfo) -> Bool {
        !extractDroppedFileURLs(info).isEmpty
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
