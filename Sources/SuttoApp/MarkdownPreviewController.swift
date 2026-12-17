import AppKit
import SuttoCore
import WebKit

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
    let markmapEnabled: Bool
    let loadRemoteMediaEnabled: Bool
    let blockedMermaidHashes: [String]
    let mediaMap: [String: MediaDescriptor]
    let patch: BlockDiffPatch
}

@MainActor
public final class MarkdownPreviewController: NSObject, WKNavigationDelegate, WKUIDelegate, EvictablePreviewOwner {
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

    private let tokenStore = LocalMediaTokenStore()
    public var documentDirectory: URL? { tokenStore.documentDirectory }
    public var allowedDroppedMediaURLs: Set<URL> { tokenStore.allowedDroppedMediaURLs }
    public private(set) var loadRemoteMediaEnabled: Bool = AppPreferencesStore().load().loadRemoteMediaEnabled
    public private(set) var allowRemoteMediaForCurrentDocument: Bool = false
    public var effectiveRemoteMediaEnabled: Bool {
        loadRemoteMediaEnabled || allowRemoteMediaForCurrentDocument
    }
    private var needsMediaFullRefresh = false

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
        let prevEffectiveRemote = effectiveRemoteMediaEnabled
        let prevGlobalRemote = self.loadRemoteMediaEnabled
        let (dirChanged, localScopeChanged) = tokenStore.updateScope(
            documentDirectory: documentDirectory,
            allowedDroppedURLs: allowedDroppedURLs
        )

        if dirChanged {
            allowRemoteMediaForCurrentDocument = false
        }
        // Explicitly turning off global remote media also revokes any active per-document grant
        if prevGlobalRemote && !loadRemoteMediaEnabled {
            allowRemoteMediaForCurrentDocument = false
        }
        self.loadRemoteMediaEnabled = loadRemoteMediaEnabled
        let remoteChanged = (prevEffectiveRemote != effectiveRemoteMediaEnabled)

        if localScopeChanged {
            needsMediaFullRefresh = true
        }

        if remoteChanged, webView != nil {
            rebuildWebViewIfVisible(shouldRebuild: isVisible)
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

    private func enableRemoteMediaForCurrentDocument() {
        guard !allowRemoteMediaForCurrentDocument else { return }
        allowRemoteMediaForCurrentDocument = true
        rebuildWebViewIfVisible(shouldRebuild: isVisible, preserveScrollBlock: cachedTopBlockIndex)
    }

    private func rebuildWebViewIfVisible(shouldRebuild: Bool, preserveScrollBlock: Int? = nil) {
        let replay = latestKnownOutput
        releaseWebView()
        guard shouldRebuild else { return }
        if let block = preserveScrollBlock, block > 0 {
            pendingScrollTarget = ScrollTarget(blockIndex: block, fractionWithinBlock: 0)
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

    public func cleanupOnClose() {
        isVisible = false
        allowRemoteMediaForCurrentDocument = false
        tokenStore.clearPin()
        releaseWebView()
        WebViewPoolManager.shared.unregister(previewDocumentID)
    }

    private func resolvedAccentHex(_ accentHex: String?, isDark: Bool) -> String {
        if let accentHex { return accentHex }
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua) ?? NSApp.effectiveAppearance
        return SuttoTheme.accentHexCSS(for: appearance)
    }

    public func ensureWebViewCreated(isDark: Bool, zoomScale: Double, accentHex: String? = nil, headerInset: CGFloat? = nil) {
        currentThemeIsDark = isDark
        currentZoomScale = zoomScale
        currentAccentHex = resolvedAccentHex(accentHex, isDark: isDark)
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
        let schemeHandler = SuttoAssetSchemeHandler(extensionsRootURL: extensionsURL) { [weak self] token in
            self?.tokenStore.resolve(token: token)
        }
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
        let shellHTML = PreviewShellHTML.makeShell(
            nonce: nonce,
            isDark: isDark,
            zoomScale: zoomScale,
            accentHex: currentAccentHex,
            headerInsetPx: Int(currentHeaderInset.rounded()),
            languageCode: lang,
            labels: .localized(),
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
        tokenStore.clearAll()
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

    public func updateAppearance(isDark: Bool, accentHex: String? = nil) {
        currentThemeIsDark = isDark
        currentAccentHex = resolvedAccentHex(accentHex, isDark: isDark)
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

    public static func prepareForPrint(in webView: WKWebView) async {
        _ = try? await webView.evaluateJavaScript("window.__sutto && window.__sutto.prepareForPrint();")
    }

    public static func restoreAfterPrint(in webView: WKWebView) async {
        _ = try? await webView.evaluateJavaScript("window.__sutto && window.__sutto.restoreAfterPrint();")
    }

    public static func getMindMapBounds(in webView: WKWebView) async -> (width: Double, height: Double)? {
        guard let dict = (try? await webView.evaluateJavaScript("window.__sutto ? window.__sutto.getMindMapBounds() : null;")) as? [String: Any],
              let w = (dict["width"] as? NSNumber)?.doubleValue,
              let h = (dict["height"] as? NSNumber)?.doubleValue,
              w > 0, h > 0
        else {
            return nil
        }
        return (w, h)
    }

    public func syncCheckbox(blockIndex: Int, relUTF16: Int, checked: Bool) {
        guard isWebViewReady, let wv = webView else { return }
        wv.evaluateJavaScript(
            "window.__sutto && window.__sutto.syncCheckbox(\(blockIndex), \(relUTF16), \(checked ? "true" : "false"));",
            completionHandler: nil
        )
    }

    public func findInPreview(query: String, completion: @escaping @MainActor (Int, Int, Bool) -> Void) {
        runFindJS(
            "return window.__sutto ? window.__sutto.find(q) : { current: 0, total: 0, capped: false };",
            arguments: ["q": query],
            completion: completion
        )
    }

    public func stepFindInPreview(delta: Int, completion: @escaping @MainActor (Int, Int, Bool) -> Void) {
        runFindJS(
            "return window.__sutto ? window.__sutto.findStep(d) : { current: 0, total: 0, capped: false };",
            arguments: ["d": delta],
            completion: completion
        )
    }

    private func runFindJS(
        _ body: String,
        arguments: [String: Any],
        completion: @escaping @MainActor (Int, Int, Bool) -> Void
    ) {
        guard isWebViewReady, let wv = webView else {
            completion(0, 0, false)
            return
        }
        wv.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) { result in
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

        let mediaMap = tokenStore.buildMediaMap(
            fromHTMLFragments: mediaCandidates,
            remoteEnabled: effectiveRemoteMediaEnabled,
            pruneUnusedTokens: needsFullRefresh
        )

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
        let scopeGen = tokenStore.scopeGeneration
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
                if succeeded && self.tokenStore.scopeGeneration == scopeGen {
                    self.appliedBlocks = sentBlocks
                    self.lastAppliedGeneration = gen
                    self.lastAppliedSettings = settings
                    self.recentTerminationDates.removeAll()
                    self.onPatchApplied?(gen, jsDomMs)
                }
                if self.tokenStore.scopeGeneration != scopeGen, let latest = self.latestKnownOutput {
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
               let resolved = tokenStore.resolveRelativeMarkdownLink(rawHref: rawHref)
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
        rebuildWebViewIfVisible(shouldRebuild: isVisible)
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
        rebuildWebViewIfVisible(shouldRebuild: shouldRebuild)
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
