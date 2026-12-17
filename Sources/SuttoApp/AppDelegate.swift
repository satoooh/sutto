import AppKit
import Darwin
import SuttoCore
import UniformTypeIdentifiers

@MainActor
public final class SuttoDocumentController: NSDocumentController {
    public override var defaultType: String? {
        "net.daringfireball.markdown"
    }

    public override func documentClass(forType typeName: String) -> AnyClass? {
        SuttoDocument.self
    }

    public override func typeForContents(of url: URL) throws -> String {
        switch DocumentFileFormat.detect(from: url) {
        case .markdown, .untitled:
            return "net.daringfireball.markdown"
        case .plainText:
            return UTType.plainText.identifier
        }
    }

    public override func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        let mdType = UTType(filenameExtension: "md") ?? .plainText
        let markdownType = UTType(filenameExtension: "markdown") ?? .plainText
        panel.allowedContentTypes = [mdType, markdownType, .plainText, .utf8PlainText, .text]

        if panel.runModal() == .OK {
            for url in panel.urls {
                openDocument(withContentsOf: url, display: true) { _, _, error in
                    if let error {
                        Task { @MainActor in
                            NSApp.presentError(error)
                        }
                    }
                }
            }
        }
    }
}

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    public static let extensionSettingsDidChangeNotification = Notification.Name("SuttoExtensionSettingsDidChange")
    public static let appPreferencesDidChangeNotification = Notification.Name("SuttoAppPreferencesDidChange")

    private var hasRestoredRecoveryDrafts = false
    private let benchLaunchMode: Bool
    private let benchMemoryMode: Bool
    private let benchPreviewMode: Bool
    private let benchExtensionsMode: Bool
    private let benchToggle50Mode: Bool
    private let benchTypingMode: Bool
    private let benchE2EGUIMode: Bool
    private let captureScreenshotsDir: String?
    private let processStartTimeNs: UInt64
    private let settingsStore = ExtensionSettingsStore()
    private let preferencesStore = AppPreferencesStore()
    private let updater: SuttoUpdater
    private let observerBag = ObserverBag()
    private var settingsWindowController: SuttoSettingsWindowController?
    var settingsWindowControllerForTesting: SuttoSettingsWindowController? { settingsWindowController }

    public init(
        benchLaunchMode: Bool,
        benchMemoryMode: Bool,
        benchPreviewMode: Bool,
        benchExtensionsMode: Bool,
        benchToggle50Mode: Bool,
        benchTypingMode: Bool = false,
        benchE2EGUIMode: Bool = false,
        captureScreenshotsDir: String? = nil,
        processStartTimeNs: UInt64
    ) {
        self.benchLaunchMode = benchLaunchMode
        self.benchMemoryMode = benchMemoryMode
        self.benchPreviewMode = benchPreviewMode
        self.benchExtensionsMode = benchExtensionsMode
        self.benchToggle50Mode = benchToggle50Mode
        self.benchTypingMode = benchTypingMode
        self.benchE2EGUIMode = benchE2EGUIMode
        self.captureScreenshotsDir = captureScreenshotsDir
        self.processStartTimeNs = processStartTimeNs
        let isAutomated = benchLaunchMode || benchMemoryMode || benchPreviewMode
            || benchExtensionsMode || benchToggle50Mode || benchTypingMode
            || benchE2EGUIMode || (captureScreenshotsDir != nil)
        self.updater = SuttoUpdater(isAutomatedBenchMode: isAutomated)
        super.init()
    }

    public func applicationWillFinishLaunching(_ notification: Notification) {
        applyAppearancePreference()
        observerBag.addObserver(forName: Self.appPreferencesDidChangeNotification) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyAppearancePreference()
            }
        }
        buildMainMenu()
    }

    public func applyAppearancePreference() {
        switch preferencesStore.load().appearance {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        restoreRecoveryDraftsIfNeeded()

        if NSDocumentController.shared.documents.isEmpty {
            do {
                _ = try NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
            } catch {
                fputs("SUTTO_OPEN_UNTITLED_ERROR: \(error)\n", stderr)
            }
        }

        if benchLaunchMode {
            DispatchQueue.main.async { [processStartTimeNs] in
                let docs = NSDocumentController.shared.documents
                let wc = docs.first?.windowControllers.first as? SuttoWindowController
                let window = wc?.window ?? NSApp.keyWindow ?? NSApp.windows.first
                window?.displayIfNeeded()
                let readyNs = DispatchTime.now().uptimeNanoseconds
                let inProcessMs = Double(readyNs - processStartTimeNs) / 1_000_000.0
                let firstResp = window?.firstResponder
                let tv = wc?.textView
                let isTK2 = tv?.isUsingTextKit2 ?? false
                let isFocused = (firstResp is SuttoTextView)
                let hasWebView = wc?.markdownPreview.webView != nil
                print(String(format: "SUTTO_LAUNCH_READY in_process_ms=%.3f docs=%d textkit2=%@ focused=%@ webview=%@",
                             inProcessMs,
                             docs.count,
                             isTK2 ? "true" : "false",
                             isFocused ? "true" : "false",
                             hasWebView ? "true" : "false"))
                fflush(stdout)
                NSApp.terminate(nil)
            }
        } else if benchPreviewMode {
            runPreviewEndToEndBenchmark()
        } else if benchExtensionsMode {
            runExtensionsLiveVerification()
        } else if benchToggle50Mode {
            runToggle50AndIdleCPUBenchmark()
        } else if benchTypingMode {
            if let doc = NSDocumentController.shared.documents.first as? SuttoDocument,
               let wc = doc.windowControllers.first as? SuttoWindowController
            {
                BenchAndCaptureRunner.runTypingLatencyBenchmark(windowController: wc)
            } else {
                exit(1)
            }
        } else if benchE2EGUIMode {
            if let doc = NSDocumentController.shared.documents.first as? SuttoDocument,
               let wc = doc.windowControllers.first as? SuttoWindowController
            {
                BenchAndCaptureRunner.runGUIEndToEndVerification(document: doc, windowController: wc)
            } else {
                exit(1)
            }
        } else if let outDir = captureScreenshotsDir {
            if let doc = NSDocumentController.shared.documents.first as? SuttoDocument,
               let wc = doc.windowControllers.first as? SuttoWindowController
            {
                BenchAndCaptureRunner.runScreenshotCapture(outputDirectory: outDir, document: doc, windowController: wc)
            } else {
                exit(1)
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
            if benchMemoryMode {
                DispatchQueue.main.asyncAfter(deadline: .now() + 10.0) {
                    let footprintBytes = Self.currentPhysicalFootprintBytes()
                    let mib = Double(footprintBytes) / (1024.0 * 1024.0)
                    print(String(format: "SUTTO_MEMORY_FOOTPRINT bytes=%llu mib=%.2f", footprintBytes, mib))
                    fflush(stdout)
                    exit(0)
                }
            } else {
                updater.startDeferredIfConfigured()
            }
        }
    }

    public func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        true
    }

    public func applicationWillResignActive(_ notification: Notification) {
        flushAllRecoveryDrafts()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        clearAllRecoveryDraftsOnNormalQuit()
    }

    public func application(_ sender: NSApplication, openFiles filenames: [String]) {
        for filename in filenames {
            let url = URL(fileURLWithPath: filename)
            if let stagedData = CLIInstaller.consumeAuthorizedStdinStagingFile(at: url) {
                openUntitledFromStagedStdin(data: stagedData)
                continue
            }
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error {
                    Task { @MainActor in
                        NSApp.presentError(error)
                    }
                }
            }
        }
        sender.reply(toOpenOrPrint: .success)
    }

    private func openUntitledFromStagedStdin(data: Data) {
        if data.contains(0) {
            NSApp.activate(ignoringOtherApps: true)
            let err = NSError(
                domain: "io.github.satoooh.Sutto.Stdin",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey: L10n.tr(
                        "error.stdin.binary",
                        fallback: "Piped input contains binary (NUL) bytes. Sutto opens UTF-8 plain text only."
                    )
                ]
            )
            NSApp.presentError(err)
            return
        }
        let decoded: DecodedDocument
        do {
            decoded = try DocumentCodec.decode(data)
        } catch let codecError as DocumentCodecError {
            NSApp.activate(ignoringOtherApps: true)
            let localizedMsg: String
            switch codecError {
            case .invalidUTF8(let offset):
                localizedMsg = L10n.format(
                    "error.stdin.invalidUTF8",
                    fallback: "Piped input is not valid UTF-8 (invalid byte sequence at offset %d).",
                    offset
                )
            }
            let err = NSError(
                domain: "io.github.satoooh.Sutto.Stdin",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: localizedMsg]
            )
            NSApp.presentError(err)
            return
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.presentError(error)
            return
        }
        do {
            // Reuse a lone pristine blank document if one was just created on launch
            let existingDocs = NSDocumentController.shared.documents
            let targetDoc: SuttoDocument?
            if existingDocs.count == 1,
               let first = existingDocs.first as? SuttoDocument,
               first.fileURL == nil,
               !first.isDocumentEdited,
               first.currentText.isEmpty
            {
                targetDoc = first
            } else {
                targetDoc = try NSDocumentController.shared.openUntitledDocumentAndDisplay(true) as? SuttoDocument
            }

            if let doc = targetDoc,
               let wc = doc.windowControllers.first as? SuttoWindowController
            {
                doc.applyStagedMetadata(decoded.metadata)
                wc.loadInitialText(decoded.text)
                if !decoded.text.isEmpty {
                    doc.updateChangeCount(.changeDone)
                    doc.scheduleInitialRecoveryDraftForStagedInput()
                }
                wc.window?.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        } catch {
            fputs("SUTTO_STDIN_OPEN_ERROR: \(error)\n", stderr)
            NSApp.presentError(error)
        }
    }

    @objc public func openSettings(_ sender: Any?) {
        if settingsWindowController == nil {
            settingsWindowController = SuttoSettingsWindowController(
                preferencesStore: preferencesStore,
                extensionStore: settingsStore,
                updater: updater
            )
        }
        settingsWindowController?.showSettings()
    }

    @objc private func checkForUpdates(_ sender: Any?) {
        updater.checkForUpdates(sender)
    }

    @objc private func toggleAutomaticUpdateChecks(_ sender: Any?) {
        updater.automaticallyChecksForUpdates.toggle()
    }

    @objc private func toggleGitHubAlertsExtension(_ sender: Any?) {
        var s = settingsStore.load()
        s.githubAlertsEnabled.toggle()
        settingsStore.save(s)
        NotificationCenter.default.post(name: Self.extensionSettingsDidChangeNotification, object: nil)
    }

    @objc private func toggleTeXMathExtension(_ sender: Any?) {
        var s = settingsStore.load()
        s.texMathEnabled.toggle()
        settingsStore.save(s)
        NotificationCenter.default.post(name: Self.extensionSettingsDidChangeNotification, object: nil)
    }

    @objc private func toggleMermaidExtension(_ sender: Any?) {
        var s = settingsStore.load()
        s.mermaidEnabled.toggle()
        settingsStore.save(s)
        NotificationCenter.default.post(name: Self.extensionSettingsDidChangeNotification, object: nil)
    }

    @objc private func toggleMarkmapExtension(_ sender: Any?) {
        var s = settingsStore.load()
        s.markmapEnabled.toggle()
        settingsStore.save(s)
        NotificationCenter.default.post(name: Self.extensionSettingsDidChangeNotification, object: nil)
    }

    @objc private func openSampleDocument(_ sender: Any?) {
        let doc = SuttoDocument()
        NSDocumentController.shared.addDocument(doc)
        doc.makeWindowControllers()
        doc.showWindows()
        let sample = L10n.tr(
            "help.sampleDocument.body",
            fallback: """
            # Sutto Sample

            Press `⌘R` to read this document, or `⇧⌘R` for split view.

            ## Try These Shortcuts

            - `⌘R` — Toggle Edit and Preview
            - `⇧⌘R` — Toggle Split View
            - `⇧⌘O` — Jump to Heading
            - `⌘L` — Go to Line
            - `⇧⌘I` — Document Statistics

            ## Checklist

            - [x] Opens directly to a blank page
            - [ ] Click this box in Preview to toggle the Markdown source

            ## Code

            ```swift
            struct Note {
                let title: String
                let body: String
            }
            ```

            | Format | Shortcut |
            | --- | --- |
            | Bold | `⌘B` |
            | Italic | `⌘I` |
            | Inline Code | `⌘E` |
            | Link | `⌘K` |

            > Enable **GitHub Alerts**, **TeX Math**, or **Mermaid** in `Settings…` (`⌘,`) → Preview.
            """
        )
        if let wc = doc.windowControllers.first as? SuttoWindowController {
            wc.loadInitialText(sample + "\n")
        }
        doc.updateChangeCount(.changeCleared)
    }

    @objc private func showQuickLookSetupGuide(_ sender: Any?) {
        let isSequoiaOrNewer = ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)
        )
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.tr("help.quickLook.title", fallback: "Enable Markdown Quick Look in Finder")
        if isSequoiaOrNewer {
            alert.informativeText = L10n.tr(
                "help.quickLook.info",
                fallback: "macOS keeps newly installed Quick Look extensions off until you enable them.\n\n1. Open System Settings → General → Login Items & Extensions.\n2. Click the info button (i) next to Quick Look.\n3. Turn on Sutto.\n\nThen select any .md file in Finder and press Space."
            )
        } else {
            alert.informativeText = L10n.tr(
                "help.quickLook.infoSonoma",
                fallback: "macOS keeps newly installed Quick Look extensions off until you enable them.\n\n1. Open System Settings → Privacy & Security → Extensions → Quick Look.\n2. Turn on Sutto.\n\nThen select any .md file in Finder and press Space."
            )
        }
        alert.addButton(withTitle: L10n.tr("help.quickLook.openSettings", fallback: "Open System Settings"))
        alert.addButton(withTitle: L10n.tr("help.quickLook.ok", fallback: "OK"))
        if alert.runModal() == .alertFirstButtonReturn {
            let settingsURLString = isSequoiaOrNewer
                ? "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
                : "x-apple.systempreferences:com.apple.ExtensionsPreferences"
            if let url = URL(string: settingsURLString) {
                NSWorkspace.shared.open(url)
            }
        }
    }

    @objc private func copyDiagnosticInfo(_ sender: Any?) {
        let report = Self.buildDiagnosticSummary(
            preferences: preferencesStore.load(),
            extensions: settingsStore.load(),
            updaterConfigured: updater.isConfigured
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        let targetWC = (NSApp.keyWindow?.windowController as? SuttoWindowController)
            ?? (NSApp.mainWindow?.windowController as? SuttoWindowController)
        targetWC?.showStatusNotice(L10n.tr("status.copiedDiagnostics", fallback: "Copied Diagnostic Info"), durationSeconds: 1.8)
    }

    public static func buildDiagnosticSummary(
        preferences: AppPreferences,
        extensions: ExtensionSettings,
        updaterConfigured: Bool
    ) -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        #if arch(arm64)
        let arch = "arm64"
        #elseif arch(x86_64)
        let arch = "x86_64"
        #else
        let arch = "unknown"
        #endif
        let qlPresent = Bundle.main.builtInPlugInsURL.map {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("SuttoQuickLook.appex").path)
        } ?? false
        let cliInstalled: Bool
        switch CLIInstaller.currentStatus() {
        case .installed: cliInstalled = true
        case .notInstalled: cliInstalled = false
        }

        return [
            "Sutto: \(version) (\(build))",
            "macOS: \(osVersion)",
            "Architecture: \(arch)",
            "Appearance: \(preferences.appearance.rawValue)",
            "Autosave: \(preferences.autosaveEnabled)",
            "Remote Media: \(preferences.loadRemoteMediaEnabled)",
            "Syntax Highlight: \(preferences.syntaxHighlightingEnabled)",
            "Auto Reload: \(preferences.autoReloadCleanFilesEnabled)",
            "Extensions: alerts=\(extensions.githubAlertsEnabled) math=\(extensions.texMathEnabled) mermaid=\(extensions.mermaidEnabled) markmap=\(extensions.markmapEnabled)",
            "Updates Configured: \(updaterConfigured)",
            "Quick Look Bundled: \(qlPresent)",
            "CLI Installed: \(cliInstalled)"
        ].joined(separator: "\n")
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(checkForUpdates(_:)):
            return updater.canCheckForUpdates
        case #selector(toggleAutomaticUpdateChecks(_:)):
            menuItem.state = updater.automaticallyChecksForUpdates ? .on : .off
            return updater.isConfigured && updater.isReady
        case #selector(toggleGitHubAlertsExtension(_:)):
            menuItem.state = settingsStore.load().githubAlertsEnabled ? .on : .off
        case #selector(toggleTeXMathExtension(_:)):
            menuItem.state = settingsStore.load().texMathEnabled ? .on : .off
        case #selector(toggleMermaidExtension(_:)):
            menuItem.state = settingsStore.load().mermaidEnabled ? .on : .off
        case #selector(toggleMarkmapExtension(_:)):
            menuItem.state = settingsStore.load().markmapEnabled ? .on : .off
        default:
            break
        }
        return true
    }

    private func restoreRecoveryDraftsIfNeeded() {
        let isAutomatedMode = benchLaunchMode || benchMemoryMode || benchPreviewMode
            || benchExtensionsMode || benchToggle50Mode || benchTypingMode
            || benchE2EGUIMode || (captureScreenshotsDir != nil)
        guard !hasRestoredRecoveryDrafts, !isAutomatedMode else { return }
        hasRestoredRecoveryDrafts = true

        let store = RecoveryDraftStore(directoryURL: RecoveryDraftStore.defaultDirectoryURL())
        let drafts = store.loadAllDrafts()
        for draft in drafts {
            if let path = draft.originalFilePath {
                let url = URL(fileURLWithPath: path)
                if NSDocumentController.shared.document(for: url) != nil {
                    continue
                }
            }
            let doc = SuttoDocument(recoveryDraft: draft, store: store)
            NSDocumentController.shared.addDocument(doc)
            doc.makeWindowControllers()
            doc.showWindows()
        }
    }

    private func flushAllRecoveryDrafts() {
        for document in NSDocumentController.shared.documents {
            if let suttoDoc = document as? SuttoDocument {
                suttoDoc.persistRecoveryDraftIfNeeded(synchronous: true)
            }
        }
    }

    private func clearAllRecoveryDraftsOnNormalQuit() {
        for document in NSDocumentController.shared.documents {
            if let suttoDoc = document as? SuttoDocument {
                suttoDoc.clearRecoveryDraft(synchronous: true)
            }
        }
    }

    private func runPreviewEndToEndBenchmark() {
        guard let doc = NSDocumentController.shared.documents.first as? SuttoDocument,
              let wc = doc.windowControllers.first as? SuttoWindowController
        else {
            fputs("SUTTO_BENCH_PREVIEW_ERROR no document\n", stderr)
            NSApp.terminate(nil)
            return
        }

        let sampleUnit = """
        ## 日本語プレビュー性能測定

        スッと開いてすぐ書ける。**強調**と*斜体*と~~取り消し線~~と`code()`と[リンク](https://example.com)と![代替](img/sample.png)。

        - 項目1
        - [x] タスク完了
        - [ ] 未完了タスク

        > 引用文の段落です。

        | 項目 | 値 |
        | --- | ---: |
        | 速度 | 高速 |

        ```swift
        let answer = 42
        ```

        """
        var text = "# Sutto 100 KiB Benchmark\n\nIntro paragraph for single-block DOM patch test.\n\n"
        while text.utf8.count < 102_400 {
            text.append(sampleUnit)
        }
        wc.loadInitialText(text)
        let bytesCount = text.utf8.count
        let firstPreviewStart = DispatchTime.now().uptimeNanoseconds

        var phase = 0
        var firstPreviewMs = 0.0
        var splitUpdateStart: UInt64 = 0
        var splitUpdateMs = 0.0
        var patchDomMs = 0.0

        wc.markdownPreview.onPatchApplied = { [weak wc] _, domMs in
            guard let wc else { return }
            if phase == 0 {
                firstPreviewMs = Double(DispatchTime.now().uptimeNanoseconds - firstPreviewStart) / 1_000_000.0
                phase = 1
                wc.toggleSplitView(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    splitUpdateStart = DispatchTime.now().uptimeNanoseconds
                    wc.textView.insertText("SUTTO_PATCH_MARKER ", replacementRange: NSRange(location: 28, length: 0))
                }
            } else if phase == 1 {
                splitUpdateMs = Double(DispatchTime.now().uptimeNanoseconds - splitUpdateStart) / 1_000_000.0
                patchDomMs = domMs
                phase = 2
                wc.markdownPreview.fetchMetrics { metrics in
                    let nativeShellLoads = wc.markdownPreview.nativeShellLoadCount
                    let patchCount = metrics?["patchCount"] as? Int ?? -1
                    let blockCount = metrics?["blockCount"] as? Int ?? -1
                    let loadedExts = (metrics?["loadedExtensions"] as? [String])?.count ?? -1
                    let firstText = metrics?["firstText"] as? String ?? ""
                    let secondText = metrics?["secondText"] as? String ?? ""
                    let markerPresent = firstText.contains("SUTTO_PATCH_MARKER") || secondText.contains("SUTTO_PATCH_MARKER")
                    let appMemMiB = Double(Self.currentPhysicalFootprintBytes()) / (1024.0 * 1024.0)
                    let isTK2 = wc.textView.isUsingTextKit2
                    print(String(format: "SUTTO_PREVIEW_BENCH bytes=%d first_preview_ms=%.2f split_update_ms=%.2f dom_patch_ms=%.2f shell_loads=%d patches=%d blocks=%d loaded_exts=%d marker=%@ app_mib=%.2f textkit2=%@",
                                 bytesCount, firstPreviewMs, splitUpdateMs, patchDomMs,
                                 nativeShellLoads, patchCount, blockCount, loadedExts,
                                 markerPresent ? "true" : "false",
                                 appMemMiB,
                                 isTK2 ? "true" : "false"))
                    fflush(stdout)
                    if CommandLine.arguments.contains("--hold") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
                            let settledMiB = Double(Self.currentPhysicalFootprintBytes()) / (1024.0 * 1024.0)
                            print(String(format: "SUTTO_PREVIEW_SETTLED app_mib=%.2f", settledMiB))
                            fflush(stdout)
                            exit(0)
                        }
                    } else if let holdArg = CommandLine.arguments.first(where: { $0.hasPrefix("--hold-seconds=") }),
                              let secs = Double(holdArg.dropFirst("--hold-seconds=".count)),
                              secs > 0
                    {
                        DispatchQueue.main.asyncAfter(deadline: .now() + secs) {
                            exit(0)
                        }
                    } else {
                        exit(0)
                    }
                }
            }
        }

        wc.togglePreview(nil)
    }

    private func runExtensionsLiveVerification() {
        guard let doc = NSDocumentController.shared.documents.first as? SuttoDocument,
              let wc = doc.windowControllers.first as? SuttoWindowController
        else {
            fputs("SUTTO_EXT_ERROR no document\n", stderr)
            NSApp.terminate(nil)
            return
        }

        let suiteName = "sutto.bench.extensions.\(UUID().uuidString)"
        if let benchDefaults = UserDefaults(suiteName: suiteName) {
            ExtensionSettingsStore.activeDefaults = benchDefaults
            AppPreferencesStore.activeDefaults = benchDefaults
        }
        let benchStore = ExtensionSettingsStore()
        let benchPrefsStore = AppPreferencesStore()
        benchPrefsStore.save(AppPreferences(
            appearance: .system,
            autosaveEnabled: false,
            loadRemoteMediaEnabled: false
        ))
        NotificationCenter.default.post(name: Self.appPreferencesDidChangeNotification, object: nil)
        let finishCleanly: (Int32) -> Void = { code in
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
            fflush(stdout)
            fflush(stderr)
            exit(code)
        }

        benchStore.save(ExtensionSettings(githubAlertsEnabled: true, texMathEnabled: true, mermaidEnabled: true))
        NotificationCenter.default.post(name: Self.extensionSettingsDidChangeNotification, object: nil)
        wc.loadInitialText("# Plain Heading\n\nJust normal text with $5 and $10.\n")
        wc.toggleSplitView(nil)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            wc.markdownPreview.fetchMetrics { plainMetrics in
                guard let plainMetrics,
                      let plainLoaded = plainMetrics["loadedExtensions"] as? [String],
                      let plainBlocks = plainMetrics["blockCount"] as? Int,
                      plainBlocks == 2
                else {
                    fputs("SUTTO_EXT_PLAIN_FAIL metrics=\(String(describing: plainMetrics))\n", stderr)
                    finishCleanly(1)
                    return
                }
                print("SUTTO_EXT_PLAIN blocks=\(plainBlocks) loaded_exts=\(plainLoaded.count) list=\(plainLoaded)")

                let richMD = """
                Editable intro paragraph.

                > [!NOTE]
                > Note text

                > [!TIP]
                > Tip text

                > [!IMPORTANT]
                > Important text

                > [!WARNING]
                > Warning text

                > [!CAUTION]
                > Caution text

                Inline $a_1 + b_2 = \\frac{1}{2}$ and broken $\\unknowncmd{$ and untrusted $\\href{javascript:alert(1)}{click}$.

                $$
                \\begin{aligned}
                x_1 &= 1 \\\\
                + x_2 &= 2
                \\end{aligned}
                $$

                ```math
                E = mc^2
                ```

                ```mermaid
                graph TD
                    A["<img src=x onerror=alert(1)>"] --> B[Write]
                    B --> C[Preview]
                    click A "javascript:alert(1)"
                ```

                ```mermaid
                graph TD
                    BROKEN -->> [invalid syntax
                ```
                """
                wc.loadInitialText(richMD)

                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                    wc.markdownPreview.webView?.evaluateJavaScript("window.__sutto && window.__sutto.tagFirstMermaidSvg();") { _, _ in
                        Task { @MainActor in
                            wc.markdownPreview.fetchMetrics { beforeEdit in
                                guard let beforeEdit else {
                                    fputs("SUTTO_EXT_RICH_FAIL nil metrics\n", stderr)
                                    finishCleanly(1)
                                    return
                                }
                                let mmdBefore = beforeEdit["mermaidRenders"] as? Int ?? -1
                                let alerts = beforeEdit["alertCount"] as? Int ?? -1
                                let katex = beforeEdit["katexCount"] as? Int ?? -1
                                let mmdSvg = beforeEdit["mermaidSvgCount"] as? Int ?? -1
                                let mmdFallback = beforeEdit["mermaidFallbackCount"] as? Int ?? -1
                                let mathFallback = beforeEdit["mathFallbackCount"] as? Int ?? -1
                                let jsHref = beforeEdit["hasJavascriptHref"] as? Int ?? -1
                                let imgCount = beforeEdit["imgTagCount"] as? Int ?? -1
                                let loaded = (beforeEdit["loadedExtensions"] as? [String]) ?? []
                                print("SUTTO_EXT_RICH alerts=\(alerts) katex=\(katex) math_fallback=\(mathFallback) mermaid_svg=\(mmdSvg) mermaid_fallback=\(mmdFallback) mmd_renders=\(mmdBefore) js_href=\(jsHref) img_tags=\(imgCount) loaded=\(loaded)")

                                wc.textView.insertText("UPDATED ", replacementRange: NSRange(location: 0, length: 0))

                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                                    wc.markdownPreview.fetchMetrics { afterEdit in
                                        guard let afterEdit else {
                                            fputs("SUTTO_EXT_AFTER_FAIL nil metrics\n", stderr)
                                            finishCleanly(1)
                                            return
                                        }
                                        let mmdAfter = afterEdit["mermaidRenders"] as? Int ?? -1
                                        let shellLoads = wc.markdownPreview.nativeShellLoadCount
                                        let firstText = afterEdit["firstText"] as? String ?? ""
                                        let editedOK = firstText.contains("UPDATED")
                                        let svgSameNode = afterEdit["taggedSvgUnchanged"] as? Bool ?? false
                                        print("SUTTO_EXT_AFTER_EDIT shell_loads=\(shellLoads) mmd_renders_before=\(mmdBefore) mmd_renders_after=\(mmdAfter) svg_same_node=\(svgSameNode) edited_ok=\(editedOK)")

                                        let pass = plainLoaded.isEmpty
                                            && alerts == 5
                                            && katex == 4
                                            && mathFallback == 1
                                            && mmdSvg == 1
                                            && mmdFallback == 1
                                            && jsHref == 0
                                            && imgCount == 0
                                            && shellLoads == 1
                                            && mmdBefore == 1
                                            && mmdAfter == 1
                                            && svgSameNode
                                            && editedOK
                                        print("SUTTO_EXT_VERDICT=\(pass ? "PASS" : "FAIL")")
                                        finishCleanly(pass ? 0 : 1)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func runToggle50AndIdleCPUBenchmark() {
        guard let doc = NSDocumentController.shared.documents.first as? SuttoDocument,
              let wc = doc.windowControllers.first as? SuttoWindowController
        else {
            fputs("SUTTO_STRESS_ERROR no document\n", stderr)
            NSApp.terminate(nil)
            return
        }

        var text = "# Stress Test\n\n"
        for i in 0..<200 {
            text.append("段落 \(i): スッと切り替えるテスト **強調** と `code`。\n\n")
        }
        wc.loadInitialText(text)
        let savedRange = NSRange(location: 16, length: 5)
        wc.textView.setSelectedRange(savedRange)

        Task { @MainActor in
            let totalToggles = 50
            for step in 0..<totalToggles {
                if step % 3 == 0 {
                    wc.togglePreview(nil)
                } else if step % 3 == 1 {
                    wc.toggleSplitView(nil)
                } else {
                    wc.togglePreview(nil)
                }
                try? await Task.sleep(nanoseconds: 25_000_000)
            }
            if wc.currentDisplayMode != .editor {
                wc.togglePreview(nil)
                if wc.currentDisplayMode != .editor {
                    wc.togglePreview(nil)
                }
            }
            let restoredRange = wc.textView.selectedRange()
            let memAfterToggles = Double(Self.currentPhysicalFootprintBytes()) / (1024.0 * 1024.0)
            let shellLoads = wc.markdownPreview.nativeShellLoadCount
            print(String(format: "SUTTO_TOGGLE_50 toggles=%d shell_loads=%d selection_preserved=%@ mem_mib=%.2f textkit2=%@",
                         totalToggles, shellLoads,
                         (restoredRange == savedRange) ? "true" : "false",
                         memAfterToggles,
                         wc.textView.isUsingTextKit2 ? "true" : "false"))
            fflush(stdout)
            let pass = (restoredRange == savedRange) && wc.textView.isUsingTextKit2 && shellLoads == 1
            exit(pass ? 0 : 1)
        }
    }

    private static func currentPhysicalFootprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L10n.tr("menu.app.about", fallback: "About Sutto"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settingsItem = appMenu.addItem(
            withTitle: L10n.tr("menu.app.settings", fallback: "Settings…"),
            action: #selector(openSettings(_:)),
            keyEquivalent: ","
        )
        settingsItem.target = self
        if updater.isConfigured {
            let checkUpdatesItem = appMenu.addItem(
                withTitle: L10n.tr("menu.app.checkForUpdates", fallback: "Check for Updates…"),
                action: #selector(checkForUpdates(_:)),
                keyEquivalent: ""
            )
            checkUpdatesItem.target = self
            let autoUpdatesItem = appMenu.addItem(
                withTitle: L10n.tr("menu.app.autoCheckUpdates", fallback: "Automatically Check for Updates"),
                action: #selector(toggleAutomaticUpdateChecks(_:)),
                keyEquivalent: ""
            )
            autoUpdatesItem.target = self
        }
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L10n.tr("menu.app.hide", fallback: "Hide Sutto"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: L10n.tr("menu.app.hideOthers", fallback: "Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: L10n.tr("menu.app.showAll", fallback: "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L10n.tr("menu.app.quit", fallback: "Quit Sutto"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: L10n.tr("menu.file", fallback: "File"))
        fileMenu.addItem(withTitle: L10n.tr("menu.file.new", fallback: "New"), action: #selector(NSDocumentController.newDocument(_:)), keyEquivalent: "n")
        fileMenu.addItem(withTitle: L10n.tr("menu.file.open", fallback: "Open…"), action: #selector(NSDocumentController.openDocument(_:)), keyEquivalent: "o")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: L10n.tr("menu.file.close", fallback: "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenu.addItem(withTitle: L10n.tr("menu.file.save", fallback: "Save"), action: #selector(NSDocument.save(_:)), keyEquivalent: "s")
        let saveAsItem = fileMenu.addItem(withTitle: L10n.tr("menu.file.saveAs", fallback: "Save As…"), action: #selector(NSDocument.saveAs(_:)), keyEquivalent: "S")
        saveAsItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(withTitle: L10n.tr("menu.file.revert", fallback: "Revert to Saved"), action: #selector(NSDocument.revertToSaved(_:)), keyEquivalent: "")
        fileMenu.addItem(.separator())
        let exportPDFItem = fileMenu.addItem(withTitle: L10n.tr("menu.file.exportPDF", fallback: "Export as PDF…"), action: #selector(SuttoWindowController.exportAsPDF(_:)), keyEquivalent: "E")
        exportPDFItem.keyEquivalentModifierMask = [.command, .shift]
        exportPDFItem.image = Self.menuSymbol("arrow.down.doc")
        let printItem = fileMenu.addItem(withTitle: L10n.tr("menu.file.print", fallback: "Print…"), action: #selector(SuttoWindowController.printDocument(_:)), keyEquivalent: "p")
        printItem.image = Self.menuSymbol("printer")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: L10n.tr("menu.edit", fallback: "Edit"))
        editMenu.addItem(withTitle: L10n.tr("menu.edit.undo", fallback: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: L10n.tr("menu.edit.redo", fallback: "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L10n.tr("menu.edit.cut", fallback: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.tr("menu.edit.copy", fallback: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        let copyRichItem = editMenu.addItem(withTitle: L10n.tr("menu.edit.copyRichText", fallback: "Copy as Rich Text"), action: #selector(SuttoWindowController.copyAsRichText(_:)), keyEquivalent: "c")
        copyRichItem.keyEquivalentModifierMask = [.command, .option]
        let copyHTMLItem = editMenu.addItem(withTitle: L10n.tr("menu.edit.copyHTML", fallback: "Copy as HTML"), action: #selector(SuttoWindowController.copyAsHTML(_:)), keyEquivalent: "C")
        copyHTMLItem.keyEquivalentModifierMask = [.command, .option, .shift]
        editMenu.addItem(withTitle: L10n.tr("menu.edit.paste", fallback: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L10n.tr("menu.edit.selectAll", fallback: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())

        let boldItem = editMenu.addItem(withTitle: L10n.tr("menu.edit.bold", fallback: "Bold"), action: #selector(SuttoTextView.toggleBold(_:)), keyEquivalent: "b")
        boldItem.image = Self.menuSymbol("bold")
        let italicItem = editMenu.addItem(withTitle: L10n.tr("menu.edit.italic", fallback: "Italic"), action: #selector(SuttoTextView.toggleItalic(_:)), keyEquivalent: "i")
        italicItem.image = Self.menuSymbol("italic")
        let codeItem = editMenu.addItem(withTitle: L10n.tr("menu.edit.inlineCode", fallback: "Inline Code"), action: #selector(SuttoTextView.toggleInlineCode(_:)), keyEquivalent: "e")
        codeItem.image = Self.menuSymbol("chevron.left.forwardslash.chevron.right")
        let linkItem = editMenu.addItem(withTitle: L10n.tr("menu.edit.insertLink", fallback: "Insert Link"), action: #selector(SuttoTextView.insertMarkdownLink(_:)), keyEquivalent: "k")
        linkItem.image = Self.menuSymbol("link")
        editMenu.addItem(.separator())

        let findItem = editMenu.addItem(withTitle: L10n.tr("menu.edit.find", fallback: "Find…"), action: #selector(SuttoWindowController.performSuttoFindAction(_:)), keyEquivalent: "f")
        findItem.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
        let replaceItem = editMenu.addItem(withTitle: L10n.tr("menu.edit.findAndReplace", fallback: "Find and Replace…"), action: #selector(SuttoWindowController.performSuttoFindAction(_:)), keyEquivalent: "f")
        replaceItem.keyEquivalentModifierMask = [.command, .option]
        replaceItem.tag = Int(NSTextFinder.Action.showReplaceInterface.rawValue)
        let findNext = editMenu.addItem(withTitle: L10n.tr("menu.edit.findNext", fallback: "Find Next"), action: #selector(SuttoWindowController.performSuttoFindAction(_:)), keyEquivalent: "g")
        findNext.tag = Int(NSTextFinder.Action.nextMatch.rawValue)
        let findPrev = editMenu.addItem(withTitle: L10n.tr("menu.edit.findPrevious", fallback: "Find Previous"), action: #selector(SuttoWindowController.performSuttoFindAction(_:)), keyEquivalent: "G")
        findPrev.keyEquivalentModifierMask = [.command, .shift]
        findPrev.tag = Int(NSTextFinder.Action.previousMatch.rawValue)
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: L10n.tr("menu.view", fallback: "View"))
        let previewItem = viewMenu.addItem(withTitle: L10n.tr("menu.view.togglePreview", fallback: "Toggle Preview"), action: #selector(SuttoWindowController.togglePreview(_:)), keyEquivalent: "r")
        previewItem.image = Self.menuSymbol("doc.richtext")
        let splitItem = viewMenu.addItem(withTitle: L10n.tr("menu.view.toggleSplit", fallback: "Toggle Split View"), action: #selector(SuttoWindowController.toggleSplitView(_:)), keyEquivalent: "R")
        splitItem.keyEquivalentModifierMask = [.command, .shift]
        splitItem.image = Self.menuSymbol("rectangle.split.2x1")
        let mindMapItem = viewMenu.addItem(withTitle: L10n.tr("menu.view.mindMap", fallback: "Mind Map View"), action: #selector(SuttoWindowController.toggleMindMapView(_:)), keyEquivalent: "M")
        mindMapItem.keyEquivalentModifierMask = [.command, .shift]
        mindMapItem.image = Self.menuSymbol("flowchart")
        let asMarkdownItem = viewMenu.addItem(withTitle: L10n.tr("menu.view.previewAsMarkdown", fallback: "Preview as Markdown"), action: #selector(SuttoWindowController.togglePreviewAsMarkdown(_:)), keyEquivalent: "")
        asMarkdownItem.image = Self.menuSymbol("text.badge.checkmark")
        let wrapLinesItem = viewMenu.addItem(withTitle: L10n.tr("menu.view.wrapLines", fallback: "Wrap Lines"), action: #selector(SuttoWindowController.toggleWrapLines(_:)), keyEquivalent: "")
        wrapLinesItem.image = Self.menuSymbol("arrow.turn.down.left")
        let outlineItem = viewMenu.addItem(withTitle: L10n.tr("menu.view.quickOutline", fallback: "Jump to Heading…"), action: #selector(SuttoWindowController.showQuickOutline(_:)), keyEquivalent: "O")
        outlineItem.keyEquivalentModifierMask = [.command, .shift]
        outlineItem.image = Self.menuSymbol("list.bullet.indent")
        let goToLineItem = viewMenu.addItem(withTitle: L10n.tr("menu.view.goToLine", fallback: "Go to Line…"), action: #selector(SuttoWindowController.showGoToLine(_:)), keyEquivalent: "l")
        goToLineItem.image = Self.menuSymbol("arrow.right.to.line")
        let statsItem = viewMenu.addItem(withTitle: L10n.tr("menu.view.documentStats", fallback: "Document Statistics"), action: #selector(SuttoWindowController.showDocumentStats(_:)), keyEquivalent: "I")
        statsItem.keyEquivalentModifierMask = [.command, .shift]
        statsItem.image = Self.menuSymbol("textformat.123")
        viewMenu.addItem(.separator())
        let zoomInItem = viewMenu.addItem(withTitle: L10n.tr("menu.view.zoomIn", fallback: "Zoom In"), action: #selector(SuttoWindowController.zoomIn(_:)), keyEquivalent: "+")
        zoomInItem.image = Self.menuSymbol("plus.magnifyingglass")
        let zoomOutItem = viewMenu.addItem(withTitle: L10n.tr("menu.view.zoomOut", fallback: "Zoom Out"), action: #selector(SuttoWindowController.zoomOut(_:)), keyEquivalent: "-")
        zoomOutItem.image = Self.menuSymbol("minus.magnifyingglass")
        let actualSizeItem = viewMenu.addItem(withTitle: L10n.tr("menu.view.actualSize", fallback: "Actual Size"), action: #selector(SuttoWindowController.resetZoom(_:)), keyEquivalent: "0")
        actualSizeItem.image = Self.menuSymbol("1.magnifyingglass")
        if MarkdownPreviewController.hasBundledExtensionsDirectory() {
            viewMenu.addItem(.separator())
            let extTitle = L10n.tr("menu.view.extensions", fallback: "Extensions")
            let extMenuItem = NSMenuItem(title: extTitle, action: nil, keyEquivalent: "")
            extMenuItem.image = Self.menuSymbol("puzzlepiece.extension")
            let extMenu = NSMenu(title: extTitle)
            let alertsItem = extMenu.addItem(withTitle: L10n.tr("menu.view.ext.alerts", fallback: "GitHub Alerts"), action: #selector(toggleGitHubAlertsExtension(_:)), keyEquivalent: "")
            alertsItem.target = self
            alertsItem.image = Self.menuSymbol("exclamationmark.bubble")
            let mathItem = extMenu.addItem(withTitle: L10n.tr("menu.view.ext.math", fallback: "TeX Math (KaTeX)"), action: #selector(toggleTeXMathExtension(_:)), keyEquivalent: "")
            mathItem.target = self
            mathItem.image = Self.menuSymbol("function")
            let mermaidItem = extMenu.addItem(withTitle: L10n.tr("menu.view.ext.mermaid", fallback: "Mermaid Diagrams"), action: #selector(toggleMermaidExtension(_:)), keyEquivalent: "")
            mermaidItem.target = self
            mermaidItem.image = Self.menuSymbol("point.3.connected.trianglepath.dotted")
            let markmapItem = extMenu.addItem(withTitle: L10n.tr("menu.view.ext.markmap", fallback: "Markmap Mind Maps"), action: #selector(toggleMarkmapExtension(_:)), keyEquivalent: "")
            markmapItem.target = self
            markmapItem.image = Self.menuSymbol("flowchart")
            extMenuItem.submenu = extMenu
            viewMenu.addItem(extMenuItem)
        }

        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: L10n.tr("menu.window", fallback: "Window"))
        windowMenu.addItem(withTitle: L10n.tr("menu.window.minimize", fallback: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: L10n.tr("menu.window.zoom", fallback: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: L10n.tr("menu.window.bringAllToFront", fallback: "Bring All to Front"), action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        let helpMenuItem = NSMenuItem()
        let helpMenu = NSMenu(title: L10n.tr("menu.help", fallback: "Help"))
        let sampleItem = helpMenu.addItem(
            withTitle: L10n.tr("menu.help.sampleDocument", fallback: "Open Sample Document"),
            action: #selector(openSampleDocument(_:)),
            keyEquivalent: ""
        )
        sampleItem.target = self
        sampleItem.image = Self.menuSymbol("doc.text")
        let qlGuideItem = helpMenu.addItem(
            withTitle: L10n.tr("menu.help.quickLookGuide", fallback: "Quick Look Setup Guide…"),
            action: #selector(showQuickLookSetupGuide(_:)),
            keyEquivalent: ""
        )
        qlGuideItem.target = self
        qlGuideItem.image = Self.menuSymbol("eye")
        helpMenu.addItem(.separator())
        let diagItem = helpMenu.addItem(
            withTitle: L10n.tr("menu.help.copyDiagnostics", fallback: "Copy Diagnostic Info"),
            action: #selector(copyDiagnosticInfo(_:)),
            keyEquivalent: ""
        )
        diagItem.target = self
        diagItem.image = Self.menuSymbol("doc.on.clipboard")
        helpMenuItem.submenu = helpMenu
        mainMenu.addItem(helpMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
        NSApp.helpMenu = helpMenu
    }

    private static func menuSymbol(_ name: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
    }
}
