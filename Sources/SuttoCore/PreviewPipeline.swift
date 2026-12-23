import Foundation

public struct EditDelta: Sendable, Equatable {
    public let utf16Location: Int
    public let utf16Length: Int
    public let replacement: String
    public let generation: UInt64

    public init(utf16Location: Int, utf16Length: Int, replacement: String, generation: UInt64) {
        self.utf16Location = utf16Location
        self.utf16Length = utf16Length
        self.replacement = replacement
        self.generation = generation
    }
}

public final class PreviewDocumentMirror {
    private let buffer: NSMutableString

    public init(initialText: String = "") {
        self.buffer = NSMutableString(string: initialText)
    }

    public var utf16Length: Int {
        buffer.length
    }

    public func replaceAll(_ text: String) {
        buffer.setString(text)
    }

    public func utf16Unit(at index: Int) -> unichar? {
        guard index >= 0, index < buffer.length else { return nil }
        return buffer.character(at: index)
    }

    public func substring(utf16Location: Int, utf16Length: Int) -> String? {
        guard utf16Location >= 0,
              utf16Length >= 0,
              utf16Location + utf16Length <= buffer.length
        else {
            return nil
        }
        return buffer.substring(with: NSRange(location: utf16Location, length: utf16Length))
    }

    @discardableResult
    public func apply(_ delta: EditDelta) -> Bool {
        let len = buffer.length
        guard delta.utf16Location >= 0,
              delta.utf16Length >= 0,
              delta.utf16Location + delta.utf16Length <= len
        else {
            return false
        }
        buffer.replaceCharacters(
            in: NSRange(location: delta.utf16Location, length: delta.utf16Length),
            with: delta.replacement
        )
        return true
    }

    public func snapshotString() -> String {
        String(buffer)
    }
}

public struct PreviewRenderOutput: Sendable, Equatable {
    public let documentID: UUID
    public let baseGeneration: UInt64
    public let generation: UInt64
    public let settings: ExtensionSettings
    public let rendered: RenderedDocument
    public let patch: BlockDiffPatch
    public let isFullRefresh: Bool
    public let renderDurationMs: Double
    public let usedIncrementalFastPath: Bool

    public init(
        documentID: UUID,
        baseGeneration: UInt64,
        generation: UInt64,
        settings: ExtensionSettings,
        rendered: RenderedDocument,
        patch: BlockDiffPatch,
        isFullRefresh: Bool,
        renderDurationMs: Double,
        usedIncrementalFastPath: Bool = false
    ) {
        self.documentID = documentID
        self.baseGeneration = baseGeneration
        self.generation = generation
        self.settings = settings
        self.rendered = rendered
        self.patch = patch
        self.isFullRefresh = isFullRefresh
        self.renderDurationMs = renderDurationMs
        self.usedIncrementalFastPath = usedIncrementalFastPath
    }
}

private struct PendingFastParagraphEdit {
    var blockIndex: Int
    var utf16Delta: Int
}

public actor PreviewPipeline {
    public static let defaultDebounceNs: UInt64 = 32_000_000
    public static let defaultMaxLatencyNs: UInt64 = 120_000_000

    public let documentID: UUID
    private let debounceNs: UInt64
    private let maxLatencyNs: UInt64

    private let mirror = PreviewDocumentMirror()
    private var active = false
    private var isComposingIME = false
    private var hasSyncedSnapshot = false
    private var needsSnapshotResync = false
    private var latestGeneration: UInt64 = 0
    private var renderedGeneration: UInt64 = 0
    private var settings: ExtensionSettings = .defaults
    private var lastRenderedBlocks: [RenderedBlock] = []
    private var lastRenderedSettings: ExtensionSettings?
    private var hasRenderedOnce = false
    private var settingsDirty = false
    private var documentHasLinkRefCandidate = false
    private var documentStartsWithFrontmatterFence = false
    private var pendingFastEdit: PendingFastParagraphEdit?
    private var fastPathDisqualifiedForBatch = false

    private var scheduledTask: Task<Void, Never>?
    private var firstUnscheduledEditNs: UInt64?
    private var lastRenderCompletedNs: UInt64 = 0

    private var onOutput: (@Sendable (PreviewRenderOutput) -> Void)?

    public init(
        documentID: UUID,
        debounceNs: UInt64 = PreviewPipeline.defaultDebounceNs,
        maxLatencyNs: UInt64 = PreviewPipeline.defaultMaxLatencyNs
    ) {
        self.documentID = documentID
        self.debounceNs = debounceNs
        self.maxLatencyNs = maxLatencyNs
    }

    public func setOutputHandler(_ handler: @escaping @Sendable (PreviewRenderOutput) -> Void) {
        onOutput = handler
    }

    public func activate(
        snapshot: String,
        generation: UInt64,
        settings: ExtensionSettings,
        isComposingIME: Bool,
        forceFullRefresh: Bool = false
    ) {
        self.active = true
        self.isComposingIME = isComposingIME
        if settings != self.settings {
            self.settings = settings
            self.settingsDirty = true
        }

        let sameDocState = hasRenderedOnce
            && !forceFullRefresh
            && !settingsDirty
            && !needsSnapshotResync
            && hasSyncedSnapshot
            && generation == renderedGeneration
            && generation == latestGeneration
            && settings == lastRenderedSettings

        if sameDocState {
            return
        }

        if forceFullRefresh {
            lastRenderedBlocks = []
            lastRenderedSettings = nil
            hasRenderedOnce = false
            renderedGeneration = 0
            invalidateFastPath()
        }

        if !hasSyncedSnapshot || generation >= latestGeneration || needsSnapshotResync {
            mirror.replaceAll(snapshot)
            latestGeneration = generation
            hasSyncedSnapshot = true
            needsSnapshotResync = false
            invalidateFastPath()
        }

        cancelScheduledRender()
        renderNow(forceFullRefresh: forceFullRefresh || !hasRenderedOnce || settings != lastRenderedSettings)
    }

    public func deactivate() {
        active = false
        cancelScheduledRender()
    }

    public func updateSettings(_ newSettings: ExtensionSettings) {
        guard newSettings != settings else { return }
        settings = newSettings
        settingsDirty = true
        invalidateFastPath()
        guard active, !isComposingIME, !needsSnapshotResync else { return }
        cancelScheduledRender()
        renderNow(forceFullRefresh: true)
    }

    public func setIMEComposing(_ composing: Bool) {
        let wasComposing = isComposingIME
        isComposingIME = composing
        if wasComposing && !composing && active && !needsSnapshotResync {
            if latestGeneration > renderedGeneration || settingsDirty {
                cancelScheduledRender()
                renderNow(forceFullRefresh: settingsDirty)
            }
        }
    }

    public func enqueueDelta(_ delta: EditDelta) -> Bool {
        guard hasSyncedSnapshot, !needsSnapshotResync else {
            needsSnapshotResync = true
            invalidateFastPath()
            return false
        }
        guard delta.generation == latestGeneration + 1 else {
            needsSnapshotResync = true
            cancelScheduledRender(resetLatency: false)
            invalidateFastPath()
            return false
        }

        let splitsSurrogate = isSurrogateSplitBoundary(at: delta.utf16Location)
            || isSurrogateSplitBoundary(at: delta.utf16Location + delta.utf16Length)
        let oldSlice = mirror.substring(utf16Location: delta.utf16Location, utf16Length: delta.utf16Length)
        guard let oldSlice, mirror.apply(delta) else {
            needsSnapshotResync = true
            cancelScheduledRender(resetLatency: false)
            invalidateFastPath()
            return false
        }
        latestGeneration = delta.generation

        if splitsSurrogate {
            invalidateFastPath()
        } else {
            updateFastPathCandidate(delta: delta, oldSlice: oldSlice)
        }

        guard active, !isComposingIME else { return true }
        scheduleCoalescedRender()
        return true
    }

    public func resyncSnapshot(_ snapshot: String, generation: UInt64) {
        if hasSyncedSnapshot && !needsSnapshotResync && generation < latestGeneration {
            return
        }
        mirror.replaceAll(snapshot)
        latestGeneration = generation
        hasSyncedSnapshot = true
        needsSnapshotResync = false
        invalidateFastPath()
        guard active, !isComposingIME else { return }
        scheduleCoalescedRender()
    }

    private func isSurrogateSplitBoundary(at utf16Offset: Int) -> Bool {
        guard utf16Offset > 0, utf16Offset < mirror.utf16Length else { return false }
        guard let prev = mirror.utf16Unit(at: utf16Offset - 1),
              let next = mirror.utf16Unit(at: utf16Offset)
        else { return false }
        return (0xD800...0xDBFF).contains(prev) && (0xDC00...0xDFFF).contains(next)
    }

    private func cancelScheduledRender(resetLatency: Bool = true) {
        scheduledTask?.cancel()
        scheduledTask = nil
        if resetLatency {
            firstUnscheduledEditNs = nil
        }
    }

    private static func containsLinkRefMarkerUTF8(_ text: String) -> Bool {
        var prev: UInt8 = 0
        for byte in text.utf8 {
            if (prev == 0x5D && byte == 0x3A) || (prev == 0x5B && byte == 0x5E) { // "]:" or "[^"
                return true
            }
            prev = byte
        }
        return false
    }

    private static func startsWithFrontmatterFenceUTF8(_ text: String) -> Bool {
        let utf8 = text.utf8
        guard utf8.count >= 3 else { return false }
        var idx = utf8.startIndex
        guard utf8[idx] == 0x2D else { return false }
        idx = utf8.index(after: idx)
        guard utf8[idx] == 0x2D else { return false }
        idx = utf8.index(after: idx)
        guard utf8[idx] == 0x2D else { return false }
        idx = utf8.index(after: idx)
        if idx == utf8.endIndex { return true }
        let next = utf8[idx]
        return next == 0x0A || next == 0x0D || next == 0x20 || next == 0x09
    }

    private func invalidateFastPath() {
        pendingFastEdit = nil
        fastPathDisqualifiedForBatch = true
    }

    private func updateFastPathCandidate(delta: EditDelta, oldSlice: String) {
        guard hasRenderedOnce,
              !settingsDirty,
              !documentHasLinkRefCandidate,
              !fastPathDisqualifiedForBatch,
              !lastRenderedBlocks.isEmpty
        else {
            invalidateFastPath()
            return
        }

        // If the document begins with a YAML frontmatter opening fence (`---`), any edit within
        // the 64 KiB frontmatter candidate prefix (even if frontmatter did not parse before) could
        // make a key/value or `---`/`...` closer valid or invalid — always force a full parse.
        if documentStartsWithFrontmatterFence && delta.utf16Location <= 65_536 {
            invalidateFastPath()
            return
        }

        // Also guard line-0 edits touching `-` so typing `---` on line 0 cannot stay on fast path.
        if delta.utf16Location <= 4 && (delta.replacement.contains("-") || oldSlice.contains("-")) {
            invalidateFastPath()
            return
        }

        guard Self.isSafeInlineParagraphText(oldSlice),
              Self.isSafeInlineParagraphText(delta.replacement)
        else {
            invalidateFastPath()
            return
        }

        let replacementUTF16Len = (delta.replacement as NSString).length
        let utf16Delta = replacementUTF16Len - delta.utf16Length

        if var existing = pendingFastEdit {
            let b = lastRenderedBlocks[existing.blockIndex]
            let currentEnd = b.utf16End + existing.utf16Delta
            if delta.utf16Location > b.utf16Start && delta.utf16Location + delta.utf16Length <= currentEnd {
                existing.utf16Delta += utf16Delta
                pendingFastEdit = existing
            } else {
                invalidateFastPath()
            }
            return
        }

        guard let blockIdx = findContainingParagraphBlockIndex(
            utf16Start: delta.utf16Location,
            utf16End: delta.utf16Location + delta.utf16Length
        ) else {
            invalidateFastPath()
            return
        }

        let b = lastRenderedBlocks[blockIdx]
        // Require strictly after block start so line-start block syntax (lists, headings, quotes, setext, fences) cannot form.
        guard delta.utf16Location > b.utf16Start,
              b.lineStart == b.lineEnd
        else {
            invalidateFastPath()
            return
        }

        pendingFastEdit = PendingFastParagraphEdit(blockIndex: blockIdx, utf16Delta: utf16Delta)
    }

    private func findContainingParagraphBlockIndex(utf16Start: Int, utf16End: Int) -> Int? {
        var lo = 0
        var hi = lastRenderedBlocks.count - 1
        while lo <= hi {
            let mid = lo + (hi - lo) / 2
            let b = lastRenderedBlocks[mid]
            if utf16Start < b.utf16Start {
                if mid == 0 { return nil }
                hi = mid - 1
            } else if utf16Start > b.utf16End {
                lo = mid + 1
            } else {
                guard b.kind == .paragraph, utf16End <= b.utf16End else { return nil }
                return mid
            }
        }
        return nil
    }

    private static func isSafeInlineParagraphText(_ s: String) -> Bool {
        for scalar in s.unicodeScalars {
            switch scalar.value {
            case 0x0A, 0x0D, // \n, \r
                 0x5B, 0x5D, // [, ] (links / reference definitions)
                 0x3A,       // : (reference definitions / autolinks)
                 0x60, 0x7E, // `, ~ (code fences / strikethrough)
                 0x24,       // $ (TeX math)
                 0x3C, 0x3E, // <, > (HTML / blockquotes / autolinks)
                 0x7C,       // | (tables)
                 0x5C:       // \ (escapes / hard breaks)
                return false
            default:
                continue
            }
        }
        return true
    }

    private func scheduleCoalescedRender() {
        let now = DispatchTime.now().uptimeNanoseconds

        // Leading-edge immediate delivery when idle >= debounceNs gives sub-frame preview latency
        if scheduledTask == nil && (lastRenderCompletedNs == 0 || now &- lastRenderCompletedNs >= debounceNs) {
            firstUnscheduledEditNs = nil
            renderNow(forceFullRefresh: settingsDirty)
            return
        }

        if firstUnscheduledEditNs == nil {
            firstUnscheduledEditNs = now
        }
        let elapsed = now &- (firstUnscheduledEditNs ?? now)
        if elapsed >= maxLatencyNs {
            cancelScheduledRender()
            renderNow(forceFullRefresh: settingsDirty)
            return
        }

        let remainingMax = maxLatencyNs - elapsed
        let waitNs = min(debounceNs, remainingMax)

        scheduledTask?.cancel()
        scheduledTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: waitNs)
            guard !Task.isCancelled, let self else { return }
            await self.fireScheduledRender()
        }
    }

    private func fireScheduledRender() {
        scheduledTask = nil
        firstUnscheduledEditNs = nil
        guard active, !isComposingIME, !needsSnapshotResync else { return }
        renderNow(forceFullRefresh: settingsDirty)
    }

    private func renderNow(forceFullRefresh: Bool) {
        guard active, !isComposingIME, !needsSnapshotResync else { return }

        let gen = latestGeneration
        let currentSettings = settings
        let baseGen = forceFullRefresh || !hasRenderedOnce ? 0 : renderedGeneration

        let t0 = DispatchTime.now().uptimeNanoseconds

        if !forceFullRefresh,
           hasRenderedOnce,
           !settingsDirty,
           !fastPathDisqualifiedForBatch,
           let fast = pendingFastEdit,
           let fastOutput = tryIncrementalParagraphRender(fast: fast, gen: gen, baseGen: baseGen, settings: currentSettings, t0: t0)
        {
            pendingFastEdit = nil
            fastPathDisqualifiedForBatch = false
            lastRenderCompletedNs = DispatchTime.now().uptimeNanoseconds
            onOutput?(fastOutput)
            return
        }

        pendingFastEdit = nil
        fastPathDisqualifiedForBatch = false

        let text = mirror.snapshotString()
        documentHasLinkRefCandidate = Self.containsLinkRefMarkerUTF8(text)
        documentStartsWithFrontmatterFence = Self.startsWithFrontmatterFenceUTF8(text)

        let rendered = MarkdownRenderer.render(text, settings: currentSettings)
        guard !rendered.didFail else {
            fastPathDisqualifiedForBatch = true
            return
        }

        let oldBlocks = (forceFullRefresh || !hasRenderedOnce) ? [] : lastRenderedBlocks
        let patch = BlockDiffer.diff(old: oldBlocks, new: rendered.blocks)
        let t1 = DispatchTime.now().uptimeNanoseconds
        let durationMs = Double(t1 - t0) / 1_000_000.0

        renderedGeneration = gen
        lastRenderedBlocks = rendered.blocks
        lastRenderedSettings = currentSettings
        hasRenderedOnce = true
        settingsDirty = false
        lastRenderCompletedNs = t1

        let output = PreviewRenderOutput(
            documentID: documentID,
            baseGeneration: baseGen,
            generation: gen,
            settings: currentSettings,
            rendered: rendered,
            patch: patch,
            isFullRefresh: forceFullRefresh || baseGen == 0,
            renderDurationMs: durationMs,
            usedIncrementalFastPath: false
        )
        onOutput?(output)
    }

    private func tryIncrementalParagraphRender(
        fast: PendingFastParagraphEdit,
        gen: UInt64,
        baseGen: UInt64,
        settings: ExtensionSettings,
        t0: UInt64
    ) -> PreviewRenderOutput? {
        guard fast.blockIndex >= 0, fast.blockIndex < lastRenderedBlocks.count else {
            return nil
        }
        let oldBlock = lastRenderedBlocks[fast.blockIndex]
        let newUTF16Len = (oldBlock.utf16End - oldBlock.utf16Start) + fast.utf16Delta
        guard newUTF16Len > 0,
              let slice = mirror.substring(utf16Location: oldBlock.utf16Start, utf16Length: newUTF16Len),
              let firstByte = slice.utf8.first,
              firstByte != 0x20,
              firstByte != 0x09,
              !Self.containsLinkRefMarkerUTF8(slice)
        else {
            return nil
        }

        let localRendered = MarkdownRenderer.render(slice, settings: settings)
        guard !localRendered.didFail,
              localRendered.blocks.count == 1,
              localRendered.blocks[0].kind == .paragraph,
              localRendered.blocks[0].srcByteStart == 0,
              localRendered.blocks[0].utf16Start == 0
        else {
            return nil
        }

        let localBlock = localRendered.blocks[0]
        let updatedBlock = RenderedBlock(
            kind: .paragraph,
            srcByteStart: oldBlock.srcByteStart,
            srcByteEnd: oldBlock.srcByteStart + localBlock.srcByteEnd,
            lineStart: oldBlock.lineStart,
            lineEnd: oldBlock.lineEnd,
            utf16Start: oldBlock.utf16Start,
            utf16End: oldBlock.utf16Start + localBlock.utf16End,
            contentHash: localBlock.contentHash,
            hasMath: localBlock.hasMath,
            hasMermaid: localBlock.hasMermaid,
            hasAlert: localBlock.hasAlert,
            hasMedia: localBlock.hasMedia,
            hasMarkmap: localBlock.hasMarkmap,
            html: localBlock.html
        )

        // Append the shifted suffix once instead of copying and then replacing every block.
        var updatedBlocks: [RenderedBlock] = []
        updatedBlocks.reserveCapacity(lastRenderedBlocks.count)
        updatedBlocks.append(contentsOf: lastRenderedBlocks[..<fast.blockIndex])
        updatedBlocks.append(updatedBlock)
        let suffix = lastRenderedBlocks[(fast.blockIndex + 1)...]
        var shiftedMarkmap = false
        // Deleting between unpaired surrogates can join them into one scalar.
        // Measure the repaired slice, including any whitespace MD4C trims.
        let byteDelta = slice.utf8.count - (oldBlock.srcByteEnd - oldBlock.srcByteStart)
        if fast.utf16Delta != 0 || byteDelta != 0 {
            for block in suffix {
                let html: String
                if block.hasMarkmap && fast.utf16Delta != 0 {
                    guard let shifted = block.shiftingMarkmapHTML(by: fast.utf16Delta) else { return nil }
                    html = shifted
                    shiftedMarkmap = true
                } else {
                    html = block.html
                }
                updatedBlocks.append(block.shifted(byteDelta: byteDelta, utf16Delta: fast.utf16Delta, html: html))
            }
        } else {
            updatedBlocks.append(contentsOf: suffix)
        }

        let patch: BlockDiffPatch
        if shiftedMarkmap {
            patch = BlockDiffer.diff(old: lastRenderedBlocks, new: updatedBlocks)
        } else if updatedBlock.contentHash == oldBlock.contentHash && updatedBlock.html == oldBlock.html {
            patch = BlockDiffPatch(hunks: [])
        } else {
            let hunk = BlockEditHunk(
                oldStart: fast.blockIndex,
                deleteCount: 1,
                inserted: [BlockPatchItem(block: updatedBlock)]
            )
            patch = BlockDiffPatch(hunks: [hunk])
        }

        var docHasMath = false
        var docHasMermaid = false
        var docHasAlerts = false
        var docHasMarkmap = false
        for block in updatedBlocks {
            if block.hasMath { docHasMath = true }
            if block.hasMermaid { docHasMermaid = true }
            if block.hasAlert { docHasAlerts = true }
            if block.hasMarkmap { docHasMarkmap = true }
        }
        let renderedDoc = RenderedDocument(
            blocks: updatedBlocks,
            hasMath: docHasMath,
            hasMermaid: docHasMermaid,
            hasAlerts: docHasAlerts,
            hasMarkmap: docHasMarkmap,
            didFail: false
        )

        let t1 = DispatchTime.now().uptimeNanoseconds
        let durationMs = Double(t1 - t0) / 1_000_000.0

        renderedGeneration = gen
        lastRenderedBlocks = updatedBlocks
        lastRenderedSettings = settings
        hasRenderedOnce = true
        settingsDirty = false

        return PreviewRenderOutput(
            documentID: documentID,
            baseGeneration: baseGen,
            generation: gen,
            settings: settings,
            rendered: renderedDoc,
            patch: patch,
            isFullRefresh: false,
            renderDurationMs: durationMs,
            usedIncrementalFastPath: true
        )
    }
}

private extension RenderedBlock {
    // Only scan attributes generated by MarkdownRenderer. A quote inside a JSON
    // string always has a preceding backslash, so a comma followed immediately by
    // &quot; can only introduce an object key (never quoted text in a title).
    private static let treeAttribute = Data("<div class=\"sutto-markmap-block\" data-markmap-tree=\"".utf8)
    private static let utf16Key = Data(",&quot;utf16Start&quot;:".utf8)

    func shiftingMarkmapHTML(by delta: Int) -> String? {
        let source = Data(html.utf8)
        var result = Data()
        result.reserveCapacity(source.count)
        var cursor = 0
        var copied = 0
        while let attribute = source.range(of: Self.treeAttribute, in: cursor..<source.endIndex) {
            cursor = attribute.upperBound
            guard let end = source[cursor...].firstIndex(of: 0x22),
                  end > cursor, source[end - 1] == 0x7D else { return nil }
            let before = copied
            while let key = source.range(of: Self.utf16Key, in: cursor..<end) {
                let start = key.upperBound
                cursor = start
                while cursor < end && (48...57).contains(source[cursor]) { cursor += 1 }
                guard let offset = Int(String(decoding: source[start..<cursor], as: UTF8.self)),
                      offset + delta >= 0 else { return nil }
                result.append(source[copied..<start])
                result.append(contentsOf: String(offset + delta).utf8)
                copied = cursor
            }
            guard copied > before else { return nil }
            cursor = end + 1
        }
        guard copied > 0 else { return nil }
        result.append(source[copied...])
        return String(decoding: result, as: UTF8.self)
    }

    func shifted(byteDelta: Int, utf16Delta: Int, html: String) -> RenderedBlock {
        RenderedBlock(
            kind: kind,
            srcByteStart: srcByteStart + byteDelta,
            srcByteEnd: srcByteEnd + byteDelta,
            lineStart: lineStart,
            lineEnd: lineEnd,
            utf16Start: utf16Start + utf16Delta,
            utf16End: utf16End + utf16Delta,
            contentHash: contentHash,
            hasMath: hasMath,
            hasMermaid: hasMermaid,
            hasAlert: hasAlert,
            hasMedia: hasMedia,
            hasMarkmap: hasMarkmap,
            html: html
        )
    }
}
