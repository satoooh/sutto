import AppKit
import Darwin
import SuttoCore
import UniformTypeIdentifiers

private final class SaveCompletionBox: @unchecked Sendable {
    let handler: (Error?) -> Void
    init(_ handler: @escaping (Error?) -> Void) {
        self.handler = handler
    }
}

private struct PendingSaveRequest {
    let url: URL?
    let typeName: String?
    let saveOperation: NSDocument.SaveOperationType?
}

@objc(SuttoDocument)
@MainActor
public final class SuttoDocument: NSDocument {
    public private(set) var documentID: UUID = UUID()
    public private(set) var textMetadata: TextMetadata = TextMetadata()
    public private(set) var fileFingerprint: FileFingerprint?
    public private(set) var documentFormat: DocumentFileFormat = .untitled
    public private(set) var initialText: String = ""
    private struct ReadOnlySourcePin {
        let canonicalURL: URL
        let deviceID: dev_t?
        let inode: ino_t?

        static func capture(for url: URL) -> ReadOnlySourcePin {
            let canonical = url.resolvingSymlinksInPath().standardizedFileURL
            var st = stat()
            if stat(canonical.path, &st) == 0 {
                return ReadOnlySourcePin(canonicalURL: canonical, deviceID: st.st_dev, inode: st.st_ino)
            }
            return ReadOnlySourcePin(canonicalURL: canonical, deviceID: nil, inode: nil)
        }

        func matches(destinationURL: URL) -> Bool {
            let destCanonical = destinationURL.resolvingSymlinksInPath().standardizedFileURL
            if destCanonical == canonicalURL {
                return true
            }
            if let dev = deviceID, let ino = inode {
                var st = stat()
                if stat(destCanonical.path, &st) == 0, st.st_dev == dev, st.st_ino == ino {
                    return true
                }
            }
            return false
        }
    }

    public private(set) var readOnlyFallbackEncoding: FallbackTextEncoding?
    private var readOnlyRawData: Data?
    private var readOnlySourcePin: ReadOnlySourcePin?
    public var isReadOnlyEncodingInspection: Bool { readOnlyFallbackEncoding != nil }

    private var recoveryTask: Task<Void, Never>?
    private var firstPendingRecoveryDate: Date?
    private var lastPendingEditDate: Date?
    nonisolated private static let isAutomatedBenchMode: Bool = CommandLine.arguments.contains {
        $0.hasPrefix("--bench-") || $0.hasPrefix("--capture-screenshots=")
    }
    private let observerBag = ObserverBag()
    private let preferencesStore = AppPreferencesStore()
    private var autosavePolicy = AutosavePolicy(idleDelaySeconds: 1.5)
    private var autosaveTask: Task<Void, Never>?
    private var activeAutosaveWriteTask: Task<Void, Never>?
    private var activeAutosaveGate: AtomicSaveCancellationGate?
    private var fileWatcher: ExternalFileWatcher?
    private var isAutosaveInFlight = false
    private var isExternalReadInFlight = false
    private var needsAnotherExternalRead = false
    private var externalReadGeneration: UInt64 = 0
    private var isClosed = false
    private var hasPendingTextEdit = false
    private var editRevision: UInt64 = 0
    public var allowAutosaveInAutomatedTests: Bool = false
    public var allowAutoReloadInAutomatedTests: Bool = false
    public var autosaveIdleDelayOverride: TimeInterval?
    public private(set) var externalAutoReloadCount: Int = 0

    private var pendingSaveRequest: PendingSaveRequest?
    private weak var primaryWindowController: SuttoWindowController?
    private var saveFormatChoice: SaveFormatChoice = .markdown
    private weak var activeSavePanel: NSSavePanel?

    public let recoveryStore: RecoveryDraftStore

    public override init() {
        self.recoveryStore = RecoveryDraftStore(directoryURL: RecoveryDraftStore.defaultDirectoryURL())
        super.init()
        self.fileType = "net.daringfireball.markdown"
        installObservers()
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
        installObservers()
    }

    private func installObservers() {
        if let undoManager {
            let names: [Notification.Name] = [
                .NSUndoManagerDidUndoChange,
                .NSUndoManagerDidRedoChange,
                .NSUndoManagerDidCloseUndoGroup
            ]
            for name in names {
                observerBag.addObserver(forName: name, object: undoManager) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, !self.isClosed else { return }
                        if name != .NSUndoManagerDidCloseUndoGroup {
                            self.editRevision &+= 1
                            self.cancelPendingAndInFlightAutosave()
                            self.hasPendingTextEdit = self.isDocumentEdited
                        }
                        self.syncRecoveryDraftState()
                        self.scheduleAutosaveIfNeeded()
                    }
                }
            }
        }
        observerBag.addObserver(forName: AppDelegate.appPreferencesDidChangeNotification) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleAutosaveIfNeeded()
            }
        }
        fileWatcher = ExternalFileWatcher { [weak self] in
            self?.handleExternalFileChangeEvent()
        }
        if let url = fileURL {
            fileWatcher?.watch(url: url)
        }
    }

    private func handleExternalFileChangeEvent() {
        guard !isClosed,
              !isReadOnlyEncodingInspection,
              let url = fileURL,
              let knownFP = fileFingerprint,
              !(Self.isAutomatedBenchMode && !allowAutoReloadInAutomatedTests)
        else { return }

        if isAutosaveInFlight || isExternalReadInFlight {
            needsAnotherExternalRead = true
            return
        }

        isExternalReadInFlight = true
        needsAnotherExternalRead = false
        externalReadGeneration &+= 1
        let readGen = externalReadGeneration
        let resolvedURL = url.resolvingSymlinksInPath()

        Task { @MainActor [weak self] in
            enum DiskReadOutcome: Sendable {
                case missing
                case unchanged(Date?)
                case invalidUTF8
                case decoded(DecodedDocument, FileFingerprint)
            }

            let outcome: DiskReadOutcome = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: resolvedURL) else {
                    return .missing
                }
                let values = try? resolvedURL.resourceValues(forKeys: [.contentModificationDateKey])
                let fp = FileFingerprint.compute(for: data, modificationDate: values?.contentModificationDate)
                if fp.matchesContent(of: knownFP) {
                    return .unchanged(fp.modificationDate)
                }
                guard let decoded = try? DocumentCodec.decode(data) else {
                    return .invalidUTF8
                }
                return .decoded(decoded, fp)
            }.value

            guard let self else { return }
            self.isExternalReadInFlight = false

            guard !self.isClosed,
                  self.externalReadGeneration == readGen,
                  self.fileURL == url,
                  self.fileFingerprint == knownFP
            else {
                if !self.isClosed && self.needsAnotherExternalRead {
                    self.needsAnotherExternalRead = false
                    self.handleExternalFileChangeEvent()
                }
                return
            }

            switch outcome {
            case .missing:
                self.autosavePolicy.suspendForExternalConflict()
            case .unchanged(let modDate):
                self.fileModificationDate = modDate
                if !(self.isDocumentEdited || self.hasPendingTextEdit) {
                    self.autosavePolicy.clearExternalConflictSuspension()
                }
            case .invalidUTF8:
                self.autosavePolicy.suspendForExternalConflict()
            case .decoded(let decoded, let diskFP):
                let isDirty = self.isDocumentEdited || self.hasPendingTextEdit
                let isIME = self.primaryWindowController?.textView.hasMarkedText() == true
                let autoReloadEnabled = self.preferencesStore.load().autoReloadCleanFilesEnabled

                if isIME && !isDirty && autoReloadEnabled {
                    // Defer clean reload until IME composition ends so active preedit is never clobbered
                    self.needsAnotherExternalRead = true
                    self.autosavePolicy.suspendForExternalConflict()
                } else if isDirty || isIME || !autoReloadEnabled {
                    self.autosavePolicy.suspendForExternalConflict()
                } else {
                    self.editRevision &+= 1
                    self.hasPendingTextEdit = false
                    self.cancelPendingAndInFlightAutosave()
                    self.autosavePolicy.clearExternalConflictSuspension()
                    self.initialText = decoded.text
                    self.textMetadata = decoded.metadata
                    self.fileFingerprint = diskFP
                    self.fileModificationDate = diskFP.modificationDate
                    self.undoManager?.removeAllActions()
                    self.updateChangeCount(.changeCleared)
                    self.clearRecoveryDraft()
                    self.externalAutoReloadCount += 1
                    self.primaryWindowController?.applyExternalCleanReload(decoded.text)
                }
            }

            if self.needsAnotherExternalRead,
               self.primaryWindowController?.textView.hasMarkedText() != true
            {
                self.needsAnotherExternalRead = false
                self.handleExternalFileChangeEvent()
            }
        }
    }

    private func cancelPendingAndInFlightAutosave() {
        autosaveTask?.cancel()
        autosaveTask = nil
        activeAutosaveGate?.cancel()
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
        controller.applyReadOnlyEncodingState(readOnlyFallbackEncoding)
    }

    public nonisolated override func read(from url: URL, ofType typeName: String) throws {
        let resolvedURL = url.resolvingSymlinksInPath()
        let rawData = try Data(contentsOf: resolvedURL, options: .mappedIfSafe)
        let values = try? resolvedURL.resourceValues(forKeys: [.contentModificationDateKey])
        let format = DocumentFileFormat.detect(from: url)

        do {
            let decoded = try DocumentCodec.decode(rawData)
            let fingerprint = FileFingerprint.compute(
                for: rawData,
                modificationDate: values?.contentModificationDate
            )
            MainActor.assumeIsolated {
                self.readOnlyFallbackEncoding = nil
                self.readOnlyRawData = nil
                self.readOnlySourcePin = nil
                self.editRevision &+= 1
                self.hasPendingTextEdit = false
                self.cancelPendingAndInFlightAutosave()
                self.autosavePolicy.clearExternalConflictSuspension()
                self.initialText = decoded.text
                self.textMetadata = decoded.metadata
                self.fileFingerprint = fingerprint
                self.documentFormat = format
                self.saveFormatChoice = format == .plainText ? .plainText : .markdown
                self.fileWatcher?.watch(url: url)
                self.primaryWindowController?.loadInitialText(decoded.text)
                self.primaryWindowController?.applyReadOnlyEncodingState(nil)
            }
        } catch let codecError as DocumentCodecError {
            guard !Self.isAutomatedBenchMode else {
                throw codecError
            }
            // Read an owned, non-mapped heap copy for read-only inspection so external truncation cannot fault.
            let ownedRawData = (try? Data(contentsOf: resolvedURL)) ?? Data(rawData)
            let sourcePin = ReadOnlySourcePin.capture(for: url)
            let choice: (FallbackTextEncoding, String)? = MainActor.assumeIsolated {
                Self.promptReadOnlyEncodingChoice(for: url, rawData: ownedRawData)
            }
            guard let (chosenEncoding, decodedText) = choice else {
                throw codecError
            }
            MainActor.assumeIsolated {
                self.readOnlyFallbackEncoding = chosenEncoding
                self.readOnlyRawData = ownedRawData
                self.readOnlySourcePin = sourcePin
                self.editRevision &+= 1
                self.hasPendingTextEdit = false
                self.cancelPendingAndInFlightAutosave()
                self.fileWatcher?.stop()
                self.initialText = decodedText
                self.textMetadata = TextMetadata()
                self.fileFingerprint = nil
                self.documentFormat = format
                self.saveFormatChoice = format == .plainText ? .plainText : .markdown
                self.primaryWindowController?.loadInitialText(decodedText)
                self.primaryWindowController?.applyReadOnlyEncodingState(chosenEncoding)
            }
        }
    }

    private static func promptReadOnlyEncodingChoice(for url: URL, rawData: Data) -> (FallbackTextEncoding, String)? {
        var selectedEncoding = DocumentCodec.suggestedFallbackEncoding(for: rawData)
        var lastFailedEncoding: FallbackTextEncoding? = nil

        while true {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = L10n.tr("alert.nonUTF8.title", fallback: "This file is not valid UTF-8.")
            var info = L10n.format(
                "alert.nonUTF8.info",
                fallback: "“%@” contains bytes that are not valid UTF-8. Sutto never overwrites non-UTF-8 files, but you can inspect it read-only with an explicit encoding and save a UTF-8 copy.",
                url.lastPathComponent
            )
            if let failed = lastFailedEncoding {
                let retryNote = L10n.format(
                    "alert.nonUTF8.decodeFailed",
                    fallback: "Could not decode this file as %@. Try another encoding.",
                    failed.displayName
                )
                info += "\n\n" + retryNote
            }
            alert.informativeText = info

            let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26), pullsDown: false)
            popup.setAccessibilityLabel(L10n.tr("readonly.banner.encoding", fallback: "Text Encoding"))
            for enc in FallbackTextEncoding.allCases {
                popup.addItem(withTitle: enc.displayName)
                popup.lastItem?.representedObject = enc.rawValue
            }
            if let idx = FallbackTextEncoding.allCases.firstIndex(of: selectedEncoding) {
                popup.selectItem(at: idx)
            }
            alert.accessoryView = popup
            alert.addButton(withTitle: L10n.tr("alert.nonUTF8.openReadOnly", fallback: "Open Read-Only"))
            alert.addButton(withTitle: L10n.tr("alert.button.cancel", fallback: "Cancel"))

            guard alert.runModal() == .alertFirstButtonReturn,
                  let raw = popup.selectedItem?.representedObject as? String,
                  let chosen = FallbackTextEncoding(rawValue: raw)
            else {
                return nil
            }
            selectedEncoding = chosen
            if let decoded = DocumentCodec.decodeFallback(rawData, encoding: chosen) {
                return (chosen, decoded)
            }
            lastFailedEncoding = chosen
        }
    }

    public func switchReadOnlyEncoding(to encoding: FallbackTextEncoding) {
        guard isReadOnlyEncodingInspection, let raw = readOnlyRawData else { return }
        guard let decoded = DocumentCodec.decodeFallback(raw, encoding: encoding) else {
            // Re-apply last valid encoding so popup never displays an unapplied encoding
            primaryWindowController?.applyReadOnlyEncodingState(readOnlyFallbackEncoding)
            NSSound.beep()
            let err = NSError(
                domain: NSCocoaErrorDomain,
                code: NSFileReadInapplicableStringEncodingError,
                userInfo: [
                    NSLocalizedDescriptionKey: L10n.format(
                        "alert.nonUTF8.decodeFailed",
                        fallback: "Could not decode this file as %@. Try another encoding.",
                        encoding.displayName
                    )
                ]
            )
            if let window = primaryWindowController?.window, !Self.isAutomatedBenchMode {
                presentError(err, modalFor: window, delegate: nil, didPresent: nil, contextInfo: nil)
            }
            return
        }
        readOnlyFallbackEncoding = encoding
        initialText = decoded
        primaryWindowController?.loadInitialText(decoded)
        primaryWindowController?.applyReadOnlyEncodingState(encoding)
    }

    public func openReadOnlyFallbackForTesting(
        rawData: Data,
        encoding: FallbackTextEncoding,
        fileName: String,
        fileURL: URL? = nil
    ) -> Bool {
        guard let decoded = DocumentCodec.decodeFallback(rawData, encoding: encoding) else { return false }
        readOnlyRawData = rawData
        readOnlyFallbackEncoding = encoding
        if let fileURL {
            self.fileURL = fileURL
            self.readOnlySourcePin = ReadOnlySourcePin.capture(for: fileURL)
        } else {
            self.readOnlySourcePin = nil
        }
        initialText = decoded
        documentFormat = DocumentFileFormat.detect(from: fileURL ?? URL(fileURLWithPath: fileName))
        fileFingerprint = nil
        fileWatcher?.stop()
        primaryWindowController?.loadInitialText(decoded)
        primaryWindowController?.applyReadOnlyEncodingState(encoding)
        return true
    }

    private func destinationMatchesProtectedReadOnlySource(_ destinationURL: URL) -> Bool {
        if let pin = readOnlySourcePin, pin.matches(destinationURL: destinationURL) {
            return true
        }
        if let currentURL = fileURL {
            let curPin = ReadOnlySourcePin.capture(for: currentURL)
            if curPin.matches(destinationURL: destinationURL) {
                return true
            }
            if destinationURL.standardizedFileURL == currentURL.standardizedFileURL {
                return true
            }
        }
        return false
    }

    public func writeUTF8Copy(to destinationURL: URL) throws {
        if isReadOnlyEncodingInspection && destinationMatchesProtectedReadOnlySource(destinationURL) {
            throw NSError(
                domain: NSCocoaErrorDomain,
                code: NSFileWriteNoPermissionError,
                userInfo: [
                    NSLocalizedDescriptionKey: L10n.tr(
                        "alert.nonUTF8.sameFileCopy",
                        fallback: "Choose a different file name or location. Sutto will not overwrite the original non-UTF-8 file."
                    )
                ]
            )
        }
        _ = try AtomicFileWriter.save(
            text: currentText,
            metadata: TextMetadata(hasUTF8BOM: false, lineEnding: .lf),
            to: destinationURL,
            expectedFingerprint: nil
        )
    }

    @objc public func saveUTF8Copy(_ sender: Any?) {
        guard let window = primaryWindowController?.window else { return }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        let origExt = fileURL?.pathExtension ?? ""
        let targetExt = (origExt.lowercased() == "txt") ? "txt" : "md"
        let baseName = fileURL?.deletingPathExtension().lastPathComponent ?? defaultDraftName()
        panel.nameFieldStringValue = "\(baseName)-utf8.\(targetExt)"
        panel.allowedContentTypes = (targetExt == "txt") ? [.plainText] : [UTType(filenameExtension: "md") ?? .plainText, .plainText]

        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let destURL = panel.url else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    try self.writeUTF8Copy(to: destURL)
                    NSDocumentController.shared.openDocument(withContentsOf: destURL, display: true) { _, _, err in
                        if let err {
                            Task { @MainActor in NSApp.presentError(err) }
                        }
                    }
                } catch {
                    NSApp.presentError(error)
                }
            }
        }
    }

    public override func revert(toContentsOf url: URL, ofType typeName: String) throws {
        editRevision &+= 1
        hasPendingTextEdit = false
        cancelPendingAndInFlightAutosave()
        autosavePolicy.clearExternalConflictSuspension()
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
        guard !isClosed else { return }
        if isReadOnlyEncodingInspection {
            saveUTF8Copy(sender)
            return
        }
        if primaryWindowController?.textView.hasMarkedText() == true {
            pendingSaveRequest = PendingSaveRequest(url: nil, typeName: nil, saveOperation: nil)
            return
        }
        syncFileModificationDateBeforeSave()
        super.save(sender)
    }

    @IBAction public override func saveAs(_ sender: Any?) {
        guard !isClosed else { return }
        if isReadOnlyEncodingInspection {
            saveUTF8Copy(sender)
            return
        }
        super.saveAs(sender)
    }

    @IBAction public override func saveTo(_ sender: Any?) {
        guard !isClosed else { return }
        if isReadOnlyEncodingInspection {
            saveUTF8Copy(sender)
            return
        }
        super.saveTo(sender)
    }

    public override func printDocument(_ sender: Any?) {
        if let wc = primaryWindowController {
            wc.printDocument(sender)
            return
        }
        super.printDocument(sender)
    }

    public override func save(
        withDelegate delegate: Any?,
        didSave didSaveSelector: Selector?,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        syncFileModificationDateBeforeSave()
        super.save(withDelegate: delegate, didSave: didSaveSelector, contextInfo: contextInfo)
    }

    public override func canClose(
        withDelegate delegate: Any,
        shouldClose shouldCloseSelector: Selector?,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        if !isClosed,
           !isReadOnlyEncodingInspection,
           !Self.isAutomatedBenchMode,
           let targetURL = fileURL,
           let expected = fileFingerprint,
           isDocumentEdited,
           !isAutosaveInFlight,
           activeAutosaveWriteTask == nil,
           preferencesStore.load().autosaveEnabled,
           !autosavePolicy.isSuspendedForExternalConflict,
           primaryWindowController?.textView.hasMarkedText() != true
        {
            cancelPendingAndInFlightAutosave()
            let textToSave = currentText
            if let outcome = try? AtomicFileWriter.save(
                text: textToSave,
                metadata: textMetadata,
                to: targetURL,
                expectedFingerprint: expected
            ) {
                self.fileFingerprint = outcome.fingerprint
                self.fileModificationDate = outcome.fingerprint.modificationDate
                self.textMetadata = outcome.updatedMetadata
                self.initialText = textToSave
                self.hasPendingTextEdit = false
                self.updateChangeCount(.changeCleared)
                self.clearRecoveryDraft()
            } else {
                self.autosavePolicy.suspendForExternalConflict()
            }
        }
        super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
    }

    private func syncFileModificationDateBeforeSave() {
        guard let url = fileURL, fileFingerprint != nil else { return }
        let resolvedURL = url.resolvingSymlinksInPath()
        if let diskMTime = (try? resolvedURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
            self.fileModificationDate = diskMTime
        }
    }

    public func handleIMECompositionEnded() {
        guard !isClosed else {
            pendingSaveRequest = nil
            return
        }
        if let pending = pendingSaveRequest {
            pendingSaveRequest = nil
            guard !isReadOnlyEncodingInspection else { return }
            if let url = pending.url, let typeName = pending.typeName, let op = pending.saveOperation {
                save(to: url, ofType: typeName, for: op) { _ in }
            } else {
                syncFileModificationDateBeforeSave()
                super.save(nil)
            }
            return
        }
        if needsAnotherExternalRead {
            needsAnotherExternalRead = false
            handleExternalFileChangeEvent()
        }
        if needsRecoveryRetryAfterIME {
            needsRecoveryRetryAfterIME = false
            persistRecoveryDraftIfNeeded()
        }
        scheduleAutosaveIfNeeded()
    }

    public override func save(
        to url: URL,
        ofType typeName: String,
        for saveOperation: NSDocument.SaveOperationType,
        completionHandler: @escaping (Error?) -> Void
    ) {
        guard !isClosed else {
            completionHandler(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
            return
        }
        if isReadOnlyEncodingInspection {
            completionHandler(NSError(
                domain: NSCocoaErrorDomain,
                code: NSFeatureUnsupportedError,
                userInfo: [
                    NSLocalizedDescriptionKey: L10n.tr(
                        "alert.nonUTF8.cannotOverwrite",
                        fallback: "Read-only non-UTF-8 files cannot be overwritten. Use Save UTF-8 Copy… to save to a new file."
                    )
                ]
            ))
            return
        }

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
            pendingSaveRequest = PendingSaveRequest(url: url, typeName: typeName, saveOperation: saveOperation)
            completionHandler(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
            return
        }

        cancelPendingAndInFlightAutosave()

        if let inFlight = activeAutosaveWriteTask {
            let completionBox = SaveCompletionBox(completionHandler)
            Task { @MainActor [weak self] in
                await inFlight.value
                guard let self, !self.isClosed else {
                    completionBox.handler(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
                    return
                }
                if self.primaryWindowController?.textView.hasMarkedText() == true {
                    self.pendingSaveRequest = PendingSaveRequest(url: url, typeName: typeName, saveOperation: saveOperation)
                    completionBox.handler(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
                    return
                }
                self.performExplicitSave(
                    to: url,
                    saveOperation: saveOperation,
                    isSaveAs: isSaveAs,
                    completionHandler: completionBox.handler
                )
            }
            return
        }

        performExplicitSave(
            to: url,
            saveOperation: saveOperation,
            isSaveAs: isSaveAs,
            completionHandler: completionHandler
        )
    }

    private func performExplicitSave(
        to url: URL,
        saveOperation: NSDocument.SaveOperationType,
        isSaveAs: Bool,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let expected = isSaveAs ? nil : fileFingerprint
        var textToSave = currentText
        var migratedImageURLs: [URL] = []
        if saveOperation != .saveToOperation && fileURL == nil {
            let migrated = ClipboardImagePolicy.migrateUntitledPastedImages(in: textToSave, toDocumentURL: url)
            if !migrated.migratedURLs.isEmpty {
                textToSave = migrated.updatedText
                migratedImageURLs = migrated.migratedURLs
            }
        }
        let snapshotRevision = editRevision

        do {
            let outcome = try AtomicFileWriter.save(
                text: textToSave,
                metadata: textMetadata,
                to: url,
                expectedFingerprint: expected
            )
            if saveOperation != .saveToOperation {
                primaryWindowController?.textView.breakUndoCoalescing()
                self.autosavePolicy.clearExternalConflictSuspension()
                self.fileURL = url
                self.fileFingerprint = outcome.fingerprint
                self.fileModificationDate = outcome.fingerprint.modificationDate
                self.textMetadata = outcome.updatedMetadata
                self.documentFormat = DocumentFileFormat.detect(from: url)
                self.fileType = Self.documentTypeIdentifier(for: self.documentFormat)
                self.initialText = textToSave
                if !migratedImageURLs.isEmpty {
                    self.primaryWindowController?.applyMigratedUntitledImages(
                        updatedText: textToSave,
                        migratedURLs: migratedImageURLs
                    )
                }
                if self.editRevision == snapshotRevision {
                    self.hasPendingTextEdit = false
                    self.updateChangeCount(.changeCleared)
                    self.clearRecoveryDraft()
                }
                self.primaryWindowController?.documentFormatDidUpdate(self.documentFormat)
                self.primaryWindowController?.synchronizeWindowTitleWithDocumentName()
                self.fileWatcher?.watch(url: url)
            }
            completionHandler(nil)
        } catch let saveError as FileSaveError {
            switch saveError {
            case .cancelled:
                completionHandler(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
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
        editRevision &+= 1
        hasPendingTextEdit = true
        syncRecoveryDraftState()
        scheduleAutosaveIfNeeded()
    }

    public var isAutosaveSuspendedForExternalConflict: Bool {
        autosavePolicy.isSuspendedForExternalConflict
    }

    public func scheduleAutosaveIfNeeded() {
        autosaveTask?.cancel()
        autosaveTask = nil

        // Fast O(1) gates first — never touch full document text on keystrokes
        guard !isClosed, !isReadOnlyEncodingInspection else { return }
        let eligible = autosavePolicy.shouldScheduleAutosave(
            autosaveEnabled: preferencesStore.load().autosaveEnabled,
            hasFileURL: fileURL != nil,
            hasFileFingerprint: fileFingerprint != nil,
            isDocumentEdited: isDocumentEdited || hasPendingTextEdit,
            isComposingIME: primaryWindowController?.textView.hasMarkedText() == true,
            isSaveInFlight: isAutosaveInFlight,
            isAutomatedBenchMode: Self.isAutomatedBenchMode && !allowAutosaveInAutomatedTests
        )
        guard eligible else { return }

        let delay = max(0.05, autosaveIdleDelayOverride ?? autosavePolicy.idleDelaySeconds)
        let delayNs = UInt64(delay * 1_000_000_000)
        autosaveTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: delayNs)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.autosaveTask = nil
            self.performSilentAutosave()
        }
    }

    private func performSilentAutosave() {
        guard !isClosed else { return }
        let eligible = autosavePolicy.shouldScheduleAutosave(
            autosaveEnabled: preferencesStore.load().autosaveEnabled,
            hasFileURL: fileURL != nil,
            hasFileFingerprint: fileFingerprint != nil,
            isDocumentEdited: isDocumentEdited || hasPendingTextEdit,
            isComposingIME: primaryWindowController?.textView.hasMarkedText() == true,
            isSaveInFlight: isAutosaveInFlight,
            isAutomatedBenchMode: Self.isAutomatedBenchMode && !allowAutosaveInAutomatedTests
        )
        guard eligible, let targetURL = fileURL, let expectedFingerprint = fileFingerprint else { return }

        let snapshotRevision = editRevision
        let textToSave = currentText
        if textToSave == initialText {
            hasPendingTextEdit = false
            return
        }
        let metadataSnapshot = textMetadata
        let gate = AtomicSaveCancellationGate()
        activeAutosaveGate = gate
        isAutosaveInFlight = true

        let writeTask = Task<Void, Never> { @MainActor [weak self] in
            let result: Result<FileSaveOutcome, Error> = await Task.detached(priority: .utility) {
                do {
                    let outcome = try AtomicFileWriter.save(
                        text: textToSave,
                        metadata: metadataSnapshot,
                        to: targetURL,
                        expectedFingerprint: expectedFingerprint,
                        cancellationGate: gate
                    )
                    return .success(outcome)
                } catch {
                    return .failure(error)
                }
            }.value

            guard let self else { return }
            self.isAutosaveInFlight = false
            self.activeAutosaveWriteTask = nil
            if self.activeAutosaveGate === gate {
                self.activeAutosaveGate = nil
            }
            let shouldDrainExternalRead = self.needsAnotherExternalRead
            if shouldDrainExternalRead {
                self.needsAnotherExternalRead = false
            }

            switch result {
            case .failure(let error):
                if let saveError = error as? FileSaveError, case .cancelled = saveError {
                    if shouldDrainExternalRead && !self.isClosed {
                        self.handleExternalFileChangeEvent()
                    }
                    return
                }
                guard !self.isClosed else { return }
                self.autosavePolicy.suspendForExternalConflict()
                if let saveError = error as? FileSaveError, case .externalModificationDetected = saveError {
                    if shouldDrainExternalRead {
                        self.handleExternalFileChangeEvent()
                    }
                    return
                }
                fputs("Sutto autosave failed: \(error)\n", stderr)
            case .success(let outcome):
                self.fileFingerprint = outcome.fingerprint
                self.fileModificationDate = outcome.fingerprint.modificationDate
                self.textMetadata = outcome.updatedMetadata
                self.initialText = textToSave
                guard !self.isClosed, !self.windowControllers.isEmpty, self.fileURL == targetURL else { return }

                if self.editRevision == snapshotRevision {
                    self.hasPendingTextEdit = false
                    if self.primaryWindowController?.textView.hasMarkedText() != true {
                        self.primaryWindowController?.textView.breakUndoCoalescing()
                    }
                    self.updateChangeCount(.changeCleared)
                    self.clearRecoveryDraft()
                } else {
                    let divergesFromDisk = (self.currentText != textToSave)
                    self.hasPendingTextEdit = divergesFromDisk
                    if divergesFromDisk && !self.isDocumentEdited {
                        self.updateChangeCount(.changeDone)
                    }
                    if divergesFromDisk {
                        self.scheduleAutosaveIfNeeded()
                    }
                }
                if shouldDrainExternalRead {
                    self.handleExternalFileChangeEvent()
                }
            }
        }
        activeAutosaveWriteTask = writeTask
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
        if recoveryTask != nil {
            return
        }
        let delay: TimeInterval = min(1.0, max(0.05, 5.0 - elapsed))
        let delayNs = UInt64(delay * 1_000_000_000)
        recoveryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: delayNs)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.handleRecoveryTimerFired()
        }
    }

    private func handleRecoveryTimerFired() {
        recoveryTask?.cancel()
        recoveryTask = nil
        let now = Date()
        let sinceFirst = now.timeIntervalSince(firstPendingRecoveryDate ?? now)
        let sinceLast = now.timeIntervalSince(lastPendingEditDate ?? now)
        if sinceLast < 0.95 && sinceFirst < 4.95 {
            let nextDelay = min(max(0.05, 1.0 - sinceLast), max(0.05, 5.0 - sinceFirst))
            let delayNs = UInt64(nextDelay * 1_000_000_000)
            recoveryTask = Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(nanoseconds: delayNs)
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                self.handleRecoveryTimerFired()
            }
            return
        }
        persistRecoveryDraftIfNeeded()
    }

    private var needsRecoveryRetryAfterIME = false

    public func applyStagedMetadata(_ metadata: TextMetadata) {
        textMetadata = metadata
    }

    public func scheduleInitialRecoveryDraftForStagedInput() {
        guard !Self.isAutomatedBenchMode, isDocumentEdited else { return }
        persistRecoveryDraftIfNeeded(synchronous: false)
    }

    public func persistRecoveryDraftIfNeeded(synchronous: Bool = false) {
        recoveryTask?.cancel()
        recoveryTask = nil
        firstPendingRecoveryDate = nil
        lastPendingEditDate = nil

        if Self.isAutomatedBenchMode || isReadOnlyEncodingInspection {
            return
        }

        guard isDocumentEdited else {
            if synchronous {
                recoveryStore.removeDraft(id: documentID)
            } else {
                recoveryStore.removeDraftAsync(id: documentID)
            }
            return
        }
        if primaryWindowController?.textView.hasMarkedText() == true {
            needsRecoveryRetryAfterIME = true
            if synchronous {
                recoveryStore.flushPendingOperations()
            }
            return
        }
        needsRecoveryRetryAfterIME = false
        let text = currentText
        if fileURL == nil && text.isEmpty {
            if synchronous {
                recoveryStore.removeDraft(id: documentID)
            } else {
                recoveryStore.removeDraftAsync(id: documentID)
            }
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
        if synchronous {
            do {
                try recoveryStore.saveDraft(draft)
            } catch {
                fputs("Sutto recovery save failed: \(error)\n", stderr)
            }
        } else {
            recoveryStore.saveDraftAsync(draft)
        }
    }

    public func clearRecoveryDraft(synchronous: Bool = false) {
        recoveryTask?.cancel()
        recoveryTask = nil
        firstPendingRecoveryDate = nil
        lastPendingEditDate = nil
        if synchronous {
            recoveryStore.removeDraft(id: documentID)
        } else {
            recoveryStore.removeDraftAsync(id: documentID)
        }
    }

    public override func close() {
        isClosed = true
        pendingSaveRequest = nil
        fileWatcher?.stop()
        fileWatcher = nil
        cancelPendingAndInFlightAutosave()
        observerBag.invalidateAll()
        clearRecoveryDraft(synchronous: true)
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
