import AppKit
import Darwin
import SuttoCore
import UniformTypeIdentifiers
import WebKit

private final class PrintModalRunner: NSObject, @unchecked Sendable {
    private let lock = NSLock()
    private var completion: (@MainActor @Sendable (Bool) -> Void)?
    private var keepAlive: AnyObject?

    init(keepAlive: AnyObject?, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        self.keepAlive = keepAlive
        self.completion = completion
        super.init()
    }

    @objc func printOperationDidRun(
        _ printOperation: NSPrintOperation,
        success: Bool,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        lock.lock()
        let cb = completion
        completion = nil
        let retained = keepAlive
        keepAlive = nil
        lock.unlock()
        DispatchQueue.main.async {
            _ = retained
            MainActor.assumeIsolated {
                cb?(success)
            }
        }
    }
}

/// Isolated per-request offscreen WKWebView loader with full failure, termination, and timeout handling.
@MainActor
private final class OffscreenExportSession: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    let hostWindow: NSWindow
    private var continuation: CheckedContinuation<Bool, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var isFinished = false

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false

        let frame = NSRect(x: 0, y: 0, width: 612, height: 792)
        self.webView = WKWebView(frame: frame, configuration: config)
        self.hostWindow = NSWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.hostWindow.isReleasedWhenClosed = false
        self.hostWindow.alphaValue = 0
        self.hostWindow.contentView = self.webView
        super.init()
        self.webView.navigationDelegate = self
    }

    func load(html: String, timeoutSeconds: Double = 10.0) async -> Bool {
        await withCheckedContinuation { cont in
            self.continuation = cont
            let timeoutNs = UInt64(max(1.0, timeoutSeconds) * 1_000_000_000.0)
            self.timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: timeoutNs)
                self?.resolve(success: false)
            }
            self.webView.loadHTMLString(html, baseURL: nil)
        }
    }

    func teardown() {
        resolve(success: false)
        webView.navigationDelegate = nil
        webView.stopLoading()
        hostWindow.contentView = nil
        hostWindow.close()
    }

    private func resolve(success: Bool) {
        guard !isFinished else { return }
        isFinished = true
        timeoutTask?.cancel()
        timeoutTask = nil
        if let cont = continuation {
            continuation = nil
            cont.resume(returning: success)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        resolve(success: true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        resolve(success: false)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        resolve(success: false)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        resolve(success: false)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.navigationType == .other,
           navigationAction.request.url?.absoluteString == "about:blank"
        {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }
}

/// Handles Copy as Rich Text (`⌥⌘C`), Copy as HTML (`⇧⌥⌘C`), paginated Print (`⌘P`), and paginated PDF Export (`⇧⌘E`).
/// Every offscreen request uses an isolated `OffscreenExportSession` so concurrent requests never interfere or leak.
@MainActor
final class SuttoExportController: NSObject {
    private static let maxSyncRTFBytes = 512 * 1024
    private static let maxInlineImageBytes = 8 * 1024 * 1024
    private static let maxTotalInlineImageBytes = 32 * 1024 * 1024

    private var activeRunners: [UUID: PrintModalRunner] = [:]

    func copyAsRichText(
        markdown: String,
        settings: ExtensionSettings,
        pasteboard: NSPasteboard = .general
    ) {
        let rendered = MarkdownRenderer.render(markdown, settings: settings)
        let htmlDoc = MarkdownExportHTML.buildRichTextHTML(from: rendered)
        let htmlData = htmlDoc.data(using: .utf8)

        var rtfData: Data?
        if let htmlData, htmlData.count <= Self.maxSyncRTFBytes {
            if let attr = try? NSAttributedString(
                data: htmlData,
                options: [
                    .documentType: NSAttributedString.DocumentType.html,
                    .characterEncoding: String.Encoding.utf8.rawValue
                ],
                documentAttributes: nil
            ) {
                rtfData = try? attr.data(
                    from: NSRange(location: 0, length: attr.length),
                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
                )
            }
        }

        // Only clear the pasteboard after rendering/conversion finishes
        pasteboard.clearContents()
        if let htmlData {
            pasteboard.setData(htmlData, forType: .html)
        }
        if let rtfData {
            pasteboard.setData(rtfData, forType: .rtf)
        }
        pasteboard.setString(markdown, forType: .string)
    }

    func copyAsHTML(
        markdown: String,
        settings: ExtensionSettings,
        pasteboard: NSPasteboard = .general
    ) {
        let rendered = MarkdownRenderer.render(markdown, settings: settings)
        let semanticHTML = MarkdownExportHTML.buildCleanSemanticHTML(from: rendered)
        pasteboard.clearContents()
        pasteboard.setString(semanticHTML, forType: .string)
    }

    func printDocument(
        window: NSWindow,
        markdown: String,
        title: String,
        isMarkdown: Bool,
        fontSize: CGFloat,
        settings: ExtensionSettings,
        livePreviewWebView: WKWebView?,
        documentDirectory: URL?,
        allowedDroppedURLs: Set<URL>
    ) {
        let printInfo = Self.defaultPrintInfo()
        if !isMarkdown {
            let printView = Self.makePlainTextPrintView(text: markdown, fontSize: fontSize, printInfo: printInfo)
            let op = NSPrintOperation(view: printView, printInfo: printInfo)
            op.showsPrintPanel = true
            op.showsProgressPanel = true
            runModalPrintOperation(op, in: window, keepAlive: printView) { _ in }
            return
        }

        if let wv = livePreviewWebView {
            let op = wv.printOperation(with: printInfo)
            op.showsPrintPanel = true
            op.showsProgressPanel = true
            runModalPrintOperation(op, in: window, keepAlive: nil) { _ in }
            return
        }

        let html = buildOfflineStandaloneHTML(
            title: title,
            markdown: markdown,
            settings: settings,
            documentDirectory: documentDirectory,
            allowedDroppedURLs: allowedDroppedURLs
        )
        Task { @MainActor [weak self, weak window] in
            guard let self, let window else { return }
            let session = OffscreenExportSession()
            let loaded = await session.load(html: html)
            guard loaded else {
                session.teardown()
                self.presentExportError(message: L10n.tr("alert.exportFailed.title", fallback: "Could not prepare document for printing."))
                return
            }
            let op = session.webView.printOperation(with: printInfo)
            op.showsPrintPanel = true
            op.showsProgressPanel = true
            self.runModalPrintOperation(op, in: window, keepAlive: session) { _ in
                session.teardown()
            }
        }
    }

    struct ExportSnapshot {
        let title: String
        let markdown: String
        let isMarkdown: Bool
        let fontSize: CGFloat
        let settings: ExtensionSettings
        let livePreviewWebView: WKWebView?
        let documentDirectory: URL?
        let allowedDroppedURLs: Set<URL>
    }

    func exportPDF(
        window: NSWindow,
        suggestedBaseName: String,
        snapshotProvider: @escaping @MainActor () -> ExportSnapshot,
        onComplete: @escaping @MainActor (Bool) -> Void
    ) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(suggestedBaseName).pdf"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let targetURL = panel.url else {
                Task { @MainActor in onComplete(false) }
                return
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Capture fresh state AFTER the user finishes with the save panel
                let snap = snapshotProvider()
                guard let pdfData = await self.generatePDFData(snapshot: snap) else {
                    self.presentExportError(message: L10n.tr("alert.exportPDFFailed.title", fallback: "Could not export PDF."))
                    onComplete(false)
                    return
                }
                do {
                    try pdfData.write(to: targetURL, options: .atomic)
                    onComplete(true)
                } catch {
                    NSApp.presentError(error)
                    onComplete(false)
                }
            }
        }
    }

    /// Generates genuine multi-page `@media print` paginated PDF bytes.
    func generatePDFData(snapshot: ExportSnapshot) async -> Data? {
        let printInfo = Self.defaultPrintInfo()

        if !snapshot.isMarkdown {
            let printView = Self.makePlainTextPrintView(
                text: snapshot.markdown,
                fontSize: snapshot.fontSize,
                printInfo: printInfo
            )
            let tempPDF = FileManager.default.temporaryDirectory
                .appendingPathComponent("sutto-plain-pdf-\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: tempPDF) }

            guard let saveInfo = printInfo.copy() as? NSPrintInfo else { return nil }
            saveInfo.jobDisposition = .save
            saveInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = tempPDF
            saveInfo.horizontalPagination = .fit
            saveInfo.verticalPagination = .automatic

            let op = NSPrintOperation(view: printView, printInfo: saveInfo)
            op.showsPrintPanel = false
            op.showsProgressPanel = false
            let ok = op.run()
            guard ok, let data = try? Data(contentsOf: tempPDF), !data.isEmpty else {
                return nil
            }
            return data
        }

        if let liveWV = snapshot.livePreviewWebView, let liveWin = liveWV.window {
            return await printWebViewToPaginatedPDF(webView: liveWV, hostWindow: liveWin, printInfo: printInfo)
        }

        let html = buildOfflineStandaloneHTML(
            title: snapshot.title,
            markdown: snapshot.markdown,
            settings: snapshot.settings,
            documentDirectory: snapshot.documentDirectory,
            allowedDroppedURLs: snapshot.allowedDroppedURLs
        )
        let session = OffscreenExportSession()
        defer { session.teardown() }
        let loaded = await session.load(html: html)
        guard loaded else { return nil }
        return await printWebViewToPaginatedPDF(
            webView: session.webView,
            hostWindow: session.hostWindow,
            printInfo: printInfo
        )
    }

    private func printWebViewToPaginatedPDF(
        webView: WKWebView,
        hostWindow: NSWindow,
        printInfo baseInfo: NSPrintInfo
    ) async -> Data? {
        let tempDir = FileManager.default.temporaryDirectory
        let tempPDF = tempDir.appendingPathComponent("sutto-pdf-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tempPDF) }

        guard let saveInfo = baseInfo.copy() as? NSPrintInfo else { return nil }
        saveInfo.jobDisposition = .save
        saveInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = tempPDF
        saveInfo.horizontalPagination = .fit
        saveInfo.verticalPagination = .automatic

        let op = webView.printOperation(with: saveInfo)
        op.showsPrintPanel = false
        op.showsProgressPanel = false

        let succeeded: Bool = await withCheckedContinuation { cont in
            self.runModalPrintOperation(op, in: hostWindow, keepAlive: nil) { ok in
                cont.resume(returning: ok)
            }
        }
        guard succeeded,
              let data = try? Data(contentsOf: tempPDF),
              !data.isEmpty
        else {
            return nil
        }
        return data
    }

    private func runModalPrintOperation(
        _ op: NSPrintOperation,
        in window: NSWindow,
        keepAlive: AnyObject?,
        completion: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        let runnerID = UUID()
        let runner = PrintModalRunner(keepAlive: keepAlive) { [weak self] success in
            self?.activeRunners.removeValue(forKey: runnerID)
            completion(success)
        }
        activeRunners[runnerID] = runner
        op.runModal(
            for: window,
            delegate: runner,
            didRun: #selector(PrintModalRunner.printOperationDidRun(_:success:contextInfo:)),
            contextInfo: nil
        )
    }

    private func buildOfflineStandaloneHTML(
        title: String,
        markdown: String,
        settings: ExtensionSettings,
        documentDirectory: URL?,
        allowedDroppedURLs: Set<URL>
    ) -> String {
        let rendered = MarkdownRenderer.render(markdown, settings: settings)
        let localURIs = Self.resolveAuthorizedLocalImageDataURIs(
            from: rendered,
            documentDirectory: documentDirectory,
            allowedDroppedURLs: allowedDroppedURLs
        )
        return MarkdownExportHTML.buildStandaloneDocument(
            title: title,
            rendered: rendered,
            forceLightPaper: true,
            localImageDataURIs: localURIs
        )
    }

    private static func resolveAuthorizedLocalImageDataURIs(
        from rendered: RenderedDocument,
        documentDirectory: URL?,
        allowedDroppedURLs: Set<URL>
    ) -> [String: String] {
        var result: [String: String] = [:]
        var totalBytes = 0
        let needle = "data-media-src=\""
        for block in rendered.blocks where block.hasMedia {
            let html = block.html
            var searchStart = html.startIndex
            while let range = html.range(of: needle, range: searchStart..<html.endIndex) {
                let valStart = range.upperBound
                guard let endQuote = html[valStart...].firstIndex(of: "\"") else { break }
                let rawAttr = String(html[valStart..<endQuote])
                searchStart = html.index(after: endQuote)
                let rawSrc = rawAttr
                    .replacingOccurrences(of: "&quot;", with: "\"")
                    .replacingOccurrences(of: "&#39;", with: "'")
                    .replacingOccurrences(of: "&lt;", with: "<")
                    .replacingOccurrences(of: "&gt;", with: ">")
                    .replacingOccurrences(of: "&amp;", with: "&")
                if rawSrc.isEmpty || result[rawSrc] != nil { continue }

                guard let resolved = MediaAttachmentPolicy.resolveAuthorizedLocalMedia(
                    rawSource: rawSrc,
                    documentDirectory: documentDirectory,
                    allowedDroppedURLs: allowedDroppedURLs
                ), resolved.kind == .image else { continue }

                let fd = Darwin.open(resolved.fileURL.path, O_RDONLY | O_NOFOLLOW)
                guard fd >= 0 else { continue }
                defer { Darwin.close(fd) }
                var st = stat()
                guard Darwin.fstat(fd, &st) == 0,
                      (st.st_mode & S_IFMT) == S_IFREG,
                      st.st_size > 0,
                      st.st_size <= maxInlineImageBytes,
                      totalBytes + Int(st.st_size) <= maxTotalInlineImageBytes
                else { continue }

                let size = Int(st.st_size)
                var data = Data(count: size)
                var readCount = 0
                let ok = data.withUnsafeMutableBytes { rawBuf -> Bool in
                    guard let base = rawBuf.baseAddress else { return false }
                    while readCount < size {
                        let n = Darwin.read(fd, base.advanced(by: readCount), size - readCount)
                        if n < 0 {
                            if errno == EINTR { continue }
                            return false
                        }
                        if n == 0 { break }
                        readCount += n
                    }
                    return readCount == size
                }
                guard ok else { continue }
                totalBytes += size
                result[rawSrc] = "data:\(resolved.mimeType);base64,\(data.base64EncodedString())"
            }
        }
        return result
    }

    /// Creates an isolated, light-paper, fully laid-out printing `NSTextView` sized to the printable paper width
    /// so plain-text Print and PDF never clip wide lines or omit off-viewport TextKit 2 lines.
    private static func makePlainTextPrintView(
        text: String,
        fontSize: CGFloat,
        printInfo: NSPrintInfo
    ) -> NSTextView {
        let printableWidth = max(240, printInfo.paperSize.width - printInfo.leftMargin - printInfo.rightMargin)
        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        let textContainer = NSTextContainer(size: NSSize(width: printableWidth, height: .greatestFiniteMagnitude))
        textContainer.widthTracksTextView = true
        textContainer.lineFragmentPadding = 0
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)

        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: printableWidth, height: 100), textContainer: textContainer)
        view.appearance = NSAppearance(named: .aqua)
        view.backgroundColor = .white
        view.drawsBackground = true
        view.isEditable = false
        view.isSelectable = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.textContainerInset = .zero

        let printFont = NSFont.monospacedSystemFont(ofSize: min(max(fontSize * 0.78, 9.0), 13.0), weight: .regular)
        let pStyle = NSMutableParagraphStyle()
        pStyle.lineHeightMultiple = 1.45
        pStyle.lineBreakMode = .byWordWrapping

        let attrs: [NSAttributedString.Key: Any] = [
            .font: printFont,
            .foregroundColor: NSColor(srgbRed: 0.114, green: 0.114, blue: 0.122, alpha: 1.0),
            .paragraphStyle: pStyle
        ]
        textStorage.setAttributedString(NSAttributedString(string: text, attributes: attrs))
        layoutManager.ensureLayout(for: textContainer)
        let usedRect = layoutManager.usedRect(for: textContainer)
        view.frame = NSRect(x: 0, y: 0, width: printableWidth, height: max(100, ceil(usedRect.height) + 12))
        return view
    }

    private func presentExportError(message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.runModal()
    }

    private static func defaultPrintInfo() -> NSPrintInfo {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.topMargin = 48
        info.bottomMargin = 48
        info.leftMargin = 48
        info.rightMargin = 48
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = false
        return info
    }
}
