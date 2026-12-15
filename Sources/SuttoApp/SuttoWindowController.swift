import AppKit
import SuttoCore

@MainActor
public final class SuttoWindowController: NSWindowController, NSTextViewDelegate, NSWindowDelegate {
    public let textView: SuttoTextView
    private let scrollView: NSScrollView

    public init(document: SuttoDocument) {
        let contentRect = NSRect(x: 0, y: 0, width: 820, height: 640)
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 420, height: 320)
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = false
        window.isRestorable = false
        window.center()

        let scrollView = NSScrollView(frame: contentRect)
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.autoresizingMask = [.width, .height]
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        let textView = SuttoTextView.makeTextKit2Editor(frame: contentRect)
        scrollView.documentView = textView

        window.contentView = scrollView

        self.scrollView = scrollView
        self.textView = textView
        super.init(window: window)
        window.delegate = self

        textView.delegate = self
        textView.onCompositionEnded = { [weak self] in
            (self?.document as? SuttoDocument)?.handleIMECompositionEnded()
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
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        (document as? NSDocument)?.undoManager
    }

    public var editorText: String {
        textView.string
    }

    public func loadInitialText(_ text: String) {
        textView.setPlainStringPreservingAttributes(text)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
    }

    public override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeFirstResponder(textView)
    }

    public func textDidChange(_ notification: Notification) {
        if let doc = document as? SuttoDocument {
            doc.editorTextDidChange()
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
}
