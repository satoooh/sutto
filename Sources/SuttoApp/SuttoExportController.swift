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

@MainActor
private func makeOffscreenHostWindow(
    frame: NSRect,
    alpha: CGFloat,
    contentView: NSView,
    orderBack: Bool = false
) -> NSWindow {
    let window = NSWindow(
        contentRect: frame,
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.isReleasedWhenClosed = false
    window.ignoresMouseEvents = true
    window.collectionBehavior = [.transient, .ignoresCycle]
    window.alphaValue = alpha
    contentView.frame = NSRect(origin: .zero, size: frame.size)
    window.contentView = contentView
    if orderBack {
        window.orderBack(nil)
    }
    return window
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
        self.hostWindow = makeOffscreenHostWindow(frame: frame, alpha: 0, contentView: self.webView)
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

/// Isolated offscreen rich preview session reusing `MarkdownPreviewController` so Edit-mode
/// Print and PDF export render enabled KaTeX math and Mermaid diagrams identically to Preview/Split,
/// strictly offline on light paper, with a bounded timeout and clean teardown.
@MainActor
private final class OffscreenRichExportSession {
    let previewController: MarkdownPreviewController
    let hostWindow: NSWindow

    init(documentDirectory: URL?, allowedDroppedURLs: Set<URL>) {
        let frame = NSRect(x: -10000, y: -10000, width: 612, height: 792)
        self.previewController = MarkdownPreviewController(documentID: UUID())
        self.previewController.updateMediaContext(
            documentDirectory: documentDirectory,
            allowedDroppedURLs: allowedDroppedURLs,
            loadRemoteMediaEnabled: false
        )
        self.hostWindow = makeOffscreenHostWindow(
            frame: frame,
            alpha: 0.01,
            contentView: self.previewController.containerView,
            orderBack: true
        )
    }

    func renderAndWait(
        rendered: RenderedDocument,
        settings: ExtensionSettings,
        presentation: PreviewPresentation = .document,
        mindMapTreeJSON: String? = nil,
        timeoutSeconds: Double = 8.0
    ) async -> WKWebView? {
        previewController.ensureWebViewCreated(
            isDark: false,
            zoomScale: 1.0,
            accentHex: "#007aff",
            headerInset: 40.0
        )
        let patch = BlockDiffer.diff(old: [], new: rendered.blocks)
        let output = PreviewRenderOutput(
            documentID: previewController.previewDocumentID,
            baseGeneration: 0,
            generation: 1,
            settings: settings,
            rendered: rendered,
            patch: patch,
            isFullRefresh: true,
            renderDurationMs: 0
        )

        let deadline = Date().addingTimeInterval(max(1.5, timeoutSeconds))
        var patchDone = false
        previewController.onPatchApplied = { _, _ in
            patchDone = true
        }
        previewController.applyRenderOutput(output)

        while !patchDone && Date() < deadline {
            if previewController.webView == nil {
                return nil
            }
            try? await Task.sleep(nanoseconds: 35_000_000)
        }
        guard patchDone, let wv = previewController.webView else {
            return nil
        }

        if presentation == .mindmap {
            await withCheckedContinuation { cont in
                previewController.setMindMapMode(active: true, treeJSON: mindMapTreeJSON) {
                    cont.resume()
                }
            }
        }

        let settled = await SuttoExportController.waitForExtensionsIdle(
            in: wv,
            expectedGeneration: 1,
            deadline: deadline
        )
        guard settled, previewController.webView === wv else {
            return nil
        }
        return wv
    }

    func teardown() {
        previewController.cleanupOnClose()
        hostWindow.contentView = nil
        hostWindow.close()
    }
}

/// Handles Copy as Rich Text (`⌥⌘C`), Copy as HTML (`⇧⌥⌘C`), paginated Print (`⌘P`), and paginated PDF Export (`⇧⌘E`).
/// Every offscreen request uses an isolated `OffscreenExportSession` so concurrent requests never interfere or leak.
@MainActor
final class SuttoExportController: NSObject {
    private static let maxSyncRTFBytes = 512 * 1024
    private static let maxInlineImageBytes = 8 * 1024 * 1024
    private static let maxTotalInlineImageBytes = 32 * 1024 * 1024

    struct ExportSnapshot {
        let title: String
        let markdown: String
        let isMarkdown: Bool
        let fontSize: CGFloat
        let settings: ExtensionSettings
        let livePreviewWebView: WKWebView?
        let livePreviewGeneration: UInt64?
        let documentDirectory: URL?
        let allowedDroppedURLs: Set<URL>
        var previewPresentation: PreviewPresentation = .document
        var documentTitle: String = "Mind Map"
    }

    private struct ResolvedMarkdownPrintTarget {
        let webView: WKWebView
        let hostWindow: NSWindow?
        let keepAlive: AnyObject?
        let cleanup: @MainActor @Sendable () async -> Void
    }

    private var activeRunners: [UUID: PrintModalRunner] = [:]

    /// Polls `window.__sutto.isExtensionsIdle()` with an independent deadline that cannot hang even if
    /// WebKit fails to answer an `evaluateJavaScript` callback. Errors and missing shells are treated as NOT idle.
    static func waitForExtensionsIdle(
        in webView: WKWebView,
        expectedGeneration: UInt64?,
        deadline: Date
    ) async -> Bool {
        while Date() < deadline {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return false }
            let probeTimeout = min(remaining, 1.5)
            let isIdle = await evaluateExtensionsIdleOnce(
                in: webView,
                expectedGeneration: expectedGeneration,
                timeoutSeconds: probeTimeout
            )
            if isIdle { return true }
            let sleepRemain = deadline.timeIntervalSinceNow
            if sleepRemain <= 0 { return false }
            let sleepNs = UInt64(min(0.045, sleepRemain) * 1_000_000_000.0)
            try? await Task.sleep(nanoseconds: sleepNs)
        }
        return false
    }

    private static func evaluateExtensionsIdleOnce(
        in webView: WKWebView,
        expectedGeneration: UInt64?,
        timeoutSeconds: Double
    ) async -> Bool {
        await withCheckedContinuation { cont in
            var resumed = false
            let finish: @MainActor (Bool) -> Void = { ok in
                guard !resumed else { return }
                resumed = true
                cont.resume(returning: ok)
            }
            let timerTask = Task { @MainActor in
                let ns = UInt64(max(0.05, timeoutSeconds) * 1_000_000_000.0)
                try? await Task.sleep(nanoseconds: ns)
                finish(false)
            }
            webView.evaluateJavaScript("window.__sutto ? window.__sutto.isExtensionsIdle() : null;") { val, err in
                MainActor.assumeIsolated {
                    timerTask.cancel()
                    guard err == nil,
                          let dict = val as? [String: Any],
                          let idle = dict["idle"] as? Bool
                    else {
                        finish(false)
                        return
                    }
                    if let expected = expectedGeneration {
                        let gen = (dict["generation"] as? NSNumber)?.uint64Value ?? 0
                        guard gen == expected else {
                            finish(false)
                            return
                        }
                    }
                    finish(idle)
                }
            }
        }
    }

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

    func printDocument(window: NSWindow, snapshot: ExportSnapshot) {
        let printInfo = Self.defaultPrintInfo()
        if !snapshot.isMarkdown {
            let printView = Self.makePlainTextPrintView(
                text: snapshot.markdown,
                fontSize: snapshot.fontSize,
                printInfo: printInfo
            )
            let op = NSPrintOperation(view: printView, printInfo: printInfo)
            op.showsPrintPanel = true
            op.showsProgressPanel = true
            runModalPrintOperation(op, in: window, keepAlive: printView) { _ in }
            return
        }

        Task { @MainActor [weak self, weak window] in
            guard let self else { return }
            let context = self.makeMarkdownExportContext(snapshot: snapshot)
            guard let target = await self.resolveFirstAvailableMarkdownTarget(
                context: context,
                printInfo: printInfo,
                requireHostWindow: false
            ) else {
                self.presentExportError(message: L10n.tr("alert.exportFailed.title", fallback: "Could not prepare document for printing."))
                return
            }
            guard let window else {
                await target.cleanup()
                return
            }
            let op = target.webView.printOperation(with: printInfo)
            op.showsPrintPanel = true
            op.showsProgressPanel = true
            let cleanup = target.cleanup
            self.runModalPrintOperation(op, in: window, keepAlive: target.keepAlive) { _ in
                Task { @MainActor in
                    await cleanup()
                }
            }
        }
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
    /// Retries eligible Markdown tiers (`live -> richOffscreen -> standaloneHTML`) on either preparation
    /// or printing failure so a transient WebKit print failure still produces a valid PDF.
    func generatePDFData(snapshot: ExportSnapshot) async -> Data? {
        let basePrintInfo = Self.defaultPrintInfo()

        if !snapshot.isMarkdown {
            let tempPDF = FileManager.default.temporaryDirectory
                .appendingPathComponent("sutto-pdf-\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: tempPDF) }
            guard let saveInfo = Self.configurePDFSavePrintInfo(basePrintInfo, to: tempPDF) else {
                return nil
            }
            let printView = Self.makePlainTextPrintView(
                text: snapshot.markdown,
                fontSize: snapshot.fontSize,
                printInfo: basePrintInfo
            )
            let op = NSPrintOperation(view: printView, printInfo: saveInfo)
            op.showsPrintPanel = false
            op.showsProgressPanel = false
            let ok = op.run()
            guard ok, let data = try? Data(contentsOf: tempPDF), !data.isEmpty else {
                return nil
            }
            return data
        }

        let context = makeMarkdownExportContext(snapshot: snapshot)
        for tier in MarkdownExportTier.allCases {
            let tempPDF = FileManager.default.temporaryDirectory
                .appendingPathComponent("sutto-pdf-\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: tempPDF) }
            guard let saveInfo = Self.configurePDFSavePrintInfo(basePrintInfo, to: tempPDF),
                  let target = await prepareMarkdownTarget(
                      tier: tier,
                      context: context,
                      printInfo: saveInfo,
                      requireHostWindow: true
                  )
            else {
                continue
            }
            guard let hostWindow = target.hostWindow else {
                await target.cleanup()
                continue
            }

            let op = target.webView.printOperation(with: saveInfo)
            op.showsPrintPanel = false
            op.showsProgressPanel = false

            let succeeded: Bool = await withCheckedContinuation { cont in
                self.runModalPrintOperation(op, in: hostWindow, keepAlive: target.keepAlive) { ok in
                    cont.resume(returning: ok)
                }
            }
            await target.cleanup()

            if succeeded, let data = try? Data(contentsOf: tempPDF), !data.isEmpty {
                return data
            }
        }
        return nil
    }

    private enum MarkdownExportTier: CaseIterable {
        case live
        case richOffscreen
        case standaloneHTML
    }

    private struct MarkdownExportContext {
        let snapshot: ExportSnapshot
        let rendered: RenderedDocument
        let needsRichExtensions: Bool
        let mindMapTreeJSON: String?
    }

    private func makeMarkdownExportContext(snapshot: ExportSnapshot) -> MarkdownExportContext {
        let rendered = MarkdownRenderer.render(snapshot.markdown, settings: snapshot.settings)
        let needsRichExtensions = (snapshot.settings.texMathEnabled && rendered.hasMath)
            || (snapshot.settings.mermaidEnabled && rendered.hasMermaid)
            || (snapshot.settings.markmapEnabled && rendered.hasMarkmap)
            || snapshot.previewPresentation == .mindmap
        let mindMapTreeJSON: String? = snapshot.previewPresentation == .mindmap
            ? MarkmapParser.encodeJSON(MarkmapParser.parse(snapshot.markdown, fallbackTitle: snapshot.documentTitle))
            : nil
        return MarkdownExportContext(
            snapshot: snapshot,
            rendered: rendered,
            needsRichExtensions: needsRichExtensions,
            mindMapTreeJSON: mindMapTreeJSON
        )
    }

    private func resolveFirstAvailableMarkdownTarget(
        context: MarkdownExportContext,
        printInfo: NSPrintInfo,
        requireHostWindow: Bool
    ) async -> ResolvedMarkdownPrintTarget? {
        for tier in MarkdownExportTier.allCases {
            if let target = await prepareMarkdownTarget(
                tier: tier,
                context: context,
                printInfo: printInfo,
                requireHostWindow: requireHostWindow
            ) {
                return target
            }
        }
        return nil
    }

    private func prepareMarkdownTarget(
        tier: MarkdownExportTier,
        context: MarkdownExportContext,
        printInfo: NSPrintInfo,
        requireHostWindow: Bool
    ) async -> ResolvedMarkdownPrintTarget? {
        let snapshot = context.snapshot
        switch tier {
        case .live:
            guard let liveWV = snapshot.livePreviewWebView,
                  liveWV.superview != nil,
                  liveWV.navigationDelegate != nil,
                  (!requireHostWindow || liveWV.window != nil)
            else {
                return nil
            }
            let liveReady: Bool = if context.needsRichExtensions {
                await Self.waitForExtensionsIdle(
                    in: liveWV,
                    expectedGeneration: snapshot.livePreviewGeneration,
                    deadline: Date().addingTimeInterval(4.0)
                )
            } else {
                true
            }
            guard liveReady,
                  liveWV.superview != nil,
                  liveWV.navigationDelegate != nil,
                  (!requireHostWindow || liveWV.window != nil)
            else {
                return nil
            }
            if context.needsRichExtensions {
                await MarkdownPreviewController.prepareForPrint(in: liveWV)
            }
            guard liveWV.superview != nil,
                  liveWV.navigationDelegate != nil,
                  (!requireHostWindow || liveWV.window != nil)
            else {
                if context.needsRichExtensions {
                    await MarkdownPreviewController.restoreAfterPrint(in: liveWV)
                }
                return nil
            }
            if snapshot.previewPresentation == .mindmap {
                await Self.applyMindMapLandscapeIfNeeded(in: liveWV, printInfo: printInfo)
            }
            let hostWindow = liveWV.window
            if requireHostWindow && hostWindow == nil {
                if context.needsRichExtensions {
                    await MarkdownPreviewController.restoreAfterPrint(in: liveWV)
                }
                return nil
            }
            return ResolvedMarkdownPrintTarget(
                webView: liveWV,
                hostWindow: hostWindow,
                keepAlive: nil,
                cleanup: {
                    if context.needsRichExtensions {
                        await MarkdownPreviewController.restoreAfterPrint(in: liveWV)
                    }
                }
            )

        case .richOffscreen:
            guard context.needsRichExtensions && MarkdownPreviewController.hasBundledExtensionsDirectory() else {
                return nil
            }
            let richSession = OffscreenRichExportSession(
                documentDirectory: snapshot.documentDirectory,
                allowedDroppedURLs: snapshot.allowedDroppedURLs
            )
            guard let richWV = await richSession.renderAndWait(
                rendered: context.rendered,
                settings: snapshot.settings,
                presentation: snapshot.previewPresentation,
                mindMapTreeJSON: context.mindMapTreeJSON
            ) else {
                richSession.teardown()
                return nil
            }
            await MarkdownPreviewController.prepareForPrint(in: richWV)
            if snapshot.previewPresentation == .mindmap {
                await Self.applyMindMapLandscapeIfNeeded(in: richWV, printInfo: printInfo)
            }
            return ResolvedMarkdownPrintTarget(
                webView: richWV,
                hostWindow: richSession.hostWindow,
                keepAlive: richSession,
                cleanup: { richSession.teardown() }
            )

        case .standaloneHTML:
            let html = buildOfflineStandaloneHTML(
                title: snapshot.title,
                rendered: context.rendered,
                documentDirectory: snapshot.documentDirectory,
                allowedDroppedURLs: snapshot.allowedDroppedURLs
            )
            let session = OffscreenExportSession()
            guard await session.load(html: html) else {
                session.teardown()
                return nil
            }
            return ResolvedMarkdownPrintTarget(
                webView: session.webView,
                hostWindow: session.hostWindow,
                keepAlive: session,
                cleanup: { session.teardown() }
            )
        }
    }

    private static func applyMindMapLandscapeIfNeeded(in webView: WKWebView, printInfo: NSPrintInfo) async {
        if let bounds = await MarkdownPreviewController.getMindMapBounds(in: webView),
           bounds.width > bounds.height * 1.15
        {
            printInfo.orientation = .landscape
        }
    }

    private static func configurePDFSavePrintInfo(_ baseInfo: NSPrintInfo, to destinationURL: URL) -> NSPrintInfo? {
        guard let saveInfo = baseInfo.copy() as? NSPrintInfo else { return nil }
        saveInfo.jobDisposition = .save
        saveInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = destinationURL
        saveInfo.horizontalPagination = .fit
        saveInfo.verticalPagination = .automatic
        return saveInfo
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
        rendered: RenderedDocument,
        documentDirectory: URL?,
        allowedDroppedURLs: Set<URL>
    ) -> String {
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
                let rawSrc = MarkdownExportHTML.unescapeHTML(rawAttr)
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
