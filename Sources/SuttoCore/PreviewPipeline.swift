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

    public init(
        documentID: UUID,
        baseGeneration: UInt64,
        generation: UInt64,
        settings: ExtensionSettings,
        rendered: RenderedDocument,
        patch: BlockDiffPatch,
        isFullRefresh: Bool,
        renderDurationMs: Double
    ) {
        self.documentID = documentID
        self.baseGeneration = baseGeneration
        self.generation = generation
        self.settings = settings
        self.rendered = rendered
        self.patch = patch
        self.isFullRefresh = isFullRefresh
        self.renderDurationMs = renderDurationMs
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

    private var scheduledTask: Task<Void, Never>?
    private var firstUnscheduledEditNs: UInt64?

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

        if forceFullRefresh {
            lastRenderedBlocks = []
            lastRenderedSettings = nil
            hasRenderedOnce = false
            renderedGeneration = 0
        }

        if !hasSyncedSnapshot || generation >= latestGeneration || needsSnapshotResync {
            mirror.replaceAll(snapshot)
            latestGeneration = generation
            hasSyncedSnapshot = true
            needsSnapshotResync = false
        }

        let sameDocState = hasRenderedOnce
            && !forceFullRefresh
            && !settingsDirty
            && generation == renderedGeneration
            && settings == lastRenderedSettings

        if sameDocState {
            return
        }

        scheduledTask?.cancel()
        scheduledTask = nil
        firstUnscheduledEditNs = nil
        renderNow(forceFullRefresh: forceFullRefresh || !hasRenderedOnce || settings != lastRenderedSettings)
    }

    public func deactivate() {
        active = false
        scheduledTask?.cancel()
        scheduledTask = nil
        firstUnscheduledEditNs = nil
    }

    public func updateSettings(_ newSettings: ExtensionSettings) {
        guard newSettings != settings else { return }
        settings = newSettings
        settingsDirty = true
        guard active, !isComposingIME, !needsSnapshotResync else { return }
        scheduledTask?.cancel()
        scheduledTask = nil
        firstUnscheduledEditNs = nil
        renderNow(forceFullRefresh: true)
    }

    public func setIMEComposing(_ composing: Bool) {
        let wasComposing = isComposingIME
        isComposingIME = composing
        if wasComposing && !composing && active && !needsSnapshotResync {
            if latestGeneration > renderedGeneration || settingsDirty {
                scheduledTask?.cancel()
                scheduledTask = nil
                firstUnscheduledEditNs = nil
                renderNow(forceFullRefresh: settingsDirty)
            }
        }
    }

    public func enqueueDelta(_ delta: EditDelta) -> Bool {
        guard hasSyncedSnapshot, !needsSnapshotResync else {
            needsSnapshotResync = true
            return false
        }
        guard delta.generation == latestGeneration + 1 else {
            needsSnapshotResync = true
            scheduledTask?.cancel()
            scheduledTask = nil
            return false
        }
        guard mirror.apply(delta) else {
            needsSnapshotResync = true
            scheduledTask?.cancel()
            scheduledTask = nil
            return false
        }
        latestGeneration = delta.generation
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
        guard active, !isComposingIME else { return }
        scheduleCoalescedRender()
    }

    private func scheduleCoalescedRender() {
        let now = DispatchTime.now().uptimeNanoseconds
        if firstUnscheduledEditNs == nil {
            firstUnscheduledEditNs = now
        }
        let elapsed = now - (firstUnscheduledEditNs ?? now)
        if elapsed >= maxLatencyNs {
            scheduledTask?.cancel()
            scheduledTask = nil
            firstUnscheduledEditNs = nil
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
        let text = mirror.snapshotString()
        let baseGen = forceFullRefresh || !hasRenderedOnce ? 0 : renderedGeneration

        let t0 = DispatchTime.now().uptimeNanoseconds
        let rendered = MarkdownRenderer.render(text, settings: currentSettings)
        guard !rendered.didFail else { return }

        let oldBlocks = (forceFullRefresh || !hasRenderedOnce) ? [] : lastRenderedBlocks
        let patch = BlockDiffer.diff(old: oldBlocks, new: rendered.blocks)
        let t1 = DispatchTime.now().uptimeNanoseconds
        let durationMs = Double(t1 - t0) / 1_000_000.0

        renderedGeneration = gen
        lastRenderedBlocks = rendered.blocks
        lastRenderedSettings = currentSettings
        hasRenderedOnce = true
        settingsDirty = false

        let output = PreviewRenderOutput(
            documentID: documentID,
            baseGeneration: baseGen,
            generation: gen,
            settings: currentSettings,
            rendered: rendered,
            patch: patch,
            isFullRefresh: forceFullRefresh || baseGen == 0,
            renderDurationMs: durationMs
        )
        onOutput?(output)
    }
}
