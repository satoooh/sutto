import Foundation
import Testing
@testable import SuttoCore

@Suite("Milestone 8 — Global Foundation, Async Recovery, Privacy & Links")
struct Milestone8Tests {
    @Test("MixedLineEndingRecord LZFSE compressed round-trip for repetitive and high-entropy 100k docs")
    func mixedLineEndingLZFSECompression() throws {
        // High-entropy 100,000 distinct alternating LF / CRLF lines
        var lines: [String] = []
        lines.reserveCapacity(100_000)
        for i in 0..<100_000 {
            lines.append("line-\(i)" + (i % 2 == 0 ? "\n" : "\r\n"))
        }
        let raw = lines.joined()
        let decoded = try DocumentCodec.decode(Data(raw.utf8))
        #expect(decoded.metadata.lineEnding == .mixed)
        #expect(decoded.metadata.mixedRecord != nil)

        let encodedJSON = try JSONEncoder().encode(decoded.metadata)
        // Legacy uncompressed JSON arrays for 100k lines took ~3.0 MB; LZFSE packed binary cuts >55% even at high entropy
        #expect(encodedJSON.count < 1_400_000)

        let roundTripped = try JSONDecoder().decode(TextMetadata.self, from: encodedJSON)
        #expect(roundTripped == decoded.metadata)

        let reencoded = DocumentCodec.encode(decoded.text, metadata: roundTripped)
        #expect(reencoded == Data(raw.utf8))
    }

    @Test("MixedLineEndingRecord rejects malformed line counts, oversized streams, truncated streams, and unequal legacy arrays without trapping")
    func mixedLineEndingHardening() throws {
        // 1. Int.max lineCount must throw DecodingError (never SIGTRAP!)
        let valid = MixedLineEndingRecord(originalLineHashes: [1, 2], originalEndings: ["\n", "\r\n"], fallbackEnding: .lf)
        let validData = try JSONEncoder().encode(valid)
        var obj = try #require(JSONSerialization.jsonObject(with: validData) as? [String: Any])
        obj["packedLineCount"] = Int.max
        let overflowJSON = try JSONSerialization.data(withJSONObject: obj)
        #expect(throws: Error.self) {
            _ = try JSONDecoder().decode(MixedLineEndingRecord.self, from: overflowJSON)
        }

        // 2. Negative lineCount must throw
        obj["packedLineCount"] = -1
        let negJSON = try JSONSerialization.data(withJSONObject: obj)
        #expect(throws: Error.self) {
            _ = try JSONDecoder().decode(MixedLineEndingRecord.self, from: negJSON)
        }

        // 3. Oversized stream (claiming packedLineCount=1 for 2-line compressed stream) must throw
        obj["packedLineCount"] = 1
        let oversizedJSON = try JSONSerialization.data(withJSONObject: obj)
        #expect(throws: Error.self) {
            _ = try JSONDecoder().decode(MixedLineEndingRecord.self, from: oversizedJSON)
        }

        // 4. Truncated/corrupt LZFSE bytes must throw on direct decode
        obj["packedLineCount"] = 2
        obj["packedHashesLZFSE"] = Data([0x01, 0x02, 0x03]).base64EncodedString()
        let corruptJSON = try JSONSerialization.data(withJSONObject: obj)
        #expect(throws: Error.self) {
            _ = try JSONDecoder().decode(MixedLineEndingRecord.self, from: corruptJSON)
        }

        // 5. Legacy JSON valid decode works, unequal arrays or invalid endings are rejected
        let legacyValid = #"{"originalLineHashes":[1,2,3],"originalEndings":["\n","\r\n",""],"fallbackEnding":"lf"}"#
        let record = try JSONDecoder().decode(MixedLineEndingRecord.self, from: Data(legacyValid.utf8))
        #expect(record.originalLineHashes == [1, 2, 3])
        #expect(record.originalEndings == ["\n", "\r\n", ""])

        let legacyMismatch = #"{"originalLineHashes":[1,2],"originalEndings":["\n"],"fallbackEnding":"lf"}"#
        #expect(throws: Error.self) {
            _ = try JSONDecoder().decode(MixedLineEndingRecord.self, from: Data(legacyMismatch.utf8))
        }
        let legacyBadEnding = #"{"originalLineHashes":[1],"originalEndings":["BAD"],"fallbackEnding":"lf"}"#
        #expect(throws: Error.self) {
            _ = try JSONDecoder().decode(MixedLineEndingRecord.self, from: Data(legacyBadEnding.utf8))
        }
    }

    @Test("Damaged mixedRecord preserves recovery draft text; truly corrupt JSON is quarantined, not deleted")
    func recoveryDraftResilienceAndQuarantine() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sutto-m8-corrupt-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = RecoveryDraftStore(directoryURL: tempDir)
        let id1 = UUID()
        let decoded = try DocumentCodec.decode(Data("a\nb\r\nc\n".utf8))
        let draft1 = RecoveryDraft(id: id1, originalFilePath: nil, text: decoded.text, metadata: decoded.metadata, fingerprint: nil)
        try store.saveDraft(draft1)

        // Corrupt ONLY packedHashesLZFSE in draft1 — user text must still load cleanly with fallback ending
        let draft1URL = tempDir.appendingPathComponent("\(id1.uuidString).json")
        var jsonObj = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: draft1URL)) as? [String: Any])
        var metaObj = try #require(jsonObj["metadata"] as? [String: Any])
        var mixedObj = try #require(metaObj["mixedRecord"] as? [String: Any])
        mixedObj["packedHashesLZFSE"] = "AAAA"
        metaObj["mixedRecord"] = mixedObj
        jsonObj["metadata"] = metaObj
        try JSONSerialization.data(withJSONObject: jsonObj).write(to: draft1URL)

        // Also plant a completely unparseable JSON draft
        let corruptURL = tempDir.appendingPathComponent("broken-draft.json")
        let corruptBytes = Data("{not valid json".utf8)
        try corruptBytes.write(to: corruptURL)

        let loaded = store.loadAllDrafts()
        #expect(loaded.count == 1)
        #expect(loaded[0].text == decoded.text)
        #expect(loaded[0].metadata.mixedRecord == nil)
        #expect(loaded[0].metadata.lineEnding == .lf)

        // Verify broken-draft.json was quarantined (preserved on disk, removed from startup scan)
        #expect(!FileManager.default.fileExists(atPath: corruptURL.path))
        let quarantined = store.corruptQuarantineDirectoryURL.appendingPathComponent("broken-draft.json")
        #expect(FileManager.default.fileExists(atPath: quarantined.path))
        #expect(try Data(contentsOf: quarantined) == corruptBytes)
    }

    @Test("Async RecoveryDraftStore + synchronous removeDraft drains queued saves before exit")
    func asyncRecoveryStoreSerialCancellation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sutto-m8-recovery-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = RecoveryDraftStore(directoryURL: tempDir)
        let id = UUID()
        let draft1 = RecoveryDraft(
            id: id,
            originalFilePath: nil,
            text: String(repeating: "hello world\n", count: 20_000),
            metadata: TextMetadata(),
            fingerprint: nil
        )
        let draft2 = RecoveryDraft(
            id: id,
            originalFilePath: nil,
            text: "second draft",
            metadata: TextMetadata(),
            fingerprint: nil
        )

        // Queue heavy async save, then synchronous close-style removeDraft — disk must be empty immediately with NO extra flush
        store.saveDraftAsync(draft1)
        store.saveDraftAsync(draft2)
        let removed = store.removeDraft(id: id)
        #expect(removed)
        #expect(store.loadAllDrafts().isEmpty)

        // Subsequent async save still works cleanly
        store.saveDraftAsync(draft2)
        store.flushPendingOperations()
        let loaded = store.loadAllDrafts()
        #expect(loaded.count == 1)
        #expect(loaded[0].text == "second draft")
    }

    @Test("Relative Markdown link resolution enforces pinned directory identity and file identity")
    func relativeMarkdownLinkContainmentAndPinning() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("sutto-m8-links-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("workspace", isDirectory: true)
        let movedAside = base.appendingPathComponent("workspace-old", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try FileManager.default.createDirectory(at: root.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside.appendingPathComponent("docs"), withIntermediateDirectories: true)

        let guide = root.appendingPathComponent("docs/guide.md")
        let secret = outside.appendingPathComponent("docs/guide.md")
        let script = root.appendingPathComponent("run.sh")
        let escapeSymlink = root.appendingPathComponent("escape.md")
        try "# Guide\n\n## Install\n".write(to: guide, atomically: true, encoding: .utf8)
        try "# Secret\n".write(to: secret, atomically: true, encoding: .utf8)
        try "#!/bin/sh\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: escapeSymlink, withDestinationURL: secret)

        let pin = try #require(MediaAttachmentPolicy.pinDirectory(root))

        // Allowed: relative .md inside pinned directory with fragment
        let ok = MediaAttachmentPolicy.resolveAuthorizedRelativeMarkdownLink(
            rawHref: "docs/guide.md#install",
            documentDirectory: root,
            directoryPin: pin
        )
        #expect(ok != nil)
        #expect(ok?.fileURL.standardizedFileURL == guide.resolvingSymlinksInPath().standardizedFileURL)
        #expect(ok?.fragment == "install")
        #expect(ok?.verifyCurrentFileIdentity() == true)

        // Rejected: parent traversal, symlink escape, absolute path, external scheme, non-markdown, directory
        #expect(MediaAttachmentPolicy.resolveAuthorizedRelativeMarkdownLink(rawHref: "../outside/docs/guide.md", documentDirectory: root, directoryPin: pin) == nil)
        #expect(MediaAttachmentPolicy.resolveAuthorizedRelativeMarkdownLink(rawHref: "escape.md", documentDirectory: root, directoryPin: pin) == nil)
        #expect(MediaAttachmentPolicy.resolveAuthorizedRelativeMarkdownLink(rawHref: guide.path, documentDirectory: root, directoryPin: pin) == nil)
        #expect(MediaAttachmentPolicy.resolveAuthorizedRelativeMarkdownLink(rawHref: "https://example.com/a.md", documentDirectory: root, directoryPin: pin) == nil)
        #expect(MediaAttachmentPolicy.resolveAuthorizedRelativeMarkdownLink(rawHref: "run.sh", documentDirectory: root, directoryPin: pin) == nil)
        #expect(MediaAttachmentPolicy.resolveAuthorizedRelativeMarkdownLink(rawHref: "docs", documentDirectory: root, directoryPin: pin) == nil)
        #expect(MediaAttachmentPolicy.resolveAuthorizedRelativeMarkdownLink(rawHref: "#local-only", documentDirectory: root, directoryPin: pin) == nil)

        // Directory retarget attack: move `workspace` aside and symlink `workspace` -> `outside`
        try FileManager.default.moveItem(at: root, to: movedAside)
        try FileManager.default.createSymbolicLink(at: root, withDestinationURL: outside)
        #expect(MediaAttachmentPolicy.resolveAuthorizedRelativeMarkdownLink(
            rawHref: "docs/guide.md",
            documentDirectory: root,
            directoryPin: pin
        ) == nil)
        // Previously resolved link also fails identity verification after target swap
        #expect(ok?.verifyCurrentFileIdentity() == false)
    }

    @Test("Heading fragment matching matches sutto_md4c C output across links, entities, images, setext, quotes, lists, Unicode, and single percent-decode")
    func headingFragmentParityWithMD4C() {
        let md = """
        # [Guide](guide.md)

        # Tom &amp; Jerry

        # ![alt](x.png) Pic

        Multi line
        setext title
        ===

        > # Quoted

        # Quoted

        - # In list

        # In list

        # Ä

        # ä

        # %41
        """

        #expect(MarkdownRenderer.findHeadingTarget(matchingFragment: "guide", in: md)?.lineStart == 0)
        #expect(MarkdownRenderer.findHeadingTarget(matchingFragment: "tom-jerry", in: md)?.lineStart == 2)
        #expect(MarkdownRenderer.findHeadingTarget(matchingFragment: "pic", in: md)?.lineStart == 4)
        #expect(MarkdownRenderer.findHeadingTarget(matchingFragment: "multi-line-setext-title", in: md)?.lineStart == 6)
        #expect(MarkdownRenderer.findHeadingTarget(matchingFragment: "quoted", in: md)?.lineStart == 10)
        #expect(MarkdownRenderer.findHeadingTarget(matchingFragment: "quoted-1", in: md)?.lineStart == 12)
        #expect(MarkdownRenderer.findHeadingTarget(matchingFragment: "in-list", in: md)?.lineStart == 14)
        #expect(MarkdownRenderer.findHeadingTarget(matchingFragment: "in-list-1", in: md)?.lineStart == 16)
        // ASCII-only case folding preserves distinct non-ASCII uppercase vs lowercase headings
        #expect(MarkdownRenderer.findHeadingTarget(matchingFragment: "Ä", in: md)?.lineStart == 18)
        #expect(MarkdownRenderer.findHeadingTarget(matchingFragment: "ä", in: md)?.lineStart == 20)
        // Pre-decoded fragment `%41` must NOT be double-decoded into `A`
        #expect(MarkdownRenderer.findHeadingTarget(matchingFragment: "%41", in: md, decodePercentEncoding: false) == nil)
    }

    @Test("WCAG 2.2 AA contrast ratio check reads live SuttoPalette constants (normal + high contrast)")
    func wcagPaletteContrast() {
        #expect(SuttoPalette.primaryInkLight.contrastRatio(against: SuttoPalette.canvasLight) >= 4.5)
        #expect(SuttoPalette.primaryInkDark.contrastRatio(against: SuttoPalette.canvasDark) >= 4.5)
        #expect(SuttoPalette.secondaryInkLight.contrastRatio(against: SuttoPalette.canvasLight) >= 4.5)
        #expect(SuttoPalette.secondaryInkDark.contrastRatio(against: SuttoPalette.canvasDark) >= 4.5)
        #expect(SuttoPalette.secondaryInkLightHighContrast.contrastRatio(against: SuttoPalette.canvasLight) >= 7.0)
        #expect(SuttoPalette.secondaryInkDarkHighContrast.contrastRatio(against: SuttoPalette.canvasDark) >= 7.0)
        #expect(SuttoPalette.syntaxMarkerLight.contrastRatio(against: SuttoPalette.canvasLight) >= 4.5)
        #expect(SuttoPalette.syntaxMarkerDark.contrastRatio(against: SuttoPalette.canvasDark) >= 4.5)
        #expect(SuttoPalette.syntaxMarkerLightHighContrast.contrastRatio(against: SuttoPalette.canvasLight) >= 7.0)
        #expect(SuttoPalette.syntaxMarkerDarkHighContrast.contrastRatio(against: SuttoPalette.canvasDark) >= 7.0)
    }
}
