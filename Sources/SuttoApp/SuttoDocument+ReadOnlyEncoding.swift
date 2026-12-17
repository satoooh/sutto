import AppKit
import Darwin
import SuttoCore
import UniformTypeIdentifiers

struct ReadOnlySourcePin: Sendable {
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

struct ReadOnlyInspectionState: Sendable {
    var encoding: FallbackTextEncoding
    let rawData: Data
    let sourcePin: ReadOnlySourcePin?
}

extension SuttoDocument {
    static func promptReadOnlyEncodingChoice(for url: URL, rawData: Data) -> (FallbackTextEncoding, String)? {
        var selectedEncoding = DocumentCodec.suggestedFallbackEncoding(for: rawData)
        var lastFailedEncoding: FallbackTextEncoding?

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
        guard var state = readOnlyState else { return }
        guard let decoded = DocumentCodec.decodeFallback(state.rawData, encoding: encoding) else {
            // Re-apply last valid encoding so popup never displays an unapplied encoding
            primaryWindowController?.applyReadOnlyEncodingState(state.encoding)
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
        state.encoding = encoding
        readOnlyState = state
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
        let pin = fileURL.map(ReadOnlySourcePin.capture(for:))
        if let fileURL {
            self.fileURL = fileURL
        }
        readOnlyState = ReadOnlyInspectionState(encoding: encoding, rawData: rawData, sourcePin: pin)
        initialText = decoded
        documentFormat = DocumentFileFormat.detect(from: fileURL ?? URL(fileURLWithPath: fileName))
        fileFingerprint = nil
        fileWatcher?.stop()
        primaryWindowController?.loadInitialText(decoded)
        primaryWindowController?.applyReadOnlyEncodingState(encoding)
        return true
    }

    func destinationMatchesProtectedReadOnlySource(_ destinationURL: URL) -> Bool {
        if let pin = readOnlyState?.sourcePin, pin.matches(destinationURL: destinationURL) {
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
}
