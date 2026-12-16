import AppKit
import Darwin
import SuttoCore
import WebKit

@MainActor
private protocol LocalMediaTokenResolver: AnyObject {
    func resolveLocalMedia(token: String) -> ResolvedLocalMedia?
}

private final class ActiveSchemeTaskRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var activeIDs: Set<ObjectIdentifier> = []

    func register(_ id: ObjectIdentifier) {
        lock.lock()
        activeIDs.insert(id)
        lock.unlock()
    }

    func unregister(_ id: ObjectIdentifier) {
        lock.lock()
        activeIDs.remove(id)
        lock.unlock()
    }

    func isActive(_ id: ObjectIdentifier) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeIDs.contains(id)
    }

    /// Atomically removes `id` if active and returns `true` iff it was active.
    func consumeIfActive(_ id: ObjectIdentifier) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeIDs.remove(id) != nil
    }
}

private final class SchemeTaskBox: @unchecked Sendable {
    let task: any WKURLSchemeTask
    let id: ObjectIdentifier

    init(_ task: any WKURLSchemeTask) {
        self.task = task
        self.id = ObjectIdentifier(task as AnyObject)
    }
}

private final class SuttoAssetSchemeHandler: NSObject, WKURLSchemeHandler {
    nonisolated private static let maxFullTransferBytes: UInt64 = 32 * 1024 * 1024
    nonisolated private static let maxChunkBytes: UInt64 = 2 * 1024 * 1024

    private let extensionsRootURL: URL?
    weak var mediaResolver: (any LocalMediaTokenResolver)?
    private let taskRegistry = ActiveSchemeTaskRegistry()
    private let mediaQueue = DispatchQueue(
        label: "io.github.satoooh.Sutto.mediaIO",
        qos: .userInitiated,
        attributes: .concurrent
    )

    init(extensionsRootURL: URL?, mediaResolver: (any LocalMediaTokenResolver)?) {
        self.extensionsRootURL = extensionsRootURL?.resolvingSymlinksInPath().standardizedFileURL
        self.mediaResolver = mediaResolver
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let box = SchemeTaskBox(urlSchemeTask)
        taskRegistry.register(box.id)

        guard let url = urlSchemeTask.request.url,
              url.scheme == PreviewSecurityPolicy.assetScheme,
              (url.host ?? "").isEmpty
        else {
            finishWithError(box, NSError(domain: NSURLErrorDomain, code: NSURLErrorNoPermissionsToReadFile))
            return
        }

        let path = url.path
        guard PreviewSecurityPolicy.isAllowedAssetPath(path) else {
            finishWithError(box, NSError(domain: NSURLErrorDomain, code: NSURLErrorNoPermissionsToReadFile))
            return
        }

        if path.hasPrefix("/doc-media/") {
            serveDocumentMediaAsync(path: path, url: url, rangeHeader: urlSchemeTask.request.value(forHTTPHeaderField: "Range"), box: box)
            return
        }

        guard let root = extensionsRootURL else {
            finishWithError(box, NSError(domain: NSURLErrorDomain, code: NSURLErrorNoPermissionsToReadFile))
            return
        }

        let relative = String(path.dropFirst())
        let candidateURL = root.appendingPathComponent(relative).resolvingSymlinksInPath().standardizedFileURL
        let rootComponents = root.pathComponents
        let candidateComponents = candidateURL.pathComponents
        guard candidateComponents.count > rootComponents.count,
              Array(candidateComponents.prefix(rootComponents.count)) == rootComponents,
              let data = try? Data(contentsOf: candidateURL)
        else {
            finishWithError(box, NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist))
            return
        }

        let mimeType: String
        let encodingName: String?
        switch candidateURL.pathExtension.lowercased() {
        case "js":
            mimeType = "application/javascript"
            encodingName = "utf-8"
        case "css":
            mimeType = "text/css"
            encodingName = "utf-8"
        case "woff2":
            mimeType = "font/woff2"
            encodingName = nil
        default:
            mimeType = "application/octet-stream"
            encodingName = nil
        }

        let response = URLResponse(
            url: url,
            mimeType: mimeType,
            expectedContentLength: data.count,
            textEncodingName: encodingName
        )
        guard taskRegistry.consumeIfActive(box.id) else { return }
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        let id = ObjectIdentifier(urlSchemeTask as AnyObject)
        taskRegistry.unregister(id)
    }

    private func finishWithError(_ box: SchemeTaskBox, _ error: Error) {
        guard taskRegistry.consumeIfActive(box.id) else { return }
        box.task.didFailWithError(error)
    }

    private func serveDocumentMediaAsync(
        path: String,
        url: URL,
        rangeHeader: String?,
        box: SchemeTaskBox
    ) {
        let token = String(path.dropFirst("/doc-media/".count))
        let resolved: ResolvedLocalMedia? = MainActor.assumeIsolated {
            mediaResolver?.resolveLocalMedia(token: token)
        }
        guard let media = resolved else {
            finishWithError(box, NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist))
            return
        }

        let registry = taskRegistry
        mediaQueue.async {
            guard registry.isActive(box.id) else { return }
            Self.readAndDeliverMedia(
                media: media,
                url: url,
                rangeHeader: rangeHeader,
                box: box,
                registry: registry
            )
        }
    }

    nonisolated private static func readAndDeliverMedia(
        media: ResolvedLocalMedia,
        url: URL,
        rangeHeader: String?,
        box: SchemeTaskBox,
        registry: ActiveSchemeTaskRegistry
    ) {
        func failOnMain(_ code: Int) {
            DispatchQueue.main.async {
                guard registry.consumeIfActive(box.id) else { return }
                box.task.didFailWithError(NSError(domain: NSURLErrorDomain, code: code))
            }
        }

        // Open non-blocking and never follow a swapped leaf symlink
        let fd = Darwin.open(media.fileURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            failOnMain(NSURLErrorFileDoesNotExist)
            return
        }
        defer { Darwin.close(fd) }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG
        else {
            failOnMain(NSURLErrorNoPermissionsToReadFile)
            return
        }

        // Verify exact file identity (st_dev, st_ino) against the authorized snapshot (blocks TOCTOU leaf/ancestor symlink swap)
        if media.inode != 0 && (st.st_dev != media.deviceID || st.st_ino != media.inode) {
            failOnMain(NSURLErrorNoPermissionsToReadFile)
            return
        }

        let totalSize = UInt64(max(0, st.st_size))

        if let rangeHeader, let parsedRange = MediaByteRange.parse(rangeHeader, totalSize: totalSize) {
            switch parsedRange {
            case .unsatisfiable:
                let headers = [
                    "Content-Range": "bytes */\(totalSize)",
                    "Cache-Control": "no-store"
                ]
                guard let resp = HTTPURLResponse(url: url, statusCode: 416, httpVersion: "HTTP/1.1", headerFields: headers) else {
                    failOnMain(NSURLErrorBadServerResponse)
                    return
                }
                DispatchQueue.main.async {
                    guard registry.consumeIfActive(box.id) else { return }
                    box.task.didReceive(resp)
                    box.task.didFinish()
                }
                return

            case .range(let start, let requestedEnd):
                let cappedEnd = min(requestedEnd, start + maxChunkBytes - 1)
                let expectedCount = Int(cappedEnd - start + 1)
                guard let data = readExactBytes(fd: fd, offset: start, count: expectedCount) else {
                    failOnMain(NSURLErrorNetworkConnectionLost)
                    return
                }
                let actualEnd = start + UInt64(data.count) - 1
                let headers = [
                    "Content-Type": media.mimeType,
                    "Accept-Ranges": "bytes",
                    "Content-Range": "bytes \(start)-\(actualEnd)/\(totalSize)",
                    "Content-Length": "\(data.count)",
                    "Cache-Control": "no-store",
                    "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'"
                ]
                guard let resp = HTTPURLResponse(url: url, statusCode: 206, httpVersion: "HTTP/1.1", headerFields: headers) else {
                    failOnMain(NSURLErrorBadServerResponse)
                    return
                }
                DispatchQueue.main.async {
                    guard registry.consumeIfActive(box.id) else { return }
                    box.task.didReceive(resp)
                    box.task.didReceive(data)
                    box.task.didFinish()
                }
                return
            }
        }

        // Non-range full transfer (images or small non-range media, capped at 32 MiB)
        if totalSize > maxFullTransferBytes {
            failOnMain(NSURLErrorDataLengthExceedsMaximum)
            return
        }

        let headers = [
            "Content-Type": media.mimeType,
            "Accept-Ranges": "bytes",
            "Content-Length": "\(totalSize)",
            "Cache-Control": "no-store",
            "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'"
        ]
        guard let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) else {
            failOnMain(NSURLErrorBadServerResponse)
            return
        }

        guard registry.isActive(box.id) else { return }
        DispatchQueue.main.async {
            guard registry.isActive(box.id) else { return }
            box.task.didReceive(resp)
        }

        var offset: UInt64 = 0
        while offset < totalSize {
            guard registry.isActive(box.id) else { return }
            let toRead = Int(min(totalSize - offset, maxChunkBytes))
            guard let chunk = readExactBytes(fd: fd, offset: offset, count: toRead) else {
                failOnMain(NSURLErrorNetworkConnectionLost)
                return
            }
            offset += UInt64(chunk.count)
            DispatchQueue.main.async {
                guard registry.isActive(box.id) else { return }
                box.task.didReceive(chunk)
            }
        }

        DispatchQueue.main.async {
            guard registry.consumeIfActive(box.id) else { return }
            box.task.didFinish()
        }
    }

    /// Reads exactly `count` bytes from `fd` starting at `offset` via `pread`.
    /// Returns `nil` on I/O error or premature EOF (file truncated mid-transfer).
    nonisolated private static func readExactBytes(fd: Int32, offset: UInt64, count: Int) -> Data? {
        guard count > 0 else { return Data() }
        var data = Data(count: count)
        var totalRead = 0
        let ok = data.withUnsafeMutableBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress else { return false }
            while totalRead < count {
                let n = Darwin.pread(fd, base.advanced(by: totalRead), count - totalRead, off_t(offset + UInt64(totalRead)))
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if n == 0 {
                    // Premature EOF before expected length
                    return false
                }
                totalRead += n
            }
            return true
        }
        return ok ? data : nil
    }
}

private final class WeakScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: MarkdownPreviewController?

    init(target: MarkdownPreviewController) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            target?.handleScriptMessage(message)
        }
    }
}

private struct MediaDescriptor: Encodable {
    let url: String
    let kind: String
    let isRemote: Bool
}

private struct PatchEnvelope: Encodable {
    let generation: UInt64
    let isFullRefresh: Bool
    let texMathEnabled: Bool
    let mermaidEnabled: Bool
    let markmapEnabled: Bool
    let loadRemoteMediaEnabled: Bool
    let blockedMermaidHashes: [String]
    let mediaMap: [String: MediaDescriptor]
    let patch: BlockDiffPatch
}

@MainActor
public final class MarkdownPreviewController: NSObject, WKNavigationDelegate, WKUIDelegate, EvictablePreviewOwner, LocalMediaTokenResolver {
    public let previewDocumentID: UUID
    public let containerView: NSView

    public var onUserManualScroll: ((Int) -> Void)?
    public var onScrollOffsetChanged: ((CGFloat) -> Void)?
    public var onPatchApplied: ((UInt64, Double) -> Void)?
    public var onMermaidWatchdogTriggered: ((String) -> Void)?
    public var onToggleTask: ((UInt64, Int, String, Int, Bool) -> Void)?
    public var onJumpToBlock: ((UInt64, Int) -> Void)?
    public var onJumpToLine: ((Int, Int) -> Void)?
    public var onFindCountUpdated: ((Int, Int, Bool) -> Void)?
    public var onOpenRelativeMarkdown: ((MediaAttachmentPolicy.ResolvedRelativeMarkdownLink) -> Void)?

    public private(set) var webView: WKWebView?
    public private(set) var renderedBlocks: [RenderedBlock] = []
    public private(set) var appliedBlocks: [RenderedBlock] = []
    public private(set) var lastAppliedGeneration: UInt64 = 0
    public private(set) var lastAppliedSettings: ExtensionSettings?
    public private(set) var isWebViewReady = false
    public private(set) var nativeShellLoadCount: Int = 0
    public private(set) var mermaidWatchdogRecoveryCount: Int = 0

    private var webViewEpoch: UInt64 = 0
    private var mermaidWatchdog: MermaidWatchdogPolicy
    private var mermaidWatchdogTask: Task<Void, Never>?
    private var recentTerminationDates: [Date] = []
    private static let maxConsecutiveTerminations = 2
    private static let terminationWindowSeconds: TimeInterval = 10.0
    private var isSendingPatch = false
    private var queuedOutput: PreviewRenderOutput?
    private var latestKnownOutput: PreviewRenderOutput?
    private var pendingScrollTarget: ScrollTarget?
    private var currentZoomScale: Double = 1.0
    private var currentThemeIsDark: Bool = false
    private var currentAccentHex: String = "#007aff"
    private var currentHeaderInset: CGFloat = 64.0
    private var currentColumnMaxPx: Int = AppPreferences.defaults.editorLineWidth.previewColumnMaxPx
    private var currentReadOnly: Bool = false
    private var currentSettings: ExtensionSettings = .defaults
    private var currentPresentation: PreviewPresentation = .document
    private var currentMindMapTreeJSON: String?
    private var cachedTopBlockIndex: Int = 0
    private var isMarkedHidden = false
    private var isVisible = false

    public private(set) var documentDirectory: URL?
    private var documentDirectoryPin: MediaAttachmentPolicy.AuthorizedDirectoryPin?
    public private(set) var allowedDroppedMediaURLs: Set<URL> = []
    public private(set) var loadRemoteMediaEnabled: Bool = AppPreferencesStore().load().loadRemoteMediaEnabled
    public private(set) var allowRemoteMediaForCurrentDocument: Bool = false
    public var effectiveRemoteMediaEnabled: Bool {
        loadRemoteMediaEnabled || allowRemoteMediaForCurrentDocument
    }

    private var tokenToMedia: [String: ResolvedLocalMedia] = [:]
    private var urlToToken: [URL: String] = [:]
    private var tokenOrder: [String] = []
    private var mediaScopeGeneration: UInt64 = 0
    private var needsMediaFullRefresh = false
    private static let maxLocalMediaTokens = 1024

    public init(documentID: UUID, mermaidWatchdog: MermaidWatchdogPolicy = MermaidWatchdogPolicy()) {
        self.previewDocumentID = documentID
        self.mermaidWatchdog = mermaidWatchdog
        self.containerView = NSView(frame: .zero)
        self.containerView.autoresizingMask = [.width, .height]
        super.init()
        WebViewPoolManager.shared.register(self)
    }

    public func updateMediaContext(
        documentDirectory: URL?,
        allowedDroppedURLs: Set<URL>,
        loadRemoteMediaEnabled: Bool
    ) {
        let normalizedDir = documentDirectory?.resolvingSymlinksInPath().standardizedFileURL
        let prevEffectiveRemote = effectiveRemoteMediaEnabled
        let prevGlobalRemote = self.loadRemoteMediaEnabled
        let dirChanged = (self.documentDirectory != normalizedDir)
        let localScopeChanged = (dirChanged || self.allowedDroppedMediaURLs != allowedDroppedURLs)

        if dirChanged {
            allowRemoteMediaForCurrentDocument = false
            documentDirectoryPin = normalizedDir.flatMap { MediaAttachmentPolicy.pinDirectory($0) }
        } else if normalizedDir != nil && documentDirectoryPin == nil {
            documentDirectoryPin = normalizedDir.flatMap { MediaAttachmentPolicy.pinDirectory($0) }
        }
        // Explicitly turning off global remote media also revokes any active per-document grant
        if prevGlobalRemote && !loadRemoteMediaEnabled {
            allowRemoteMediaForCurrentDocument = false
        }
        self.documentDirectory = normalizedDir
        self.allowedDroppedMediaURLs = allowedDroppedURLs
        self.loadRemoteMediaEnabled = loadRemoteMediaEnabled
        let remoteChanged = (prevEffectiveRemote != effectiveRemoteMediaEnabled)

        if localScopeChanged {
            mediaScopeGeneration &+= 1
            // Immediately retire old directory/allowlist grants so stale tokens cannot be fetched mid-transition
            tokenToMedia.removeAll()
            urlToToken.removeAll()
            tokenOrder.removeAll()
            needsMediaFullRefresh = true
        }

        if remoteChanged, webView != nil {
            let shouldRebuild = isVisible
            let replay = latestKnownOutput
            releaseWebView()
            if shouldRebuild {
                ensureWebViewCreated(
                    isDark: currentThemeIsDark,
                    zoomScale: currentZoomScale,
                    accentHex: currentAccentHex,
                    headerInset: currentHeaderInset
                )
                if let replay {
                    queuedOutput = replay
                }
            }
            return
        }

        if localScopeChanged, isVisible, isWebViewReady, let replay = latestKnownOutput {
            if isSendingPatch {
                queuedOutput = replay
            } else {
                sendPatchToWebView(replay, forceFullRefreshOverride: true)
            }
        }
    }

    fileprivate func resolveLocalMedia(token: String) -> ResolvedLocalMedia? {
        tokenToMedia[token]
    }

    private func enableRemoteMediaForCurrentDocument() {
        guard !allowRemoteMediaForCurrentDocument else { return }
        allowRemoteMediaForCurrentDocument = true
        let savedTopBlock = cachedTopBlockIndex
        let shouldRebuild = isVisible
        let replay = latestKnownOutput
        releaseWebView()
        if shouldRebuild {
            if savedTopBlock > 0 {
                pendingScrollTarget = ScrollTarget(blockIndex: savedTopBlock, fractionWithinBlock: 0)
            }
            ensureWebViewCreated(
                isDark: currentThemeIsDark,
                zoomScale: currentZoomScale,
                accentHex: currentAccentHex,
                headerInset: currentHeaderInset
            )
            if let replay {
                queuedOutput = replay
            }
        }
    }

    public func cleanupOnClose() {
        isVisible = false
        allowRemoteMediaForCurrentDocument = false
        documentDirectoryPin = nil
        releaseWebView()
        WebViewPoolManager.shared.unregister(previewDocumentID)
    }

    public func ensureWebViewCreated(isDark: Bool, zoomScale: Double, accentHex: String? = nil, headerInset: CGFloat? = nil) {
        currentThemeIsDark = isDark
        currentZoomScale = zoomScale
        if let accentHex {
            currentAccentHex = accentHex
        } else {
            let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua) ?? NSApp.effectiveAppearance
            currentAccentHex = SuttoTheme.accentHexCSS(for: appearance)
        }
        if let headerInset {
            currentHeaderInset = headerInset
        }
        isVisible = true
        isMarkedHidden = false
        WebViewPoolManager.shared.markVisible(previewDocumentID)

        if webView != nil {
            updateAppearance(isDark: isDark, accentHex: currentAccentHex)
            updateZoom(scale: zoomScale)
            updateHeaderInset(currentHeaderInset)
            if needsMediaFullRefresh, isWebViewReady, !isSendingPatch, let replay = latestKnownOutput {
                sendPatchToWebView(replay, forceFullRefreshOverride: true)
            }
            return
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let extensionsURL = Self.resolveBundledExtensionsDirectory()
        let schemeHandler = SuttoAssetSchemeHandler(extensionsRootURL: extensionsURL, mediaResolver: self)
        config.setURLSchemeHandler(schemeHandler, forURLScheme: PreviewSecurityPolicy.assetScheme)

        let controller = WKUserContentController()
        controller.add(WeakScriptMessageProxy(target: self), name: "sutto")
        config.userContentController = controller

        let wv = WKWebView(frame: containerView.bounds, configuration: config)
        wv.autoresizingMask = [.width, .height]
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.setValue(false, forKey: "drawsBackground")

        containerView.addSubview(wv)
        self.webView = wv
        self.webViewEpoch &+= 1
        self.isWebViewReady = false
        self.isSendingPatch = false
        self.appliedBlocks = []
        self.lastAppliedGeneration = 0
        self.lastAppliedSettings = nil
        self.nativeShellLoadCount += 1

        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let lang = Locale.preferredLanguages.first ?? "en"
        let copyLabel = L10n.tr("preview.copyCode", fallback: "Copy code")
        let copyHeadingLabel = L10n.tr("preview.copyHeadingLink", fallback: "Copy heading link")
        let allowRemoteLabel = L10n.tr("preview.allowRemoteMediaOnce", fallback: "Load remote media")
        let emptyTaskLabel = L10n.tr("preview.taskItemFallback", fallback: "Task item")
        let footnoteBackrefLabel = L10n.tr("preview.footnoteBackref", fallback: "Back to reference")
        let frontmatterTitleLabel = L10n.tr("preview.frontmatter.title", fallback: "Frontmatter")
        let frontmatterOnePropLabel = L10n.tr("preview.frontmatter.oneProperty", fallback: "1 property")
        let frontmatterManyPropsTemplate = L10n.tr("preview.frontmatter.manyProperties", fallback: "%d properties")
        let markmapFitLabel = L10n.tr("markmap.hud.fit", fallback: "Fit to view")
        let markmapZoomInLabel = L10n.tr("markmap.hud.zoomIn", fallback: "Zoom in")
        let markmapZoomOutLabel = L10n.tr("markmap.hud.zoomOut", fallback: "Zoom out")
        let markmapExpandAllLabel = L10n.tr("markmap.hud.expandAll", fallback: "Expand all")
        let markmapCollapseAllLabel = L10n.tr("markmap.hud.collapseAll", fallback: "Collapse all")
        let markmapToggleLayoutLabel = L10n.tr("markmap.hud.toggleLayout", fallback: "Switch layout")
        let shellHTML = PreviewShellHTML.makeShell(
            nonce: nonce,
            isDark: isDark,
            zoomScale: zoomScale,
            accentHex: currentAccentHex,
            headerInsetPx: Int(currentHeaderInset.rounded()),
            languageCode: lang,
            copyCodeLabel: copyLabel,
            copyHeadingLabel: copyHeadingLabel,
            allowRemoteMediaLabel: allowRemoteLabel,
            emptyTaskLabel: emptyTaskLabel,
            footnoteBackrefLabel: footnoteBackrefLabel,
            frontmatterTitleLabel: frontmatterTitleLabel,
            frontmatterOnePropLabel: frontmatterOnePropLabel,
            frontmatterManyPropsTemplate: frontmatterManyPropsTemplate,
            markmapFitLabel: markmapFitLabel,
            markmapZoomInLabel: markmapZoomInLabel,
            markmapZoomOutLabel: markmapZoomOutLabel,
            markmapExpandAllLabel: markmapExpandAllLabel,
            markmapCollapseAllLabel: markmapCollapseAllLabel,
            markmapToggleLayoutLabel: markmapToggleLayoutLabel,
            allowLocalMedia: true,
            allowRemoteMedia: effectiveRemoteMediaEnabled
        )
        let baseURL = URL(string: "\(PreviewSecurityPolicy.assetScheme)://app/")
        wv.loadHTMLString(shellHTML, baseURL: baseURL)
    }

    public func markHidden() {
        isVisible = false
        guard webView != nil, !isMarkedHidden else { return }
        isMarkedHidden = true
        WebViewPoolManager.shared.markHidden(previewDocumentID)
    }

    public func evictWebViewFromPool() {
        releaseWebView()
    }

    public func releaseWebView() {
        mermaidWatchdogTask?.cancel()
        mermaidWatchdogTask = nil
        mermaidWatchdog.clearActiveRender()
        guard let wv = webView else { return }
        webViewEpoch &+= 1
        wv.navigationDelegate = nil
        wv.uiDelegate = nil
        wv.configuration.userContentController.removeScriptMessageHandler(forName: "sutto")
        wv.stopLoading()
        wv.removeFromSuperview()
        webView = nil
        isWebViewReady = false
        isSendingPatch = false
        queuedOutput = nil
        appliedBlocks = []
        lastAppliedGeneration = 0
        lastAppliedSettings = nil
        isMarkedHidden = false
        tokenToMedia.removeAll()
        urlToToken.removeAll()
        tokenOrder.removeAll()
    }

    public func applyRenderOutput(_ output: PreviewRenderOutput) {
        guard output.documentID == previewDocumentID else { return }
        latestKnownOutput = output
        renderedBlocks = output.rendered.blocks
        currentSettings = output.settings

        guard isWebViewReady, webView != nil else {
            queuedOutput = output
            return
        }
        if isSendingPatch {
            queuedOutput = output
            return
        }
        sendPatchToWebView(output)
    }

    public func scrollToTarget(_ target: ScrollTarget) {
        guard isWebViewReady, let wv = webView else {
            pendingScrollTarget = target
            return
        }
        cachedTopBlockIndex = target.blockIndex
        let js = String(format: "window.__sutto && window.__sutto.scrollToTarget(%d, %.6f);", target.blockIndex, target.fractionWithinBlock)
        wv.evaluateJavaScript(js, completionHandler: nil)
    }

    public func scrollToFragment(_ fragment: String, completion: (@MainActor (Bool) -> Void)? = nil) {
        guard isWebViewReady, let wv = webView, !fragment.isEmpty else {
            completion?(false)
            return
        }
        wv.callAsyncJavaScript(
            "return Boolean(window.__sutto && window.__sutto.scrollToFragment(id));",
            arguments: ["id": fragment],
            in: nil,
            in: .page
        ) { result in
            let found: Bool
            switch result {
            case .success(let value):
                found = (value as? Bool) ?? false
            case .failure:
                found = false
            }
            Task { @MainActor in
                completion?(found)
            }
        }
    }

    public var lastKnownTopBlockIndex: Int {
        cachedTopBlockIndex
    }

    public func updateAppearance(isDark: Bool, accentHex: String? = nil) {
        currentThemeIsDark = isDark
        if let accentHex {
            currentAccentHex = accentHex
        } else {
            let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua) ?? NSApp.effectiveAppearance
            currentAccentHex = SuttoTheme.accentHexCSS(for: appearance)
        }
        guard isWebViewReady, let wv = webView else { return }
        let theme = isDark ? "dark" : "light"
        let mmd = currentSettings.mermaidEnabled ? "true" : "false"
        wv.evaluateJavaScript("window.__sutto && window.__sutto.setTheme('\(theme)', { mermaidEnabled: \(mmd), accentColor: '\(currentAccentHex)' });", completionHandler: nil)
    }

    public func updateZoom(scale: Double) {
        currentZoomScale = scale
        guard isWebViewReady, let wv = webView else { return }
        wv.evaluateJavaScript(String(format: "window.__sutto && window.__sutto.setZoom(%.4f);", scale), completionHandler: nil)
    }

    public func updateHeaderInset(_ inset: CGFloat) {
        let clamped = max(40.0, inset.rounded())
        currentHeaderInset = clamped
        guard isWebViewReady, let wv = webView else { return }
        wv.evaluateJavaScript("window.__sutto && window.__sutto.setHeaderInset(\(Int(clamped)));", completionHandler: nil)
    }

    public func updateColumnWidth(maxPx: Int) {
        let clamped = max(480, min(1100, maxPx))
        currentColumnMaxPx = clamped
        guard isWebViewReady, let wv = webView else { return }
        wv.evaluateJavaScript("window.__sutto && window.__sutto.setColumnWidth(\(clamped));", completionHandler: nil)
    }

    public func setReadOnly(_ readOnly: Bool) {
        currentReadOnly = readOnly
        guard isWebViewReady, let wv = webView else { return }
        wv.evaluateJavaScript("window.__sutto && window.__sutto.setReadOnly(\(readOnly ? "true" : "false"));", completionHandler: nil)
    }

    public func setMindMapMode(active: Bool, treeJSON: String?, completion: (@MainActor () -> Void)? = nil) {
        currentPresentation = active ? .mindmap : .document
        currentMindMapTreeJSON = active ? treeJSON : nil
        guard isWebViewReady, let wv = webView else {
            completion?()
            return
        }
        wv.callAsyncJavaScript(
            "return window.__sutto ? window.__sutto.setMindMapMode(active, treeJSON) : null;",
            arguments: ["active": active, "treeJSON": treeJSON ?? ""],
            in: nil,
            in: .page
        ) { _ in
            Task { @MainActor in
                completion?()
            }
        }
    }

    public func prepareForPrint() async {
        guard isWebViewReady, let wv = webView else { return }
        await Self.prepareForPrint(in: wv)
    }

    public func restoreAfterPrint() async {
        guard isWebViewReady, let wv = webView else { return }
        await Self.restoreAfterPrint(in: wv)
    }

    public static func prepareForPrint(in webView: WKWebView) async {
        await withCheckedContinuation { cont in
            webView.evaluateJavaScript("window.__sutto && window.__sutto.prepareForPrint();") { _, _ in
                cont.resume()
            }
        }
    }

    public static func restoreAfterPrint(in webView: WKWebView) async {
        await withCheckedContinuation { cont in
            webView.evaluateJavaScript("window.__sutto && window.__sutto.restoreAfterPrint();") { _, _ in
                cont.resume()
            }
        }
    }

    public static func getMindMapBounds(in webView: WKWebView) async -> (width: Double, height: Double)? {
        await withCheckedContinuation { cont in
            webView.evaluateJavaScript("window.__sutto ? window.__sutto.getMindMapBounds() : null;") { val, err in
                guard err == nil,
                      let dict = val as? [String: Any],
                      let w = (dict["width"] as? NSNumber)?.doubleValue,
                      let h = (dict["height"] as? NSNumber)?.doubleValue,
                      w > 0, h > 0
                else {
                    cont.resume(returning: nil)
                    return
                }
                cont.resume(returning: (w, h))
            }
        }
    }

    public func syncCheckbox(blockIndex: Int, relUTF16: Int, checked: Bool) {
        guard isWebViewReady, let wv = webView else { return }
        wv.evaluateJavaScript(
            "window.__sutto && window.__sutto.syncCheckbox(\(blockIndex), \(relUTF16), \(checked ? "true" : "false"));",
            completionHandler: nil
        )
    }

    public func findInPreview(query: String, completion: @escaping @MainActor (Int, Int, Bool) -> Void) {
        guard isWebViewReady, let wv = webView else {
            completion(0, 0, false)
            return
        }
        wv.callAsyncJavaScript(
            "return window.__sutto ? window.__sutto.find(q) : { current: 0, total: 0, capped: false };",
            arguments: ["q": query],
            in: nil,
            in: .page
        ) { result in
            var cur = 0
            var total = 0
            var capped = false
            if case .success(let val) = result, let dict = val as? [String: Any] {
                cur = (dict["current"] as? NSNumber)?.intValue ?? 0
                total = (dict["total"] as? NSNumber)?.intValue ?? 0
                capped = (dict["capped"] as? NSNumber)?.boolValue ?? false
            }
            Task { @MainActor in
                completion(cur, total, capped)
            }
        }
    }

    public func stepFindInPreview(delta: Int, completion: @escaping @MainActor (Int, Int, Bool) -> Void) {
        guard isWebViewReady, let wv = webView else {
            completion(0, 0, false)
            return
        }
        wv.callAsyncJavaScript(
            "return window.__sutto ? window.__sutto.findStep(d) : { current: 0, total: 0, capped: false };",
            arguments: ["d": delta],
            in: nil,
            in: .page
        ) { result in
            var cur = 0
            var total = 0
            var capped = false
            if case .success(let val) = result, let dict = val as? [String: Any] {
                cur = (dict["current"] as? NSNumber)?.intValue ?? 0
                total = (dict["total"] as? NSNumber)?.intValue ?? 0
                capped = (dict["capped"] as? NSNumber)?.boolValue ?? false
            }
            Task { @MainActor in
                completion(cur, total, capped)
            }
        }
    }

    public func clearFindInPreview() {
        guard isWebViewReady, let wv = webView else { return }
        wv.evaluateJavaScript("window.__sutto && window.__sutto.clearFind();", completionHandler: nil)
    }

    public func fetchMetrics(completion: @escaping @MainActor ([String: Any]?) -> Void) {
        guard isWebViewReady, let wv = webView else {
            completion(nil)
            return
        }
        wv.evaluateJavaScript("window.__sutto ? window.__sutto.getMetrics() : null;") { result, _ in
            let dict = result as? [String: Any]
            Task { @MainActor in
                completion(dict)
            }
        }
    }

    private func sendPatchToWebView(_ output: PreviewRenderOutput, forceFullRefreshOverride: Bool = false) {
        guard let wv = webView else { return }
        let needsFullRefresh = forceFullRefreshOverride
            || needsMediaFullRefresh
            || output.isFullRefresh
            || lastAppliedGeneration == 0
            || output.baseGeneration != lastAppliedGeneration
            || output.settings != lastAppliedSettings
        needsMediaFullRefresh = false

        let patchToSend: BlockDiffPatch
        let mediaCandidates: [String]
        if needsFullRefresh {
            let allItems = output.rendered.blocks.map { BlockPatchItem(block: $0) }
            let hunk = BlockEditHunk(oldStart: 0, deleteCount: 0, inserted: allItems)
            patchToSend = BlockDiffPatch(hunks: allItems.isEmpty ? [] : [hunk])
            mediaCandidates = output.rendered.blocks.compactMap { $0.hasMedia ? $0.html : nil }
        } else {
            patchToSend = output.patch
            var scanned: [String] = []
            for hunk in patchToSend.hunks {
                for item in hunk.inserted where item.hasMedia {
                    scanned.append(item.html)
                }
            }
            mediaCandidates = scanned
        }

        let mediaMap = buildMediaMap(fromHTMLFragments: mediaCandidates, pruneUnusedTokens: needsFullRefresh)

        let envelope = PatchEnvelope(
            generation: output.generation,
            isFullRefresh: needsFullRefresh,
            texMathEnabled: output.settings.texMathEnabled,
            mermaidEnabled: output.settings.mermaidEnabled,
            markmapEnabled: output.settings.markmapEnabled,
            loadRemoteMediaEnabled: effectiveRemoteMediaEnabled,
            blockedMermaidHashes: mermaidWatchdog.sortedBlockedHashes,
            mediaMap: mediaMap,
            patch: patchToSend
        )

        guard let jsonData = try? JSONEncoder().encode(envelope),
              let jsonStr = String(data: jsonData, encoding: .utf8)
        else {
            return
        }

        let gen = output.generation
        let settings = output.settings
        let sentBlocks = output.rendered.blocks
        let epoch = webViewEpoch
        let scopeGen = mediaScopeGeneration
        isSendingPatch = true
        let t0 = DispatchTime.now().uptimeNanoseconds
        let js = "window.__sutto && window.__sutto.applyPatch(\(jsonStr));"
        wv.evaluateJavaScript(js) { [weak self] result, error in
            let ipcMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000.0
            let dict = result as? [String: Any]
            let skipped = (dict?["skipped"] as? Bool) ?? true
            let jsDomMs = (dict?["domMs"] as? Double) ?? ipcMs
            let succeeded = (error == nil) && !skipped
            Task { @MainActor [weak self] in
                guard let self, self.webViewEpoch == epoch else { return }
                self.isSendingPatch = false
                if succeeded && self.mediaScopeGeneration == scopeGen {
                    self.appliedBlocks = sentBlocks
                    self.lastAppliedGeneration = gen
                    self.lastAppliedSettings = settings
                    self.recentTerminationDates.removeAll()
                    self.onPatchApplied?(gen, jsDomMs)
                }
                if self.mediaScopeGeneration != scopeGen, let latest = self.latestKnownOutput {
                    self.queuedOutput = nil
                    self.sendPatchToWebView(latest, forceFullRefreshOverride: true)
                } else if let next = self.queuedOutput {
                    self.queuedOutput = nil
                    self.sendPatchToWebView(next)
                }
            }
        }
    }

    fileprivate func handleScriptMessage(_ message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame,
              let body = message.body as? [String: Any],
              let type = body["type"] as? String
        else {
            return
        }
        switch type {
        case "ready":
            isWebViewReady = true
            // Replay any zoom/theme/accent/header-inset updates that arrived while WKWebView was loading
            updateAppearance(isDark: currentThemeIsDark, accentHex: currentAccentHex)
            updateZoom(scale: currentZoomScale)
            updateHeaderInset(currentHeaderInset)
            updateColumnWidth(maxPx: currentColumnMaxPx)
            setReadOnly(currentReadOnly)
            onScrollOffsetChanged?(0)
            if let pending = queuedOutput {
                queuedOutput = nil
                sendPatchToWebView(pending)
            } else if let latest = latestKnownOutput, lastAppliedGeneration != latest.generation {
                sendPatchToWebView(latest)
            }
            if let scroll = pendingScrollTarget {
                pendingScrollTarget = nil
                scrollToTarget(scroll)
            }
            if currentPresentation == .mindmap {
                setMindMapMode(active: true, treeJSON: currentMindMapTreeJSON)
            }
        case "userScroll":
            if let idx = body["topBlockIndex"] as? Int {
                cachedTopBlockIndex = idx
                onUserManualScroll?(idx)
            }
            if let y = body["scrollY"] as? Double {
                onScrollOffsetChanged?(CGFloat(max(0, y)))
            }
        case "scrollOffset":
            if let y = body["scrollY"] as? Double {
                onScrollOffsetChanged?(CGFloat(max(0, y)))
            }
        case "mermaidStart":
            if let hash = body["hash"] as? String {
                startMermaidWatchdog(hash: hash)
            }
        case "mermaidDone":
            if let hash = body["hash"] as? String {
                mermaidWatchdog.finishRender(hash: hash)
                mermaidWatchdogTask?.cancel()
                mermaidWatchdogTask = nil
            }
        case "copyText":
            if let text = body["text"] as? String {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(text, forType: .string)
            }
        case "toggleTask":
            if let genNum = body["generation"] as? NSNumber,
               let blockIndex = body["blockIndex"] as? Int,
               let blockHash = body["blockHash"] as? String,
               let relUTF16 = body["relUTF16"] as? Int,
               let checked = body["checked"] as? Bool
            {
                onToggleTask?(genNum.uint64Value, blockIndex, blockHash, relUTF16, checked)
            }
        case "jumpToBlock":
            if let genNum = body["generation"] as? NSNumber,
               let blockIndex = body["blockIndex"] as? Int
            {
                onJumpToBlock?(genNum.uint64Value, blockIndex)
            }
        case "jumpToLine":
            if let lineStart = (body["lineStart"] as? NSNumber)?.intValue,
               let utf16Start = (body["utf16Start"] as? NSNumber)?.intValue
            {
                onJumpToLine?(lineStart, utf16Start)
            }
        case "findCountUpdated":
            if let cur = (body["current"] as? NSNumber)?.intValue,
               let total = (body["total"] as? NSNumber)?.intValue
            {
                let capped = (body["capped"] as? NSNumber)?.boolValue ?? false
                onFindCountUpdated?(cur, total, capped)
            }
        case "allowRemoteMediaOnce":
            enableRemoteMediaForCurrentDocument()
        case "openRelativeMarkdown":
            if let rawHref = body["href"] as? String,
               let resolved = MediaAttachmentPolicy.resolveAuthorizedRelativeMarkdownLink(
                   rawHref: rawHref,
                   documentDirectory: documentDirectory,
                   directoryPin: documentDirectoryPin
               )
            {
                onOpenRelativeMarkdown?(resolved)
            }
        default:
            break
        }
    }

    private func startMermaidWatchdog(hash: String) {
        let token = mermaidWatchdog.beginRender(hash: hash)
        let epoch = webViewEpoch
        let renderWaitNs = UInt64(mermaidWatchdog.renderTimeoutSeconds * 1_000_000_000)
        let probeWaitNs = UInt64(mermaidWatchdog.probeTimeoutSeconds * 1_000_000_000)

        mermaidWatchdogTask?.cancel()
        mermaidWatchdogTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: renderWaitNs)
            } catch {
                return
            }
            guard let self,
                  self.webViewEpoch == epoch,
                  self.mermaidWatchdog.isActive(hash: hash, token: token),
                  let wv = self.webView
            else {
                return
            }
            let alive = await self.probeWebContentAlive(webView: wv, timeoutNs: probeWaitNs)
            guard self.webViewEpoch == epoch,
                  self.mermaidWatchdog.isActive(hash: hash, token: token)
            else {
                return
            }
            if !alive {
                self.recoverFromHungMermaid(hash: hash)
            }
        }
    }

    private func probeWebContentAlive(webView: WKWebView, timeoutNs: UInt64) async -> Bool {
        await withCheckedContinuation { continuation in
            var resumed = false
            let finish: @MainActor (Bool) -> Void = { ok in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: ok)
            }
            let timeoutTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: timeoutNs)
                finish(false)
            }
            webView.evaluateJavaScript("1") { _, error in
                Task { @MainActor in
                    timeoutTask.cancel()
                    finish(error == nil)
                }
            }
        }
    }

    private func recoverFromHungMermaid(hash: String) {
        mermaidWatchdog.markBlocked(hash: hash)
        mermaidWatchdogRecoveryCount += 1
        onMermaidWatchdogTriggered?(hash)
        let shouldRebuild = isVisible
        let replay = latestKnownOutput
        releaseWebView()
        if shouldRebuild {
            ensureWebViewCreated(isDark: currentThemeIsDark, zoomScale: currentZoomScale)
            if let replay {
                queuedOutput = replay
            }
        }
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if let activeHash = mermaidWatchdog.activeHash, !activeHash.isEmpty {
            mermaidWatchdog.markBlocked(hash: activeHash)
            mermaidWatchdogRecoveryCount += 1
            onMermaidWatchdogTriggered?(activeHash)
        }
        let now = Date()
        recentTerminationDates = recentTerminationDates.filter {
            now.timeIntervalSince($0) <= Self.terminationWindowSeconds
        }
        recentTerminationDates.append(now)

        let shouldRebuild = isVisible && recentTerminationDates.count <= Self.maxConsecutiveTerminations
        let replay = latestKnownOutput
        releaseWebView()
        if shouldRebuild {
            ensureWebViewCreated(isDark: currentThemeIsDark, zoomScale: currentZoomScale)
            if let replay {
                queuedOutput = replay
            }
        }
    }

    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        if navigationAction.navigationType == .other,
           !isWebViewReady,
           (url.absoluteString == "\(PreviewSecurityPolicy.assetScheme)://app/" || url.absoluteString == "about:blank")
        {
            decisionHandler(.allow)
            return
        }
        if navigationAction.navigationType == .linkActivated {
            if let fragment = PreviewSecurityPolicy.extractLocalFragment(from: url) {
                scrollToFragment(fragment)
            } else if PreviewSecurityPolicy.isAllowedExternalNavigation(url) {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.cancel)
    }

    public func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url,
           PreviewSecurityPolicy.isAllowedExternalNavigation(url)
        {
            NSWorkspace.shared.open(url)
        }
        return nil
    }

    private func buildMediaMap(
        fromHTMLFragments fragments: [String],
        pruneUnusedTokens: Bool
    ) -> [String: MediaDescriptor] {
        guard !fragments.isEmpty else {
            if pruneUnusedTokens {
                tokenToMedia.removeAll()
                urlToToken.removeAll()
                tokenOrder.removeAll()
            }
            return [:]
        }

        var result: [String: MediaDescriptor] = [:]
        var referencedTokens: Set<String> = []
        let remoteEnabled = effectiveRemoteMediaEnabled

        for html in fragments {
            let hasMediaSrc = html.contains("data-media-src=\"")
            let hasLocalHref = html.contains("data-local-href=\"")
            guard hasMediaSrc || hasLocalHref else { continue }

            if hasMediaSrc {
                for raw in Self.extractAttributeValues(named: "data-media-src", in: html) {
                    if result[raw] != nil { continue }
                    if let resolved = MediaAttachmentPolicy.resolveAuthorizedLocalMedia(
                        rawSource: raw,
                        documentDirectory: documentDirectory,
                        allowedDroppedURLs: allowedDroppedMediaURLs
                    ) {
                        if let token = registerLocalMediaToken(for: resolved, protectedTokens: referencedTokens) {
                            referencedTokens.insert(token)
                            result[raw] = MediaDescriptor(
                                url: "\(PreviewSecurityPolicy.assetScheme):///doc-media/\(token)",
                                kind: resolved.kind.rawValue,
                                isRemote: false
                            )
                        }
                    } else if let (remoteURL, kind) = MediaAttachmentPolicy.isAllowedRemoteHTTPSMediaURL(raw) {
                        if remoteEnabled {
                            result[raw] = MediaDescriptor(
                                url: remoteURL.absoluteString,
                                kind: kind.rawValue,
                                isRemote: true
                            )
                        } else {
                            result[raw] = MediaDescriptor(
                                url: "",
                                kind: "blocked-remote",
                                isRemote: true
                            )
                        }
                    }
                }
            }

            if hasLocalHref {
                for raw in Self.extractAttributeValues(named: "data-local-href", in: html) {
                    if result[raw] != nil { continue }
                    if let resolved = MediaAttachmentPolicy.resolveAuthorizedLocalMedia(
                        rawSource: raw,
                        documentDirectory: documentDirectory,
                        allowedDroppedURLs: allowedDroppedMediaURLs
                    ), resolved.kind == .video {
                        if let token = registerLocalMediaToken(for: resolved, protectedTokens: referencedTokens) {
                            referencedTokens.insert(token)
                            result[raw] = MediaDescriptor(
                                url: "\(PreviewSecurityPolicy.assetScheme):///doc-media/\(token)",
                                kind: resolved.kind.rawValue,
                                isRemote: false
                            )
                        }
                    } else if MediaAttachmentPolicy.resolveAuthorizedRelativeMarkdownLink(
                        rawHref: raw,
                        documentDirectory: documentDirectory,
                        directoryPin: documentDirectoryPin
                    ) != nil {
                        result[raw] = MediaDescriptor(
                            url: raw,
                            kind: "markdown",
                            isRemote: false
                        )
                    }
                }
            }
        }

        if pruneUnusedTokens {
            let staleTokens = tokenOrder.filter { !referencedTokens.contains($0) }
            for stale in staleTokens {
                if let media = tokenToMedia.removeValue(forKey: stale) {
                    urlToToken.removeValue(forKey: media.fileURL)
                }
            }
            tokenOrder.removeAll { !referencedTokens.contains($0) }
        }

        return result
    }

    /// Mints or reuses a token without ever evicting any token already advertised in `protectedTokens`.
    /// Returns `nil` when `maxLocalMediaTokens` is exhausted by protected tokens (leaving excess items as safe placeholders).
    private func registerLocalMediaToken(
        for media: ResolvedLocalMedia,
        protectedTokens: Set<String>
    ) -> String? {
        if let existing = urlToToken[media.fileURL] {
            tokenToMedia[existing] = media
            return existing
        }
        if tokenOrder.count >= Self.maxLocalMediaTokens {
            if let evictIdx = tokenOrder.firstIndex(where: { !protectedTokens.contains($0) }) {
                let evicted = tokenOrder.remove(at: evictIdx)
                if let oldMedia = tokenToMedia.removeValue(forKey: evicted) {
                    urlToToken.removeValue(forKey: oldMedia.fileURL)
                }
            } else {
                return nil
            }
        }
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        tokenToMedia[token] = media
        urlToToken[media.fileURL] = token
        tokenOrder.append(token)
        return token
    }

    private static func extractAttributeValues(named attrName: String, in html: String) -> [String] {
        let needle = "\(attrName)=\""
        var results: [String] = []
        var searchStart = html.startIndex
        while let range = html.range(of: needle, range: searchStart..<html.endIndex) {
            let valStart = range.upperBound
            guard let endQuote = html[valStart...].firstIndex(of: "\"") else { break }
            let rawAttr = String(html[valStart..<endQuote])
            if !rawAttr.isEmpty {
                results.append(unescapeHTMLAttribute(rawAttr))
            }
            searchStart = html.index(after: endQuote)
        }
        return results
    }

    private static func unescapeHTMLAttribute(_ value: String) -> String {
        guard value.contains("&") else { return value }
        return value
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    public static func hasBundledExtensionsDirectory() -> Bool {
        resolveBundledExtensionsDirectory() != nil
    }

    private static func resolveBundledExtensionsDirectory() -> URL? {
        guard let res = Bundle.main.resourceURL?.appendingPathComponent("Extensions", isDirectory: true),
              FileManager.default.fileExists(atPath: res.path)
        else {
            return nil
        }
        return res
    }
}
