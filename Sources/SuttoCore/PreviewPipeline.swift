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
    private var protectedPrefixUTF16 = 0
    private var pendingFastEdit: PreviewLocalEdit?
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

        if delta.utf16Location < protectedPrefixUTF16 {
            invalidateFastPath()
            return
        }

        // Also guard line-0 edits touching `-` so typing `---` on line 0 cannot stay on fast path.
        if delta.utf16Location <= 4 && (delta.replacement.contains("-") || oldSlice.contains("-")) {
            invalidateFastPath()
            return
        }

        if var edit = pendingFastEdit {
            guard edit.coalesce(delta, oldSlice: oldSlice, blocks: lastRenderedBlocks) else {
                invalidateFastPath()
                return
            }
            pendingFastEdit = edit
        } else if let edit = PreviewLocalEdit(delta: delta, oldSlice: oldSlice, blocks: lastRenderedBlocks) {
            pendingFastEdit = edit
        } else {
            invalidateFastPath()
        }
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

        let local = !forceFullRefresh && hasRenderedOnce && !settingsDirty && !fastPathDisqualifiedForBatch
            ? pendingFastEdit?.render(in: mirror, replacing: lastRenderedBlocks, settings: currentSettings)
            : nil
        pendingFastEdit = nil
        fastPathDisqualifiedForBatch = false

        let rendered: RenderedDocument
        let patch: BlockDiffPatch
        if let local {
            rendered = local.document
            patch = local.patch
        } else {
            let text = mirror.snapshotString()
            rendered = MarkdownRenderer.render(text, settings: currentSettings)
            guard !rendered.didFail else {
                fastPathDisqualifiedForBatch = true
                return
            }
            if let first = rendered.blocks.first, first.kind == .frontmatter {
                // Body edits cannot invalidate a parsed closer. YAML content
                // never contributes link or footnote definitions to MD4C.
                protectedPrefixUTF16 = first.utf16End
                documentHasLinkRefCandidate = PreviewLocalEdit.containsLinkRefMarker(
                    in: text.utf8.dropFirst(first.srcByteEnd)
                )
            } else {
                // An incomplete candidate can become valid anywhere up to and
                // including the byte limit. UTF-16 length never exceeds UTF-8 length.
                protectedPrefixUTF16 = Self.startsWithFrontmatterFenceUTF8(text)
                    ? FrontmatterParser.maxFrontmatterBytes + 1 : 0
                documentHasLinkRefCandidate = PreviewLocalEdit.containsLinkRefMarker(in: text.utf8)
            }
            let oldBlocks = (forceFullRefresh || !hasRenderedOnce) ? [] : lastRenderedBlocks
            patch = BlockDiffer.diff(old: oldBlocks, new: rendered.blocks)
        }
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
            isFullRefresh: local == nil && (forceFullRefresh || baseGen == 0),
            renderDurationMs: durationMs,
            usedIncrementalFastPath: local != nil
        )
        onOutput?(output)
    }
}
