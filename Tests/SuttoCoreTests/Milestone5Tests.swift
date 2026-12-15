import Darwin
import Foundation
import SuttoCore
import Testing

@Suite("v1.5.0 AppPreferences, AutosavePolicy, CancellationGate, and MediaAttachmentPolicy")
struct Milestone5Tests {
    @Test("AppPreferences defaults and round-trip persistence")
    func preferencesPersistence() {
        let suite = "sutto.test.prefs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = AppPreferencesStore(defaults: defaults)
        #expect(store.load() == .defaults)
        #expect(store.load().appearance == .system)
        #expect(store.load().autosaveEnabled == true)
        #expect(store.load().loadRemoteMediaEnabled == true)

        let custom = AppPreferences(
            appearance: .dark,
            autosaveEnabled: false,
            loadRemoteMediaEnabled: false
        )
        store.save(custom)
        #expect(store.load() == custom)
    }

    @Test("AutosavePolicy gates on fileURL, fingerprint, IME, bench mode, and conflict suspension")
    func autosavePolicyGating() {
        var policy = AutosavePolicy(idleDelaySeconds: 1.5)
        // Untitled document is never autosaved
        #expect(policy.shouldScheduleAutosave(
            autosaveEnabled: true, hasFileURL: false, hasFileFingerprint: false,
            isDocumentEdited: true, isComposingIME: false, isSaveInFlight: false, isAutomatedBenchMode: false
        ) == false)

        // Missing fingerprint refuses autosave
        #expect(policy.shouldScheduleAutosave(
            autosaveEnabled: true, hasFileURL: true, hasFileFingerprint: false,
            isDocumentEdited: true, isComposingIME: false, isSaveInFlight: false, isAutomatedBenchMode: false
        ) == false)

        // Saved dirty document with fingerprint and IME off is eligible
        #expect(policy.shouldScheduleAutosave(
            autosaveEnabled: true, hasFileURL: true, hasFileFingerprint: true,
            isDocumentEdited: true, isComposingIME: false, isSaveInFlight: false, isAutomatedBenchMode: false
        ) == true)

        // IME composing holds autosave
        #expect(policy.shouldScheduleAutosave(
            autosaveEnabled: true, hasFileURL: true, hasFileFingerprint: true,
            isDocumentEdited: true, isComposingIME: true, isSaveInFlight: false, isAutomatedBenchMode: false
        ) == false)

        // External conflict suspends autosave until cleared
        policy.suspendForExternalConflict()
        #expect(policy.shouldScheduleAutosave(
            autosaveEnabled: true, hasFileURL: true, hasFileFingerprint: true,
            isDocumentEdited: true, isComposingIME: false, isSaveInFlight: false, isAutomatedBenchMode: false
        ) == false)

        policy.clearExternalConflictSuspension()
        #expect(policy.shouldScheduleAutosave(
            autosaveEnabled: true, hasFileURL: true, hasFileFingerprint: true,
            isDocumentEdited: true, isComposingIME: false, isSaveInFlight: false, isAutomatedBenchMode: false
        ) == true)
    }

    @Test("AtomicSaveCancellationGate aborts stale save before disk replacement")
    func cancellationGatePreventsStaleOverwrite() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-gate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("doc.md")
        try "Original A\n".write(to: file, atomically: true, encoding: .utf8)
        let fp = try FileFingerprint.read(from: file)

        let gate = AtomicSaveCancellationGate()
        #expect(gate.cancel() == true)
        #expect(gate.tryEnterCommit() == false)

        do {
            _ = try AtomicFileWriter.save(
                text: "Discarded AB\n",
                metadata: TextMetadata(),
                to: file,
                expectedFingerprint: fp,
                cancellationGate: gate
            )
            Issue.record("Expected cancelled save error")
        } catch let err as FileSaveError {
            #expect(err == .cancelled)
        }
        #expect((try String(contentsOf: file, encoding: .utf8)) == "Original A\n")

        let commitGate = AtomicSaveCancellationGate()
        #expect(commitGate.tryEnterCommit() == true)
        #expect(commitGate.cancel() == false)
    }

    @Test("MediaAttachmentPolicy classifies text/source types, round-trips tricky filenames, rejects FIFOs and empty prefixes")
    func mediaAttachmentAndSecurity() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-media-\(UUID().uuidString)", isDirectory: true)
        let subDir = tempDir.appendingPathComponent("images", isDirectory: true)
        let outsideDir = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-outside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            try? FileManager.default.removeItem(at: outsideDir)
        }

        let docURL = tempDir.appendingPathComponent("notes.md")
        let insideImg = subDir.appendingPathComponent("demo (1).png")
        let insideVid = subDir.appendingPathComponent("clip.mp4")
        let colonImg = subDir.appendingPathComponent("a:b.png")
        let entityImg = subDir.appendingPathComponent("Q&amp;A.png")
        let japaneseImg = subDir.appendingPathComponent("スクリーンショット.png")
        let outsideImg = outsideDir.appendingPathComponent("secret.png")
        let fifoImg = subDir.appendingPathComponent("pipe.png")

        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: insideImg)
        try Data([0x00, 0x00, 0x00, 0x18]).write(to: insideVid)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: colonImg)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: entityImg)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: japaneseImg)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: outsideImg)
        #expect(mkfifo(fifoImg.path, 0o600) == 0)

        // Classification covers media + broad text/source documents
        #expect(MediaAttachmentPolicy.classify(url: insideImg) == .image)
        #expect(MediaAttachmentPolicy.classify(url: insideVid) == .video)
        #expect(MediaAttachmentPolicy.classify(url: docURL) == .document)
        #expect(MediaAttachmentPolicy.classify(url: tempDir.appendingPathComponent("index.html")) == .document)
        #expect(MediaAttachmentPolicy.classify(url: tempDir.appendingPathComponent("style.css")) == .document)
        #expect(MediaAttachmentPolicy.classify(url: tempDir.appendingPathComponent("main.go")) == .document)
        #expect(MediaAttachmentPolicy.classify(url: tempDir.appendingPathComponent("script.rb")) == .document)
        #expect(MediaAttachmentPolicy.classify(url: tempDir.appendingPathComponent("archive.zip")) == .unsupported)

        let snippet = MediaAttachmentPolicy.markdownSnippet(for: [insideImg, insideVid], relativeTo: docURL)
        #expect(snippet == "![demo (1)](images/demo%20%281%29.png)\n[clip.mp4](images/clip.mp4)")

        // Non-ASCII Japanese filename stays human-readable in Markdown AND resolves cleanly
        let jpPath = MediaAttachmentPolicy.markdownPath(for: japaneseImg, relativeTo: docURL)
        #expect(jpPath == "images/スクリーンショット.png")
        #expect(MediaAttachmentPolicy.resolveAuthorizedLocalMedia(
            rawSource: jpPath, documentDirectory: tempDir, allowedDroppedURLs: []
        )?.fileURL == japaneseImg.resolvingSymlinksInPath().standardizedFileURL)

        // Tricky filenames with ':' and '&amp;' survive Markdown render -> attribute -> local resolver
        for tricky in [colonImg, entityImg] {
            let md = MediaAttachmentPolicy.markdownSnippet(for: [tricky], relativeTo: docURL)
            let rendered = MarkdownRenderer.render(md, settings: .defaults)
            #expect(rendered.blocks.first?.hasMedia == true)
            let html = rendered.blocks.first?.html ?? ""
            let needle = "data-media-src=\""
            let start = try #require(html.range(of: needle)?.upperBound)
            let end = try #require(html[start...].firstIndex(of: "\""))
            let extracted = String(html[start..<end])
            let resolved = MediaAttachmentPolicy.resolveAuthorizedLocalMedia(
                rawSource: extracted, documentDirectory: tempDir, allowedDroppedURLs: []
            )
            #expect(resolved?.fileURL == tricky.resolvingSymlinksInPath().standardizedFileURL)
            #expect((resolved?.inode ?? 0) != 0)
        }

        // Empty-path fragment/query refs must NEVER resolve local files
        #expect(MediaAttachmentPolicy.resolveAuthorizedLocalMedia(
            rawSource: "#images/clip.mp4", documentDirectory: tempDir, allowedDroppedURLs: []
        ) == nil)
        #expect(MediaAttachmentPolicy.resolveAuthorizedLocalMedia(
            rawSource: "?images/clip.mp4", documentDirectory: tempDir, allowedDroppedURLs: []
        ) == nil)

        // Named pipe (FIFO) is rejected immediately without blocking
        #expect(MediaAttachmentPolicy.resolveAuthorizedLocalMedia(
            rawSource: "images/pipe.png", documentDirectory: tempDir, allowedDroppedURLs: []
        ) == nil)

        // Traversal outside documentDirectory is REJECTED unless explicitly dropped
        let relOutside = MediaAttachmentPolicy.markdownPath(for: outsideImg, relativeTo: docURL)
        #expect(MediaAttachmentPolicy.resolveAuthorizedLocalMedia(
            rawSource: relOutside, documentDirectory: tempDir, allowedDroppedURLs: []
        ) == nil)

        let canonicalOutside = outsideImg.resolvingSymlinksInPath().standardizedFileURL
        let droppedResolved = MediaAttachmentPolicy.resolveAuthorizedLocalMedia(
            rawSource: relOutside, documentDirectory: tempDir, allowedDroppedURLs: [canonicalOutside]
        )
        #expect(droppedResolved?.fileURL == canonicalOutside)

        // Remote URLs rejected by local resolver, accepted only for https by remote resolver
        #expect(MediaAttachmentPolicy.resolveAuthorizedLocalMedia(
            rawSource: "https://example.com/a.png", documentDirectory: tempDir, allowedDroppedURLs: []
        ) == nil)
        #expect(MediaAttachmentPolicy.isAllowedRemoteHTTPSMediaURL("https://example.com/demo.mp4")?.1 == .video)
        #expect(MediaAttachmentPolicy.isAllowedRemoteHTTPSMediaURL("https://example.com/pic.png")?.1 == .image)
        #expect(MediaAttachmentPolicy.isAllowedRemoteHTTPSMediaURL("http://example.com/pic.png") == nil)

        // PreviewSecurityPolicy allows opaque hex doc-media tokens and toggles CSP cleanly
        #expect(PreviewSecurityPolicy.isAllowedAssetPath("/doc-media/0123456789abcdef") == true)
        #expect(PreviewSecurityPolicy.isAllowedAssetPath("/doc-media/../etc/passwd") == false)
        let cspBoth = PreviewSecurityPolicy.contentSecurityPolicy(nonce: "n1", allowLocalMedia: true, allowRemoteMedia: true)
        #expect(cspBoth.contains("img-src sutto-asset: https:"))
        #expect(cspBoth.contains("media-src sutto-asset: https:"))
        #expect(cspBoth.contains("connect-src 'none'"))
    }

    @Test("MediaByteRange parses explicit, open-ended, suffix, multi-range, unsatisfiable, and malformed headers")
    func byteRangeParsing() {
        #expect(MediaByteRange.parse("bytes=0-1", totalSize: 100) == .range(start: 0, end: 1))
        #expect(MediaByteRange.parse("bytes=10-", totalSize: 100) == .range(start: 10, end: 99))
        #expect(MediaByteRange.parse("bytes=-25", totalSize: 100) == .range(start: 75, end: 99))
        #expect(MediaByteRange.parse("bytes=-500", totalSize: 100) == .range(start: 0, end: 99))
        #expect(MediaByteRange.parse("bytes=50-9999", totalSize: 100) == .range(start: 50, end: 99))
        #expect(MediaByteRange.parse("bytes=0-1, 5-6", totalSize: 100) == .range(start: 0, end: 1))
        #expect(MediaByteRange.parse("bytes=100-120", totalSize: 100) == .unsatisfiable)
        #expect(MediaByteRange.parse("bytes=-0", totalSize: 100) == .unsatisfiable)
        #expect(MediaByteRange.parse("bytes=0-0", totalSize: 0) == .unsatisfiable)
        // Inverted or malformed headers return nil (RFC 9110: ignore header)
        #expect(MediaByteRange.parse("bytes=20-10", totalSize: 100) == nil)
        #expect(MediaByteRange.parse("bytes=abc-def", totalSize: 100) == nil)
        #expect(MediaByteRange.parse("items=0-10", totalSize: 100) == nil)
        #expect(MediaByteRange.parse("bytes=-", totalSize: 100) == nil)
    }

    @Test("MarkdownRenderer emits hasMedia bit and data attributes safely")
    func markdownMediaAttributesSafety() {
        let md = """
        Plain paragraph with no media at all.

        ![Photo](images/pic.png)

        [Clip](videos/demo.mp4)

        [Evil](javascript:alert(1))

        [File](file:///etc/passwd)
        """
        let rendered = MarkdownRenderer.render(md, settings: .defaults)
        #expect(rendered.blocks.count == 5)
        #expect(rendered.blocks[0].hasMedia == false)
        #expect(rendered.blocks[1].hasMedia == true)
        #expect(rendered.blocks[2].hasMedia == true)
        #expect(rendered.blocks[3].hasMedia == false)
        #expect(rendered.blocks[4].hasMedia == false)

        let html = rendered.blocks.map(\.html).joined(separator: "\n")
        #expect(html.contains("data-media-src=\"images/pic.png\""))
        #expect(html.contains("data-local-href=\"videos/demo.mp4\""))
        #expect(!html.contains("data-local-href=\"javascript:"))
        #expect(!html.contains("data-local-href=\"file:"))
    }
}
