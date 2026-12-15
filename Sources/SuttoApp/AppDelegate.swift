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
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var hasRestoredRecoveryDrafts = false
    private let benchLaunchMode: Bool
    private let benchMemoryMode: Bool
    private let processStartTimeNs: UInt64

    public init(benchLaunchMode: Bool, benchMemoryMode: Bool, processStartTimeNs: UInt64) {
        self.benchLaunchMode = benchLaunchMode
        self.benchMemoryMode = benchMemoryMode
        self.processStartTimeNs = processStartTimeNs
        super.init()
    }

    public func applicationWillFinishLaunching(_ notification: Notification) {
        buildMainMenu()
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
                print(String(format: "SUTTO_LAUNCH_READY in_process_ms=%.3f docs=%d textkit2=%@ focused=%@",
                             inProcessMs,
                             docs.count,
                             isTK2 ? "true" : "false",
                             isFocused ? "true" : "false"))
                fflush(stdout)
                NSApp.terminate(nil)
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
            if benchMemoryMode {
                DispatchQueue.main.asyncAfter(deadline: .now() + 10.0) {
                    let footprintBytes = Self.currentPhysicalFootprintBytes()
                    let mib = Double(footprintBytes) / (1024.0 * 1024.0)
                    print(String(format: "SUTTO_MEMORY_FOOTPRINT bytes=%llu mib=%.2f", footprintBytes, mib))
                    fflush(stdout)
                    NSApp.terminate(nil)
                }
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

    private func restoreRecoveryDraftsIfNeeded() {
        guard !hasRestoredRecoveryDrafts, !benchLaunchMode, !benchMemoryMode else { return }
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
                suttoDoc.persistRecoveryDraftIfNeeded()
            }
        }
    }

    private func clearAllRecoveryDraftsOnNormalQuit() {
        for document in NSDocumentController.shared.documents {
            if let suttoDoc = document as? SuttoDocument {
                suttoDoc.clearRecoveryDraft()
            }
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
        appMenu.addItem(withTitle: "About Sutto", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Sutto", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Sutto", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "New", action: #selector(NSDocumentController.newDocument(_:)), keyEquivalent: "n")
        fileMenu.addItem(withTitle: "Open…", action: #selector(NSDocumentController.openDocument(_:)), keyEquivalent: "o")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenu.addItem(withTitle: "Save", action: #selector(NSDocument.save(_:)), keyEquivalent: "s")
        let saveAsItem = fileMenu.addItem(withTitle: "Save As…", action: #selector(NSDocument.saveAs(_:)), keyEquivalent: "S")
        saveAsItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(withTitle: "Revert to Saved", action: #selector(NSDocument.revertToSaved(_:)), keyEquivalent: "")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())

        let findItem = editMenu.addItem(withTitle: "Find…", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "f")
        findItem.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
        let replaceItem = editMenu.addItem(withTitle: "Find and Replace…", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "f")
        replaceItem.keyEquivalentModifierMask = [.command, .option]
        replaceItem.tag = Int(NSTextFinder.Action.showReplaceInterface.rawValue)
        let findNext = editMenu.addItem(withTitle: "Find Next", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "g")
        findNext.tag = Int(NSTextFinder.Action.nextMatch.rawValue)
        let findPrev = editMenu.addItem(withTitle: "Find Previous", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "G")
        findPrev.keyEquivalentModifierMask = [.command, .shift]
        findPrev.tag = Int(NSTextFinder.Action.previousMatch.rawValue)
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(withTitle: "Zoom In", action: #selector(SuttoWindowController.zoomIn(_:)), keyEquivalent: "+")
        viewMenu.addItem(withTitle: "Zoom Out", action: #selector(SuttoWindowController.zoomOut(_:)), keyEquivalent: "-")
        viewMenu.addItem(withTitle: "Actual Size", action: #selector(SuttoWindowController.resetZoom(_:)), keyEquivalent: "0")
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}
