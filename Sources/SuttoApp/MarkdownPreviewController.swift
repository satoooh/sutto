import AppKit
import SuttoCore
import WebKit

private final class SuttoAssetSchemeHandler: NSObject, WKURLSchemeHandler {
    private let extensionsRootURL: URL?

    init(extensionsRootURL: URL?) {
        self.extensionsRootURL = extensionsRootURL?.resolvingSymlinksInPath().standardizedFileURL
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              url.scheme == PreviewSecurityPolicy.assetScheme,
              (url.host ?? "").isEmpty
        else {
            urlSchemeTask.didFailWithError(NSError(domain: NSURLErrorDomain, code: NSURLErrorNoPermissionsToReadFile))
            return
        }

        let path = url.path
        guard PreviewSecurityPolicy.isAllowedAssetPath(path),
              let root = extensionsRootURL
        else {
            urlSchemeTask.didFailWithError(NSError(domain: NSURLErrorDomain, code: NSURLErrorNoPermissionsToReadFile))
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
            urlSchemeTask.didFailWithError(NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist))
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
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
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

private struct PatchEnvelope: Encodable {
    let generation: UInt64
    let isFullRefresh: Bool
    let texMathEnabled: Bool
    let mermaidEnabled: Bool
    let patch: BlockDiffPatch
}

@MainActor
public final class MarkdownPreviewController: NSObject, WKNavigationDelegate, WKUIDelegate, EvictablePreviewOwner {
    public let previewDocumentID: UUID
    public let containerView: NSView

    public var onUserManualScroll: ((Int) -> Void)?
    public var onPatchApplied: ((UInt64, Double) -> Void)?

    public private(set) var webView: WKWebView?
    public private(set) var renderedBlocks: [RenderedBlock] = []
    public private(set) var lastAppliedGeneration: UInt64 = 0
    public private(set) var lastAppliedSettings: ExtensionSettings?
    public private(set) var isWebViewReady = false
    public private(set) var nativeShellLoadCount: Int = 0

    private var webViewEpoch: UInt64 = 0
    private var isSendingPatch = false
    private var queuedOutput: PreviewRenderOutput?
    private var latestKnownOutput: PreviewRenderOutput?
    private var pendingScrollTarget: ScrollTarget?
    private var currentZoomScale: Double = 1.0
    private var currentThemeIsDark: Bool = false
    private var currentSettings: ExtensionSettings = .defaults
    private var cachedTopBlockIndex: Int = 0
    private var isMarkedHidden = false
    private var isVisible = false

    public init(documentID: UUID) {
        self.previewDocumentID = documentID
        self.containerView = NSView(frame: .zero)
        self.containerView.autoresizingMask = [.width, .height]
        super.init()
        WebViewPoolManager.shared.register(self)
    }

    public func cleanupOnClose() {
        isVisible = false
        releaseWebView()
        WebViewPoolManager.shared.unregister(previewDocumentID)
    }

    public func ensureWebViewCreated(isDark: Bool, zoomScale: Double) {
        currentThemeIsDark = isDark
        currentZoomScale = zoomScale
        isVisible = true
        isMarkedHidden = false
        WebViewPoolManager.shared.markVisible(previewDocumentID)

        if webView != nil {
            updateAppearance(isDark: isDark)
            updateZoom(scale: zoomScale)
            return
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let extensionsURL = Self.resolveBundledExtensionsDirectory()
        let schemeHandler = SuttoAssetSchemeHandler(extensionsRootURL: extensionsURL)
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
        self.lastAppliedGeneration = 0
        self.lastAppliedSettings = nil
        self.nativeShellLoadCount += 1

        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let shellHTML = PreviewShellHTML.makeShell(nonce: nonce, isDark: isDark, zoomScale: zoomScale)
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
        lastAppliedGeneration = 0
        lastAppliedSettings = nil
        isMarkedHidden = false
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

    public var lastKnownTopBlockIndex: Int {
        cachedTopBlockIndex
    }

    public func updateAppearance(isDark: Bool) {
        currentThemeIsDark = isDark
        guard isWebViewReady, let wv = webView else { return }
        let theme = isDark ? "dark" : "light"
        let mmd = currentSettings.mermaidEnabled ? "true" : "false"
        wv.evaluateJavaScript("window.__sutto && window.__sutto.setTheme('\(theme)', { mermaidEnabled: \(mmd) });", completionHandler: nil)
    }

    public func updateZoom(scale: Double) {
        currentZoomScale = scale
        guard isWebViewReady, let wv = webView else { return }
        wv.evaluateJavaScript(String(format: "window.__sutto && window.__sutto.setZoom(%.4f);", scale), completionHandler: nil)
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

    private func sendPatchToWebView(_ output: PreviewRenderOutput) {
        guard let wv = webView else { return }
        let needsFullRefresh = output.isFullRefresh
            || lastAppliedGeneration == 0
            || output.baseGeneration != lastAppliedGeneration
            || output.settings != lastAppliedSettings

        let patchToSend: BlockDiffPatch
        if needsFullRefresh {
            let allItems = output.rendered.blocks.map { BlockPatchItem(block: $0) }
            let hunk = BlockEditHunk(oldStart: 0, deleteCount: 0, inserted: allItems)
            patchToSend = BlockDiffPatch(hunks: allItems.isEmpty ? [] : [hunk])
        } else {
            patchToSend = output.patch
        }

        let envelope = PatchEnvelope(
            generation: output.generation,
            isFullRefresh: needsFullRefresh,
            texMathEnabled: output.settings.texMathEnabled,
            mermaidEnabled: output.settings.mermaidEnabled,
            patch: patchToSend
        )

        guard let jsonData = try? JSONEncoder().encode(envelope),
              let jsonStr = String(data: jsonData, encoding: .utf8)
        else {
            return
        }

        let gen = output.generation
        let settings = output.settings
        let epoch = webViewEpoch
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
                if succeeded {
                    self.lastAppliedGeneration = gen
                    self.lastAppliedSettings = settings
                    self.onPatchApplied?(gen, jsDomMs)
                }
                if let next = self.queuedOutput {
                    self.queuedOutput = nil
                    self.sendPatchToWebView(next)
                }
            }
        }
    }

    fileprivate func handleScriptMessage(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String
        else {
            return
        }
        switch type {
        case "ready":
            isWebViewReady = true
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
        case "userScroll":
            if let idx = body["topBlockIndex"] as? Int {
                cachedTopBlockIndex = idx
                onUserManualScroll?(idx)
            }
        default:
            break
        }
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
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
            if PreviewSecurityPolicy.isAllowedExternalNavigation(url) {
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
