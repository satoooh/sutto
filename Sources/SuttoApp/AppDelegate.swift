import AppKit
import Darwin
import SuttoCore
import UniformTypeIdentifiers

public enum LaunchMode: Sendable, Equatable {
    case interactive
    case benchLaunch
    case benchMemory
    case benchPreview
    case benchExtensions
    case benchToggle50
    case benchTyping
    case benchE2EGUI
    case captureScreenshots(String)

    public var isAutomated: Bool {
        self != .interactive
    }

    public static func parse(arguments: [String]) -> LaunchMode {
        let argSet = Set(arguments)
        if argSet.contains("--bench-launch") { return .benchLaunch }
        if argSet.contains("--bench-preview") { return .benchPreview }
        if argSet.contains("--bench-extensions") { return .benchExtensions }
        if argSet.contains("--bench-toggle-50") { return .benchToggle50 }
        if argSet.contains("--bench-typing") { return .benchTyping }
        if argSet.contains("--bench-e2e-gui") { return .benchE2EGUI }
        if let dir = arguments
            .first(where: { $0.hasPrefix("--capture-screenshots=") })
            .map({ String($0.dropFirst("--capture-screenshots=".count)) })
        {
            return .captureScreenshots(dir)
        }
        if argSet.contains("--bench-mem") { return .benchMemory }
        return .interactive
    }
}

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
                openDocumentPresentingErrors(at: url)
            }
        }
    }
}

public extension NSDocumentController {
    @MainActor
    func openDocumentPresentingErrors(at url: URL) {
        openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error {
                Task { @MainActor in
                    NSApp.presentError(error)
                }
            }
        }
    }
}

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    public static let extensionSettingsDidChangeNotification = Notification.Name("SuttoExtensionSettingsDidChange")
    public static let appPreferencesDidChangeNotification = Notification.Name("SuttoAppPreferencesDidChange")

    private struct ExtensionMenuDescriptor {
        let titleKey: String
        let fallback: String
        let symbol: String
        let keyPath: WritableKeyPath<ExtensionSettings, Bool>
    }

    private static let extensionMenuDescriptors: [ExtensionMenuDescriptor] = [
        .init(titleKey: "menu.view.ext.alerts", fallback: "GitHub Alerts", symbol: "exclamationmark.bubble", keyPath: \.githubAlertsEnabled),
        .init(titleKey: "menu.view.ext.math", fallback: "TeX Math (KaTeX)", symbol: "function", keyPath: \.texMathEnabled),
        .init(titleKey: "menu.view.ext.mermaid", fallback: "Mermaid Diagrams", symbol: "point.3.connected.trianglepath.dotted", keyPath: \.mermaidEnabled),
        .init(titleKey: "menu.view.ext.markmap", fallback: "Markmap Mind Maps", symbol: "flowchart", keyPath: \.markmapEnabled)
    ]

    private var hasRestoredRecoveryDrafts = false
    private let launchMode: LaunchMode
    private let processStartTimeNs: UInt64
    private let settingsStore = ExtensionSettingsStore()
    private let preferencesStore = AppPreferencesStore()
    private let updater: SuttoUpdater
    private let observerBag = ObserverBag()
    private var settingsWindowController: SuttoSettingsWindowController?
    var settingsWindowControllerForTesting: SuttoSettingsWindowController? { settingsWindowController }

    public init(launchMode: LaunchMode, processStartTimeNs: UInt64) {
        self.launchMode = launchMode
        self.processStartTimeNs = processStartTimeNs
        self.updater = SuttoUpdater(isAutomatedBenchMode: launchMode.isAutomated)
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

        switch launchMode {
        case .interactive:
            NSApp.activate(ignoringOtherApps: true)
            updater.startDeferredIfConfigured()
        default:
            BenchAndCaptureRunner.run(mode: launchMode, processStartTimeNs: processStartTimeNs)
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
            NSDocumentController.shared.openDocumentPresentingErrors(at: url)
        }
        sender.reply(toOpenOrPrint: .success)
    }

    private func presentStdinError(code: Int, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.presentError(NSError(
            domain: "io.github.satoooh.Sutto.Stdin",
            code: code,
            userInfo: [NSLocalizedDescriptionKey: message]
        ))
    }

    private func openUntitledFromStagedStdin(data: Data) {
        if data.contains(0) {
            presentStdinError(
                code: 1,
                message: L10n.tr(
                    "error.stdin.binary",
                    fallback: "Piped input contains binary (NUL) bytes. Sutto opens UTF-8 plain text only."
                )
            )
            return
        }
        let decoded: DecodedDocument
        do {
            decoded = try DocumentCodec.decode(data)
        } catch let codecError as DocumentCodecError {
            switch codecError {
            case .invalidUTF8(let offset):
                presentStdinError(
                    code: 2,
                    message: L10n.format(
                        "error.stdin.invalidUTF8",
                        fallback: "Piped input is not valid UTF-8 (invalid byte sequence at offset %d).",
                        offset
                    )
                )
            }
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

    @objc private func toggleExtensionMenuItem(_ sender: NSMenuItem) {
        guard Self.extensionMenuDescriptors.indices.contains(sender.tag) else { return }
        let keyPath = Self.extensionMenuDescriptors[sender.tag].keyPath
        settingsStore.update { $0[keyPath: keyPath].toggle() }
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
        case #selector(toggleExtensionMenuItem(_:)):
            if Self.extensionMenuDescriptors.indices.contains(menuItem.tag) {
                let keyPath = Self.extensionMenuDescriptors[menuItem.tag].keyPath
                menuItem.state = settingsStore.load()[keyPath: keyPath] ? .on : .off
            }
        default:
            break
        }
        return true
    }

    private func restoreRecoveryDraftsIfNeeded() {
        guard !hasRestoredRecoveryDrafts, !launchMode.isAutomated else { return }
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
        for case let suttoDoc as SuttoDocument in NSDocumentController.shared.documents {
            suttoDoc.persistRecoveryDraftIfNeeded(synchronous: true)
        }
    }

    private func clearAllRecoveryDraftsOnNormalQuit() {
        for case let suttoDoc as SuttoDocument in NSDocumentController.shared.documents {
            suttoDoc.clearRecoveryDraft(synchronous: true)
        }
    }

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        mainMenu.addSuttoSubmenu { appMenu in
            appMenu.addSuttoItem(title: L10n.tr("menu.app.about", fallback: "About Sutto"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
            appMenu.addItem(.separator())
            appMenu.addSuttoItem(title: L10n.tr("menu.app.settings", fallback: "Settings…"), action: #selector(openSettings(_:)), key: ",", target: self)
            if updater.isConfigured {
                appMenu.addSuttoItem(title: L10n.tr("menu.app.checkForUpdates", fallback: "Check for Updates…"), action: #selector(checkForUpdates(_:)), target: self)
                appMenu.addSuttoItem(title: L10n.tr("menu.app.autoCheckUpdates", fallback: "Automatically Check for Updates"), action: #selector(toggleAutomaticUpdateChecks(_:)), target: self)
            }
            appMenu.addItem(.separator())
            appMenu.addSuttoItem(title: L10n.tr("menu.app.hide", fallback: "Hide Sutto"), action: #selector(NSApplication.hide(_:)), key: "h")
            appMenu.addSuttoItem(title: L10n.tr("menu.app.hideOthers", fallback: "Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), key: "h", modifiers: [.command, .option])
            appMenu.addSuttoItem(title: L10n.tr("menu.app.showAll", fallback: "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)))
            appMenu.addItem(.separator())
            appMenu.addSuttoItem(title: L10n.tr("menu.app.quit", fallback: "Quit Sutto"), action: #selector(NSApplication.terminate(_:)), key: "q")
        }

        mainMenu.addSuttoSubmenu(title: L10n.tr("menu.file", fallback: "File")) { fileMenu in
            fileMenu.addSuttoItem(title: L10n.tr("menu.file.new", fallback: "New"), action: #selector(NSDocumentController.newDocument(_:)), key: "n")
            fileMenu.addSuttoItem(title: L10n.tr("menu.file.open", fallback: "Open…"), action: #selector(NSDocumentController.openDocument(_:)), key: "o")
            fileMenu.addItem(.separator())
            fileMenu.addSuttoItem(title: L10n.tr("menu.file.close", fallback: "Close"), action: #selector(NSWindow.performClose(_:)), key: "w")
            fileMenu.addSuttoItem(title: L10n.tr("menu.file.save", fallback: "Save"), action: #selector(NSDocument.save(_:)), key: "s")
            fileMenu.addSuttoItem(title: L10n.tr("menu.file.saveAs", fallback: "Save As…"), action: #selector(NSDocument.saveAs(_:)), key: "S", modifiers: [.command, .shift])
            fileMenu.addSuttoItem(title: L10n.tr("menu.file.revert", fallback: "Revert to Saved"), action: #selector(NSDocument.revertToSaved(_:)))
            fileMenu.addItem(.separator())
            fileMenu.addSuttoItem(title: L10n.tr("menu.file.exportPDF", fallback: "Export as PDF…"), action: #selector(SuttoWindowController.exportAsPDF(_:)), key: "E", modifiers: [.command, .shift], symbol: "arrow.down.doc")
            fileMenu.addSuttoItem(title: L10n.tr("menu.file.print", fallback: "Print…"), action: #selector(SuttoWindowController.printDocument(_:)), key: "p", symbol: "printer")
        }

        mainMenu.addSuttoSubmenu(title: L10n.tr("menu.edit", fallback: "Edit")) { editMenu in
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.undo", fallback: "Undo"), action: Selector(("undo:")), key: "z")
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.redo", fallback: "Redo"), action: Selector(("redo:")), key: "Z", modifiers: [.command, .shift])
            editMenu.addItem(.separator())
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.cut", fallback: "Cut"), action: #selector(NSText.cut(_:)), key: "x")
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.copy", fallback: "Copy"), action: #selector(NSText.copy(_:)), key: "c")
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.copyRichText", fallback: "Copy as Rich Text"), action: #selector(SuttoWindowController.copyAsRichText(_:)), key: "c", modifiers: [.command, .option])
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.copyHTML", fallback: "Copy as HTML"), action: #selector(SuttoWindowController.copyAsHTML(_:)), key: "C", modifiers: [.command, .option, .shift])
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.paste", fallback: "Paste"), action: #selector(NSText.paste(_:)), key: "v")
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.selectAll", fallback: "Select All"), action: #selector(NSText.selectAll(_:)), key: "a")
            editMenu.addItem(.separator())
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.bold", fallback: "Bold"), action: #selector(SuttoTextView.toggleBold(_:)), key: "b", symbol: "bold")
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.italic", fallback: "Italic"), action: #selector(SuttoTextView.toggleItalic(_:)), key: "i", symbol: "italic")
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.inlineCode", fallback: "Inline Code"), action: #selector(SuttoTextView.toggleInlineCode(_:)), key: "e", symbol: "chevron.left.forwardslash.chevron.right")
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.insertLink", fallback: "Insert Link"), action: #selector(SuttoTextView.insertMarkdownLink(_:)), key: "k", symbol: "link")
            editMenu.addItem(.separator())
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.find", fallback: "Find…"), action: #selector(SuttoWindowController.performSuttoFindAction(_:)), key: "f", tag: Int(NSTextFinder.Action.showFindInterface.rawValue))
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.findAndReplace", fallback: "Find and Replace…"), action: #selector(SuttoWindowController.performSuttoFindAction(_:)), key: "f", modifiers: [.command, .option], tag: Int(NSTextFinder.Action.showReplaceInterface.rawValue))
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.findNext", fallback: "Find Next"), action: #selector(SuttoWindowController.performSuttoFindAction(_:)), key: "g", tag: Int(NSTextFinder.Action.nextMatch.rawValue))
            editMenu.addSuttoItem(title: L10n.tr("menu.edit.findPrevious", fallback: "Find Previous"), action: #selector(SuttoWindowController.performSuttoFindAction(_:)), key: "G", modifiers: [.command, .shift], tag: Int(NSTextFinder.Action.previousMatch.rawValue))
        }

        mainMenu.addSuttoSubmenu(title: L10n.tr("menu.view", fallback: "View")) { viewMenu in
            viewMenu.addSuttoItem(title: L10n.tr("menu.view.togglePreview", fallback: "Toggle Preview"), action: #selector(SuttoWindowController.togglePreview(_:)), key: "r", symbol: "doc.richtext")
            viewMenu.addSuttoItem(title: L10n.tr("menu.view.toggleSplit", fallback: "Toggle Split View"), action: #selector(SuttoWindowController.toggleSplitView(_:)), key: "R", modifiers: [.command, .shift], symbol: "rectangle.split.2x1")
            viewMenu.addSuttoItem(title: L10n.tr("menu.view.mindMap", fallback: "Mind Map View"), action: #selector(SuttoWindowController.toggleMindMapView(_:)), key: "M", modifiers: [.command, .shift], symbol: "flowchart")
            viewMenu.addSuttoItem(title: L10n.tr("menu.view.previewAsMarkdown", fallback: "Preview as Markdown"), action: #selector(SuttoWindowController.togglePreviewAsMarkdown(_:)), symbol: "text.badge.checkmark")
            viewMenu.addSuttoItem(title: L10n.tr("menu.view.wrapLines", fallback: "Wrap Lines"), action: #selector(SuttoWindowController.toggleWrapLines(_:)), symbol: "arrow.turn.down.left")
            viewMenu.addSuttoItem(title: L10n.tr("menu.view.quickOutline", fallback: "Jump to Heading…"), action: #selector(SuttoWindowController.showQuickOutline(_:)), key: "O", modifiers: [.command, .shift], symbol: "list.bullet.indent")
            viewMenu.addSuttoItem(title: L10n.tr("menu.view.goToLine", fallback: "Go to Line…"), action: #selector(SuttoWindowController.showGoToLine(_:)), key: "l", symbol: "arrow.right.to.line")
            viewMenu.addSuttoItem(title: L10n.tr("menu.view.documentStats", fallback: "Document Statistics"), action: #selector(SuttoWindowController.showDocumentStats(_:)), key: "I", modifiers: [.command, .shift], symbol: "textformat.123")
            viewMenu.addItem(.separator())
            viewMenu.addSuttoItem(title: L10n.tr("menu.view.zoomIn", fallback: "Zoom In"), action: #selector(SuttoWindowController.zoomIn(_:)), key: "+", symbol: "plus.magnifyingglass")
            viewMenu.addSuttoItem(title: L10n.tr("menu.view.zoomOut", fallback: "Zoom Out"), action: #selector(SuttoWindowController.zoomOut(_:)), key: "-", symbol: "minus.magnifyingglass")
            viewMenu.addSuttoItem(title: L10n.tr("menu.view.actualSize", fallback: "Actual Size"), action: #selector(SuttoWindowController.resetZoom(_:)), key: "0", symbol: "1.magnifyingglass")
            if MarkdownPreviewController.hasBundledExtensionsDirectory() {
                viewMenu.addItem(.separator())
                let extTitle = L10n.tr("menu.view.extensions", fallback: "Extensions")
                let extMenuItem = NSMenuItem(title: extTitle, action: nil, keyEquivalent: "")
                extMenuItem.image = NSMenu.suttoMenuSymbol("puzzlepiece.extension")
                let extMenu = NSMenu(title: extTitle)
                for (index, ext) in Self.extensionMenuDescriptors.enumerated() {
                    extMenu.addSuttoItem(
                        title: L10n.tr(ext.titleKey, fallback: ext.fallback),
                        action: #selector(toggleExtensionMenuItem(_:)),
                        symbol: ext.symbol,
                        target: self,
                        tag: index
                    )
                }
                extMenuItem.submenu = extMenu
                viewMenu.addItem(extMenuItem)
            }
        }

        let windowMenu = mainMenu.addSuttoSubmenu(title: L10n.tr("menu.window", fallback: "Window")) { windowMenu in
            windowMenu.addSuttoItem(title: L10n.tr("menu.window.minimize", fallback: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), key: "m")
            windowMenu.addSuttoItem(title: L10n.tr("menu.window.zoom", fallback: "Zoom"), action: #selector(NSWindow.performZoom(_:)))
            windowMenu.addItem(.separator())
            windowMenu.addSuttoItem(title: L10n.tr("menu.window.bringAllToFront", fallback: "Bring All to Front"), action: #selector(NSApplication.arrangeInFront(_:)))
        }

        let helpMenu = mainMenu.addSuttoSubmenu(title: L10n.tr("menu.help", fallback: "Help")) { helpMenu in
            helpMenu.addSuttoItem(title: L10n.tr("menu.help.sampleDocument", fallback: "Open Sample Document"), action: #selector(openSampleDocument(_:)), symbol: "doc.text", target: self)
            helpMenu.addSuttoItem(title: L10n.tr("menu.help.quickLookGuide", fallback: "Quick Look Setup Guide…"), action: #selector(showQuickLookSetupGuide(_:)), symbol: "eye", target: self)
            helpMenu.addItem(.separator())
            helpMenu.addSuttoItem(title: L10n.tr("menu.help.copyDiagnostics", fallback: "Copy Diagnostic Info"), action: #selector(copyDiagnosticInfo(_:)), symbol: "doc.on.clipboard", target: self)
        }

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
        NSApp.helpMenu = helpMenu
    }
}

private extension NSMenu {
    @discardableResult
    func addSuttoItem(
        title: String,
        action: Selector?,
        key: String = "",
        modifiers: NSEvent.ModifierFlags? = nil,
        symbol: String? = nil,
        target: AnyObject? = nil,
        tag: Int? = nil
    ) -> NSMenuItem {
        let item = addItem(withTitle: title, action: action, keyEquivalent: key)
        if let modifiers { item.keyEquivalentModifierMask = modifiers }
        if let symbol { item.image = Self.suttoMenuSymbol(symbol) }
        if let target { item.target = target }
        if let tag { item.tag = tag }
        return item
    }

    @discardableResult
    func addSuttoSubmenu(title: String? = nil, build: (NSMenu) -> Void) -> NSMenu {
        let container = NSMenuItem()
        let submenu = title.map { NSMenu(title: $0) } ?? NSMenu()
        build(submenu)
        container.submenu = submenu
        addItem(container)
        return submenu
    }

    static func suttoMenuSymbol(_ name: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
    }
}
