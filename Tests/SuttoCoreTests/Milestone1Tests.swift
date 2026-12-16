import Darwin
import Foundation
import Testing
@testable import SuttoCore

@Suite("DocumentCodec lossless round-trip and UTF-8 validation")
struct DocumentCodecTests {
    @Test("Preserves UTF-8 BOM, CRLF, Japanese, and emoji byte-for-byte")
    func bomAndCRLFRoundTrip() throws {
        let original = "\u{FEFF}# 見出し 🎉\r\n日本語の段落です。\r\n絵文字 👨‍👩‍👧‍👦 と ASCII\r\n"
        let raw = Data(original.utf8)

        let decoded = try DocumentCodec.decode(raw)
        #expect(decoded.metadata.hasUTF8BOM == true)
        #expect(decoded.metadata.lineEnding == .crlf)
        #expect(!decoded.text.contains("\r"))
        #expect(decoded.text.hasPrefix("# 見出し 🎉\n"))

        let reencoded = DocumentCodec.encode(decoded.text, metadata: decoded.metadata)
        #expect(reencoded == raw)
    }

    @Test("Handles non-zero-indexed Data slice with UTF-8 BOM")
    func dataSliceWithBOM() throws {
        var bytes: [UInt8] = [0x00, 0x00, 0xEF, 0xBB, 0xBF]
        bytes.append(contentsOf: "hello\n".utf8)
        let full = Data(bytes)
        let slice = full[2...]
        #expect(slice.startIndex == 2)

        let decoded = try DocumentCodec.decode(slice)
        #expect(decoded.metadata.hasUTF8BOM == true)
        #expect(decoded.text == "hello\n")
        #expect(DocumentCodec.encode(decoded.text, metadata: decoded.metadata) == Data(slice))
    }

    @Test("Preserves CR-only and absence of trailing newline on LF and CRLF files")
    func crOnlyAndNoTrailingNewlineRoundTrip() throws {
        let rawLF = Data("第一行\n第二行（末尾改行なし）".utf8)
        let decodedLF = try DocumentCodec.decode(rawLF)
        #expect(decodedLF.metadata.hasUTF8BOM == false)
        #expect(decodedLF.metadata.lineEnding == .lf)
        #expect(DocumentCodec.encode(decodedLF.text, metadata: decodedLF.metadata) == rawLF)

        let rawCRLF = Data("line 1\r\nline 2".utf8)
        let decodedCRLF = try DocumentCodec.decode(rawCRLF)
        #expect(decodedCRLF.metadata.lineEnding == .crlf)
        #expect(DocumentCodec.encode(decodedCRLF.text, metadata: decodedCRLF.metadata) == rawCRLF)

        let rawCR = Data("one\rtwo\rthree".utf8)
        let decodedCR = try DocumentCodec.decode(rawCR)
        #expect(decodedCR.metadata.lineEnding == .cr)
        #expect(DocumentCodec.encode(decodedCR.text, metadata: decodedCR.metadata) == rawCR)
    }

    @Test("Normalizes pasted CRLF/CR on encode so CRLF files never get CRCRLF and LF files stay LF")
    func pastedLineEndingsNormalized() {
        let crlfMeta = TextMetadata(hasUTF8BOM: false, lineEnding: .crlf)
        let encodedCRLF = DocumentCodec.encode("a\nb\r\nc\rd\n", metadata: crlfMeta)
        #expect(encodedCRLF == Data("a\r\nb\r\nc\r\nd\r\n".utf8))

        let lfMeta = TextMetadata(hasUTF8BOM: false, lineEnding: .lf)
        let encodedLF = DocumentCodec.encode("a\nb\r\nc\rd\n", metadata: lfMeta)
        #expect(encodedLF == Data("a\nb\nc\nd\n".utf8))
    }

    @Test("Preserves mixed line endings on untouched lines and prevents CR+LF fusion")
    func mixedLineEndingsAndCRLFusionPrevention() throws {
        let raw = Data("alpha\r\nbeta\ngamma\r\ndelta\nepsilon".utf8)
        let decoded = try DocumentCodec.decode(raw)
        #expect(decoded.metadata.lineEnding == .mixed)
        #expect(DocumentCodec.encode(decoded.text, metadata: decoded.metadata) == raw)

        let editedSingle = decoded.text.replacingOccurrences(of: "beta", with: "BETA")
        let savedSingle = DocumentCodec.encode(editedSingle, metadata: decoded.metadata)
        #expect(String(decoding: savedSingle, as: UTF8.self) == "alpha\r\nBETA\ngamma\r\ndelta\nepsilon")

        let editedDisjoint = decoded.text
            .replacingOccurrences(of: "alpha", with: "ALPHA")
            .replacingOccurrences(of: "delta", with: "DELTA")
        let savedDisjoint = DocumentCodec.encode(editedDisjoint, metadata: decoded.metadata)
        #expect(String(decoding: savedDisjoint, as: UTF8.self) == "ALPHA\r\nbeta\ngamma\r\nDELTA\nepsilon")

        let crMixed = Data("a\rb\nc\n".utf8)
        let decodedCRMixed = try DocumentCodec.decode(crMixed)
        let deletedB = decodedCRMixed.text.replacingOccurrences(of: "b", with: "")
        let encodedDeletedB = DocumentCodec.encode(deletedB, metadata: decodedCRMixed.metadata)
        let reparsed = try DocumentCodec.decode(encodedDeletedB)
        #expect(reparsed.text == "a\n\nc\n")
    }

    @Test("Rejects invalid UTF-8 bytes including truncated tail without U+FFFD substitution")
    func rejectsInvalidUTF8() {
        let invalidBytes = Data([0x48, 0x65, 0x6C, 0x6C, 0x6F, 0x20, 0xFF, 0xFE, 0x0A])
        #expect(throws: DocumentCodecError.invalidUTF8(byteOffset: 6)) {
            _ = try DocumentCodec.decode(invalidBytes)
        }

        let overlongUTF8 = Data([0xC0, 0xAF])
        #expect(throws: DocumentCodecError.invalidUTF8(byteOffset: 0)) {
            _ = try DocumentCodec.decode(overlongUTF8)
        }

        let surrogateUTF8 = Data([0xED, 0xA0, 0x80])
        #expect(throws: DocumentCodecError.invalidUTF8(byteOffset: 0)) {
            _ = try DocumentCodec.decode(surrogateUTF8)
        }

        let truncatedAtEOF = Data([0x61, 0xE3, 0x81])
        #expect(throws: DocumentCodecError.invalidUTF8(byteOffset: 1)) {
            _ = try DocumentCodec.decode(truncatedAtEOF)
        }
    }

    @Test("Handles empty file with and without BOM")
    func emptyFiles() throws {
        let empty = try DocumentCodec.decode(Data())
        #expect(empty.text == "")
        #expect(empty.metadata.hasUTF8BOM == false)
        #expect(DocumentCodec.encode(empty.text, metadata: empty.metadata).isEmpty)

        let bomOnly = Data([0xEF, 0xBB, 0xBF])
        let decodedBOM = try DocumentCodec.decode(bomOnly)
        #expect(decodedBOM.text == "")
        #expect(decodedBOM.metadata.hasUTF8BOM == true)
        #expect(DocumentCodec.encode(decodedBOM.text, metadata: decodedBOM.metadata) == bomOnly)
    }
}

@Suite("AtomicFileWriter safety, symlinks, permissions, and conflict detection")
struct AtomicFileWriterTests {
    @Test("Detects external file modification and external deletion")
    func detectsExternalModificationAndDeletion() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("note.md")
        try Data("Initial content\n".utf8).write(to: fileURL)
        let loadedFingerprint = try FileFingerprint.read(from: fileURL)

        let externalData = Data("Modified by external editor\n".utf8)
        try externalData.write(to: fileURL)

        var caughtExternalConflict = false
        do {
            _ = try AtomicFileWriter.save(
                text: "My unsaved edit\n",
                metadata: TextMetadata(),
                to: fileURL,
                expectedFingerprint: loadedFingerprint
            )
        } catch FileSaveError.externalModificationDetected(let fp) {
            caughtExternalConflict = (fp != nil)
        }
        #expect(caughtExternalConflict == true)
        #expect(try Data(contentsOf: fileURL) == externalData)

        try FileManager.default.removeItem(at: fileURL)
        var caughtDeletion = false
        do {
            _ = try AtomicFileWriter.save(
                text: "My unsaved edit\n",
                metadata: TextMetadata(),
                to: fileURL,
                expectedFingerprint: loadedFingerprint
            )
        } catch FileSaveError.externalModificationDetected(let fp) {
            caughtDeletion = (fp == nil)
        }
        #expect(caughtDeletion == true)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test("Preserves symlink and updates target file atomically")
    func preservesSymlink() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-sym-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let targetURL = dir.appendingPathComponent("real.md")
        let linkURL = dir.appendingPathComponent("link.md")
        try Data("original\n".utf8).write(to: targetURL)
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: targetURL)

        let fp = try FileFingerprint.read(from: linkURL.resolvingSymlinksInPath())
        _ = try AtomicFileWriter.save(
            text: "updated via symlink\n",
            metadata: TextMetadata(),
            to: linkURL,
            expectedFingerprint: fp
        )

        let attrs = try FileManager.default.attributesOfItem(atPath: linkURL.path)
        #expect(attrs[.type] as? FileAttributeType == .typeSymbolicLink)
        #expect(try Data(contentsOf: targetURL) == Data("updated via symlink\n".utf8))
    }

    @Test("Preserves POSIX permissions and extended attributes on replace")
    func preservesPermissionsAndXattrs() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-attr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("secret.md")
        try Data("before\n".utf8).write(to: fileURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        let xattrVal = Array("sutto-tag".utf8)
        #expect(setxattr(fileURL.path, "com.sutto.test", xattrVal, xattrVal.count, 0, 0) == 0)

        let fp = try FileFingerprint.read(from: fileURL)
        _ = try AtomicFileWriter.save(
            text: "after\n",
            metadata: TextMetadata(),
            to: fileURL,
            expectedFingerprint: fp
        )

        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)

        var buf = [UInt8](repeating: 0, count: 64)
        let len = getxattr(fileURL.path, "com.sutto.test", &buf, buf.count, 0, 0)
        #expect(len == xattrVal.count)
        #expect(Array(buf.prefix(len)) == xattrVal)
    }

    @Test("Preserves original file intact when directory is read-only")
    func preservesOriginalOnWriteFailure() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-ro-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }

        let fileURL = dir.appendingPathComponent("locked.md")
        let original = Data("Safe original\n".utf8)
        try original.write(to: fileURL)
        let fp = try FileFingerprint.read(from: fileURL)

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)

        var caughtWriteFailed = false
        do {
            _ = try AtomicFileWriter.save(
                text: "Attempted overwrite\n",
                metadata: TextMetadata(),
                to: fileURL,
                expectedFingerprint: fp
            )
        } catch FileSaveError.writeFailed {
            caughtWriteFailed = true
        }
        #expect(caughtWriteFailed == true)
        #expect(try Data(contentsOf: fileURL) == original)
    }

    @Test("Atomically saves and re-baselines metadata across multiple edits")
    func atomicSaveRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-ok-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("doc.md")
        let meta = TextMetadata(hasUTF8BOM: true, lineEnding: .crlf)
        let outcome = try AtomicFileWriter.save(
            text: "行1\n行2",
            metadata: meta,
            to: fileURL,
            expectedFingerprint: nil
        )
        let diskBytes = try Data(contentsOf: fileURL)
        #expect(diskBytes == Data("\u{FEFF}行1\r\n行2".utf8))
        #expect(outcome.bytesWritten == diskBytes.count)

        let secondOutcome = try AtomicFileWriter.save(
            text: "行1\n行2\n行3",
            metadata: outcome.updatedMetadata,
            to: fileURL,
            expectedFingerprint: outcome.fingerprint
        )
        #expect(secondOutcome.fingerprint != outcome.fingerprint)
        #expect(try Data(contentsOf: fileURL) == Data("\u{FEFF}行1\r\n行2\r\n行3".utf8))
    }
}

@Suite("RecoveryDraftStore crash recovery lifecycle")
struct RecoveryDraftStoreTests {
    @Test("Persists, updates in place, sweeps orphan temp files, and removes drafts cleanly")
    func recoveryLifecycle() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-rec-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = RecoveryDraftStore(directoryURL: dir)
        let id = UUID()
        let firstDraft = RecoveryDraft(
            id: id,
            originalFilePath: "/tmp/example.md",
            text: "初版の下書き",
            metadata: TextMetadata(hasUTF8BOM: false, lineEnding: .crlf),
            fingerprint: nil
        )
        try store.saveDraft(firstDraft)

        let secondDraft = RecoveryDraft(
            id: id,
            originalFilePath: "/tmp/example.md",
            text: "更新後の下書き 🎉",
            metadata: TextMetadata(hasUTF8BOM: false, lineEnding: .crlf),
            fingerprint: nil
        )
        try store.saveDraft(secondDraft)

        let orphanTemp = dir.appendingPathComponent(".tmp-orphan.json")
        try Data("partial".utf8).write(to: orphanTemp)
        let corruptDraft = dir.appendingPathComponent("corrupt.json")
        try Data("{bad json".utf8).write(to: corruptDraft)

        let loaded = store.loadAllDrafts()
        #expect(loaded.count == 1)
        #expect(loaded[0].id == id)
        #expect(loaded[0].text == "更新後の下書き 🎉")
        #expect(!FileManager.default.fileExists(atPath: orphanTemp.path))
        #expect(!FileManager.default.fileExists(atPath: corruptDraft.path))

        #expect(store.removeDraft(id: id) == true)
        #expect(store.loadAllDrafts().isEmpty)
    }
}

@Suite("DisplayModeStateMachine transitions and IME deferral")
struct DisplayModeStateMachineTests {
    @Test("Follows exact Cmd+R and Shift+Cmd+R transition rules")
    func transitions() {
        var sm = DisplayModeStateMachine()
        #expect(sm.mode == .editor)

        sm.handle(.togglePreview, isComposingIME: false)
        #expect(sm.mode == .preview)

        sm.handle(.togglePreview, isComposingIME: false)
        #expect(sm.mode == .editor)

        sm.handle(.toggleSplit, isComposingIME: false)
        #expect(sm.mode == .split(previousSingle: .editor))

        sm.handle(.toggleSplit, isComposingIME: false)
        #expect(sm.mode == .editor)

        sm.handle(.togglePreview, isComposingIME: false)
        #expect(sm.mode == .preview)

        sm.handle(.toggleSplit, isComposingIME: false)
        #expect(sm.mode == .split(previousSingle: .preview))

        sm.handle(.toggleSplit, isComposingIME: false)
        #expect(sm.mode == .preview)

        sm.handle(.toggleSplit, isComposingIME: false)
        #expect(sm.mode == .split(previousSingle: .preview))

        sm.handle(.togglePreview, isComposingIME: false)
        #expect(sm.mode == .preview)
    }

    @Test("Defers mode transition during Japanese IME composition until commit")
    func defersDuringIME() {
        var sm = DisplayModeStateMachine()
        let changed = sm.handle(.togglePreview, isComposingIME: true)
        #expect(changed == false)
        #expect(sm.mode == .editor)
        #expect(sm.pendingAction == .togglePreview)

        let committed = sm.commitIMEComposition()
        #expect(committed == true)
        #expect(sm.mode == .preview)
        #expect(sm.pendingAction == nil)
    }
}

@Suite("ExtensionSettings defaults and persistence")
struct ExtensionSettingsTests {
    @Test("All extensions default to off and persist across store instances")
    func defaultsAndPersistence() {
        let suiteName = "sutto.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ExtensionSettingsStore(defaults: defaults)
        let initial = store.load()
        #expect(initial.githubAlertsEnabled == false)
        #expect(initial.texMathEnabled == false)
        #expect(initial.mermaidEnabled == false)

        store.save(ExtensionSettings(githubAlertsEnabled: true, texMathEnabled: false, mermaidEnabled: true))
        let reloaded = store.load()
        #expect(reloaded.githubAlertsEnabled == true)
        #expect(reloaded.texMathEnabled == false)
        #expect(reloaded.mermaidEnabled == true)
    }

    @Test("ExtensionSettingsStore dynamically follows activeDefaults changes after construction")
    func activeDefaultsDynamicResolution() {
        let suiteA = "sutto.test.a.\(UUID().uuidString)"
        let suiteB = "sutto.test.b.\(UUID().uuidString)"
        let defaultsA = UserDefaults(suiteName: suiteA)!
        let defaultsB = UserDefaults(suiteName: suiteB)!
        let original = ExtensionSettingsStore.activeDefaults
        defer {
            ExtensionSettingsStore.activeDefaults = original
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }

        ExtensionSettingsStore.activeDefaults = defaultsA
        let store = ExtensionSettingsStore()
        let pinned = ExtensionSettingsStore(defaults: defaultsA)
        store.save(ExtensionSettings(githubAlertsEnabled: true, texMathEnabled: false, mermaidEnabled: false))

        ExtensionSettingsStore.activeDefaults = defaultsB
        #expect(store.load().githubAlertsEnabled == false)
        #expect(pinned.load().githubAlertsEnabled == true)
        store.save(ExtensionSettings(githubAlertsEnabled: false, texMathEnabled: true, mermaidEnabled: true))
        #expect(store.load() == ExtensionSettings(githubAlertsEnabled: false, texMathEnabled: true, mermaidEnabled: true))

        ExtensionSettingsStore.activeDefaults = defaultsA
        #expect(store.load() == ExtensionSettings(githubAlertsEnabled: true, texMathEnabled: false, mermaidEnabled: false))
        #expect(pinned.load() == ExtensionSettings(githubAlertsEnabled: true, texMathEnabled: false, mermaidEnabled: false))
    }
}
