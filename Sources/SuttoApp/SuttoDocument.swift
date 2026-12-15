import AppKit
import Darwin
import SuttoCore
import UniformTypeIdentifiers

@objc(SuttoDocument)
@MainActor
public final class SuttoDocument: NSDocument {
    public private(set) var documentID: UUID = UUID()
    public private(set) var textMetadata: TextMetadata = TextMetadata()
    public private(set) var fileFingerprint: FileFingerprint?
    public private(set) var documentFormat: DocumentFileFormat = .untitled
    public private(set) var initialText: String = ""

    private var recoveryTimer: Timer?
    private var firstPendingRecoveryDate: Date?
    private var lastPendingEditDate: Date?
    private static let isAutomatedBenchMode: Bool = CommandLine.arguments.contains {
        $0.hasPrefix("--bench-") || $0.hasPrefix("--capture-screenshots=")
    }
    nonisolated(unsafe) private var undoObservers: [NSObjectProtocol] = []
    private var pendingSaveAfterIME = false
    private weak var primaryWindowController: SuttoWindowController?
    private var saveFormatChoice: SaveFormatChoice = .markdown
    private weak var activeSavePanel: NSSavePanel?

    public let recoveryStore: RecoveryDraftStore

    public override init() {
        self.recoveryStore = RecoveryDraftStore(directoryURL: RecoveryDraftStore.defaultDirectoryURL())
        super.init()
        self.fileType = "net.daringfireball.markdown"
        installUndoObservers()
    }

    public init(recoveryDraft: RecoveryDraft, store: RecoveryDraftStore) {
        self.recoveryStore = store
        super.init()
        self.documentID = recoveryDraft.id
        self.textMetadata = recoveryDraft.metadata
        self.fileFingerprint = recoveryDraft.fingerprint
        self.initialText = recoveryDraft.text
        if let path = recoveryDraft.originalFilePath {
            let url = URL(fileURLWithPath: path)
            self.fileURL = url
            self.documentFormat = DocumentFileFormat.detect(from: url)
            self.fileType = Self.documentTypeIdentifier(for: self.documentFormat)
        } else {
            self.documentFormat = .untitled
            self.fileType = "net.daringfireball.markdown"
        }
        self.updateChangeCount(.changeDone)
        installUndoObservers()
    }

    deinit {
        for observer in undoObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func installUndoObservers() {
        guard let undoManager else { return }
        let names: [Notification.Name] = [
            .NSUndoManagerDidUndoChange,
            .NSUndoManagerDidRedoChange
        ]
        for name in names {
            let observer = NotificationCenter.default.addObserver(
                forName: name,
                object: undoManager,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.syncRecoveryDraftState()
                }
            }
            undoObservers.append(observer)
        }
    }

    public override class var autosavesInPlace: Bool {
        false
    }

    public override class var preservesVersions: Bool {
        false
    }

    public override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool {
        false
    }

    public var currentText: String {
        primaryWindowController?.editorText ?? initialText
    }

    public override func makeWindowControllers() {
        let controller = SuttoWindowController(document: self)
        primaryWindowController = controller
        addWindowController(controller)
        controller.loadInitialText(initialText)
    }

    public nonisolated override func read(from url: URL, ofType typeName: String) throws {
        let resolvedURL = url.resolvingSymlinksInPath()
        let rawData = try Data(contentsOf: resolvedURL, options: .mappedIfSafe)
        let values = try? resolvedURL.resourceValues(forKeys: [.contentModificationDateKey])
        let decoded = try DocumentCodec.decode(rawData)
        let fingerprint = FileFingerprint.compute(
            for: rawData,
            modificationDate: values?.contentModificationDate
        )
        let format = DocumentFileFormat.detect(from: url)

        MainActor.assumeIsolated {
            self.initialText = decoded.text
            self.textMetadata = decoded.metadata
            self.fileFingerprint = fingerprint
            self.documentFormat = format
            self.saveFormatChoice = format == .plainText ? .plainText : .markdown
            self.primaryWindowController?.loadInitialText(decoded.text)
        }
    }

    public override func revert(toContentsOf url: URL, ofType typeName: String) throws {
        try super.revert(toContentsOf: url, ofType: typeName)
        clearRecoveryDraft()
    }

    public override func defaultDraftName() -> String {
        L10n.tr("doc.untitled", fallback: "Untitled")
    }

    public override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        activeSavePanel = savePanel
        if fileURL == nil {
            saveFormatChoice = .markdown
            savePanel.nameFieldStringValue = "\(defaultDraftName()).md"
        } else {
            saveFormatChoice = documentFormat == .plainText ? .plainText : .markdown
        }

        applySavePanelFormat(savePanel, choice: saveFormatChoice, preserveUnrecognizedExtension: fileURL != nil)

        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 310, height: 36))
        let label = NSTextField(labelWithString: L10n.tr("save.format.label", fallback: "Format:"))
        label.frame = NSRect(x: 8, y: 9, width: 72, height: 18)
        let popup = NSPopUpButton(frame: NSRect(x: 84, y: 5, width: 214, height: 26), pullsDown: false)
        popup.addItem(withTitle: L10n.tr("save.format.markdown", fallback: "Markdown (.md)"))
        popup.addItem(withTitle: L10n.tr("save.format.plainText", fallback: "Plain Text (.txt)"))
        popup.selectItem(at: saveFormatChoice == .markdown ? 0 : 1)
        popup.target = self
        popup.action = #selector(saveFormatPopupChanged(_:))
        accessory.addSubview(label)
        accessory.addSubview(popup)
        savePanel.accessoryView = accessory
        return true
    }

    @objc private func saveFormatPopupChanged(_ sender: NSPopUpButton) {
        let choice: SaveFormatChoice = sender.indexOfSelectedItem == 1 ? .plainText : .markdown
        saveFormatChoice = choice
        if let panel = activeSavePanel {
            applySavePanelFormat(panel, choice: choice, preserveUnrecognizedExtension: false)
        }
    }

    private func applySavePanelFormat(
        _ panel: NSSavePanel,
        choice: SaveFormatChoice,
        preserveUnrecognizedExtension: Bool
    ) {
        let markdownType = UTType(filenameExtension: "md") ?? .plainText
        panel.allowedContentTypes = choice == .markdown ? [markdownType] : [.plainText]
        panel.allowsOtherFileTypes = true

        let currentName = panel.nameFieldStringValue
        if currentName.isEmpty {
            panel.nameFieldStringValue = "\(defaultDraftName()).\(choice.fileExtension)"
            return
        }
        let ext = (currentName as NSString).pathExtension.lowercased()
        let knownExtensions: Set<String> = ["md", "markdown", "txt"]
        if knownExtensions.contains(ext) {
            let base = (currentName as NSString).deletingPathExtension
            let effectiveBase = base.isEmpty ? defaultDraftName() : base
            panel.nameFieldStringValue = "\(effectiveBase).\(choice.fileExtension)"
        } else if !preserveUnrecognizedExtension && ext.isEmpty {
            panel.nameFieldStringValue = "\(currentName).\(choice.fileExtension)"
        }
    }

    @IBAction public override func save(_ sender: Any?) {
        if primaryWindowController?.textView.hasMarkedText() == true {
            pendingSaveAfterIME = true
            return
        }
        syncFileModificationDateBeforeSave()
        super.save(sender)
    }

    public override func save(
        withDelegate delegate: Any?,
        didSave didSaveSelector: Selector?,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        syncFileModificationDateBeforeSave()
        super.save(withDelegate: delegate, didSave: didSaveSelector, contextInfo: contextInfo)
    }

    private func syncFileModificationDateBeforeSave() {
        guard let url = fileURL, fileFingerprint != nil else { return }
        let resolvedURL = url.resolvingSymlinksInPath()
        if let diskMTime = (try? resolvedURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
            self.fileModificationDate = diskMTime
        }
    }

    public func handleIMECompositionEnded() {
        guard pendingSaveAfterIME else { return }
        pendingSaveAfterIME = false
        syncFileModificationDateBeforeSave()
        super.save(nil)
    }

    public override func save(
        to url: URL,
        ofType typeName: String,
        for saveOperation: NSDocument.SaveOperationType,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let isSaveAs: Bool
        switch saveOperation {
        case .saveOperation:
            isSaveAs = false
        case .saveAsOperation, .saveToOperation:
            isSaveAs = true
        default:
            completionHandler(NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError))
            return
        }

        if primaryWindowController?.textView.hasMarkedText() == true {
            pendingSaveAfterIME = true
            completionHandler(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
            return
        }

        let expected = isSaveAs ? nil : fileFingerprint
        let textToSave = currentText

        do {
            let outcome = try AtomicFileWriter.save(
                text: textToSave,
                metadata: textMetadata,
                to: url,
                expectedFingerprint: expected
            )
            if saveOperation != .saveToOperation {
                primaryWindowController?.textView.breakUndoCoalescing()
                self.fileURL = url
                self.fileFingerprint = outcome.fingerprint
                self.fileModificationDate = outcome.fingerprint.modificationDate
                self.textMetadata = outcome.updatedMetadata
                self.documentFormat = DocumentFileFormat.detect(from: url)
                self.fileType = Self.documentTypeIdentifier(for: self.documentFormat)
                self.initialText = textToSave
                self.updateChangeCount(.changeCleared)
                self.clearRecoveryDraft()
                self.primaryWindowController?.documentFormatDidUpdate(self.documentFormat)
                self.primaryWindowController?.synchronizeWindowTitleWithDocumentName()
            }
            completionHandler(nil)
        } catch let saveError as FileSaveError {
            switch saveError {
            case .externalModificationDetected(let diskFingerprint):
                presentExternalModificationSheet(
                    attemptedURL: url,
                    fileMissing: diskFingerprint == nil,
                    completionHandler: completionHandler
                )
            case .writeFailed(let description, let relocatedPath):
                presentWriteFailureSheet(
                    description: description,
                    originalRelocatedPath: relocatedPath,
                    completionHandler: completionHandler
                )
            }
        } catch {
            presentWriteFailureSheet(
                description: error.localizedDescription,
                originalRelocatedPath: nil,
                completionHandler: completionHandler
            )
        }
    }

    private func presentExternalModificationSheet(
        attemptedURL: URL,
        fileMissing: Bool,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = fileMissing
            ? L10n.tr("alert.external.missing.title", fallback: "This file was moved or deleted by another application.")
            : L10n.tr("alert.external.changed.title", fallback: "This file was changed by another application.")
        alert.informativeText = fileMissing
            ? L10n.tr("alert.external.missing.info", fallback: "Choose Save As to write your edits to a file, or Cancel to keep editing.")
            : L10n.tr("alert.external.changed.info", fallback: "Saving now would overwrite changes made outside Sutto. Choose how to proceed.")

        alert.addButton(withTitle: L10n.tr("alert.button.cancel", fallback: "Cancel"))
        alert.addButton(withTitle: L10n.tr("alert.button.saveAs", fallback: "Save As…"))
        if !fileMissing {
            let reloadButton = alert.addButton(withTitle: L10n.tr("alert.button.reload", fallback: "Discard Changes and Reload"))
            reloadButton.hasDestructiveAction = true
        }

        let handleResponse: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else {
                completionHandler(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
                return
            }
            switch response {
            case .alertThirdButtonReturn where !fileMissing:
                do {
                    let targetType = self.fileType ?? UTType.plainText.identifier
                    try self.revert(toContentsOf: attemptedURL, ofType: targetType)
                    completionHandler(nil)
                } catch {
                    completionHandler(error)
                }
            case .alertSecondButtonReturn:
                completionHandler(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
                DispatchQueue.main.async {
                    self.saveAs(nil)
                }
            default:
                completionHandler(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
            }
        }

        if let window = windowForSheet {
            alert.beginSheetModal(for: window, completionHandler: handleResponse)
        } else {
            handleResponse(alert.runModal())
        }
    }

    private func presentWriteFailureSheet(
        description: String,
        originalRelocatedPath: String?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = L10n.tr("alert.writeFailed.title", fallback: "Could not save the file.")
        if let relocated = originalRelocatedPath {
            alert.informativeText = L10n.format(
                "alert.writeFailed.relocated",
                fallback: "%@\n\nYour current edits remain in the editor. The original file was moved to:\n%@",
                description,
                relocated
            )
        } else {
            alert.informativeText = L10n.format(
                "alert.writeFailed.intact",
                fallback: "%@\n\nYour original file and current edits were not modified. You can save to a different location.",
                description
            )
        }
        alert.addButton(withTitle: L10n.tr("alert.button.saveAs", fallback: "Save As…"))
        alert.addButton(withTitle: L10n.tr("alert.button.cancel", fallback: "Cancel"))

        let handleResponse: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            completionHandler(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
            if response == .alertFirstButtonReturn, let self {
                DispatchQueue.main.async {
                    self.saveAs(nil)
                }
            }
        }

        if let window = windowForSheet {
            alert.beginSheetModal(for: window, completionHandler: handleResponse)
        } else {
            handleResponse(alert.runModal())
        }
    }

    public func editorTextDidChange() {
        syncRecoveryDraftState()
    }

    private var isEditorTextEmpty: Bool {
        if let textView = primaryWindowController?.textView {
            if let storage = textView.textContentStorage?.textStorage {
                return storage.length == 0
            }
            if let legacyStorage = textView.textStorage {
                return legacyStorage.length == 0
            }
            return (textView.string as NSString).length == 0
        }
        return initialText.isEmpty
    }

    private func syncRecoveryDraftState() {
        if !isDocumentEdited || (fileURL == nil && isEditorTextEmpty) {
            clearRecoveryDraft()
            return
        }
        scheduleRecoveryDraftSave()
    }

    public func scheduleRecoveryDraftSave() {
        let now = Date()
        if firstPendingRecoveryDate == nil {
            firstPendingRecoveryDate = now
        }
        lastPendingEditDate = now

        let elapsed = now.timeIntervalSince(firstPendingRecoveryDate ?? now)
        if elapsed >= 5.0 {
            persistRecoveryDraftIfNeeded()
            return
        }
        if recoveryTimer?.isValid == true {
            return
        }
        let delay: TimeInterval = min(1.0, max(0.05, 5.0 - elapsed))
        recoveryTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleRecoveryTimerFired()
            }
        }
    }

    private func handleRecoveryTimerFired() {
        recoveryTimer?.invalidate()
        recoveryTimer = nil
        let now = Date()
        let sinceFirst = now.timeIntervalSince(firstPendingRecoveryDate ?? now)
        let sinceLast = now.timeIntervalSince(lastPendingEditDate ?? now)
        if sinceLast < 0.95 && sinceFirst < 4.95 {
            let nextDelay = min(max(0.05, 1.0 - sinceLast), max(0.05, 5.0 - sinceFirst))
            recoveryTimer = Timer.scheduledTimer(withTimeInterval: nextDelay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleRecoveryTimerFired()
                }
            }
            return
        }
        persistRecoveryDraftIfNeeded()
    }

    public func persistRecoveryDraftIfNeeded() {
        recoveryTimer?.invalidate()
        recoveryTimer = nil
        firstPendingRecoveryDate = nil
        lastPendingEditDate = nil

        if Self.isAutomatedBenchMode {
            return
        }

        guard isDocumentEdited else {
            recoveryStore.removeDraft(id: documentID)
            return
        }
        if primaryWindowController?.textView.hasMarkedText() == true {
            return
        }
        let text = currentText
        if fileURL == nil && text.isEmpty {
            recoveryStore.removeDraft(id: documentID)
            return
        }
        let draft = RecoveryDraft(
            id: documentID,
            originalFilePath: fileURL?.path,
            text: text,
            metadata: textMetadata,
            fingerprint: fileFingerprint,
            updatedAt: Date()
        )
        do {
            try recoveryStore.saveDraft(draft)
        } catch {
            fputs("Sutto recovery save failed: \(error)\n", stderr)
        }
    }

    public func clearRecoveryDraft() {
        recoveryTimer?.invalidate()
        recoveryTimer = nil
        firstPendingRecoveryDate = nil
        lastPendingEditDate = nil
        recoveryStore.removeDraft(id: documentID)
    }

    public override func close() {
        clearRecoveryDraft()
        super.close()
    }

    private static func documentTypeIdentifier(for format: DocumentFileFormat) -> String {
        switch format {
        case .markdown, .untitled:
            return "net.daringfireball.markdown"
        case .plainText:
            return UTType.plainText.identifier
        }
    }
}
