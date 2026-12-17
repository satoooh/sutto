import Foundation
import SuttoCore

/// Manages debounced (1s idle, 5s max-wait) crash-recovery draft scheduling,
/// IME-deferred retry tracking, and sync/async persistence for a single `SuttoDocument`.
@MainActor
final class RecoveryDraftScheduler {
    struct Snapshot {
        let documentID: UUID
        let fileURL: URL?
        let isDocumentEdited: Bool
        let isComposingIME: Bool
        let isDisabled: Bool
        let textMetadata: TextMetadata
        let fileFingerprint: FileFingerprint?
        let readText: () -> String
    }

    let store: RecoveryDraftStore

    private var timerTask: Task<Void, Never>?
    private var firstPendingDate: Date?
    private var lastPendingEditDate: Date?
    private var needsRetryAfterIME = false
    private let idleDelay: TimeInterval = 1.0
    private let maxWaitDelay: TimeInterval = 5.0

    init(store: RecoveryDraftStore) {
        self.store = store
    }

    func schedule(snapshotProvider: @escaping @MainActor () -> Snapshot?) {
        let now = Date()
        if firstPendingDate == nil {
            firstPendingDate = now
        }
        lastPendingEditDate = now

        let elapsed = now.timeIntervalSince(firstPendingDate ?? now)
        if elapsed >= maxWaitDelay {
            if let snapshot = snapshotProvider() {
                persistIfNeeded(snapshot: snapshot, synchronous: false)
            }
            return
        }
        if timerTask != nil {
            return
        }
        let delay = min(idleDelay, max(0.05, maxWaitDelay - elapsed))
        armTimer(delay: delay, snapshotProvider: snapshotProvider)
    }

    func retryAfterIMEIfNeeded(snapshot: Snapshot) {
        guard needsRetryAfterIME else { return }
        needsRetryAfterIME = false
        persistIfNeeded(snapshot: snapshot, synchronous: false)
    }

    func persistIfNeeded(snapshot: Snapshot, synchronous: Bool) {
        cancelPendingTimer()
        if snapshot.isDisabled {
            return
        }
        guard snapshot.isDocumentEdited else {
            removeDraft(id: snapshot.documentID, synchronous: synchronous)
            return
        }
        if snapshot.isComposingIME {
            needsRetryAfterIME = true
            if synchronous {
                store.flushPendingOperations()
            }
            return
        }
        needsRetryAfterIME = false
        let text = snapshot.readText()
        if snapshot.fileURL == nil && text.isEmpty {
            removeDraft(id: snapshot.documentID, synchronous: synchronous)
            return
        }
        let draft = RecoveryDraft(
            id: snapshot.documentID,
            originalFilePath: snapshot.fileURL?.path,
            text: text,
            metadata: snapshot.textMetadata,
            fingerprint: snapshot.fileFingerprint,
            updatedAt: Date()
        )
        if synchronous {
            do {
                try store.saveDraft(draft)
            } catch {
                fputs("Sutto recovery save failed: \(error)\n", stderr)
            }
        } else {
            store.saveDraftAsync(draft)
        }
    }

    func clear(documentID: UUID, synchronous: Bool) {
        cancelPendingTimer()
        needsRetryAfterIME = false
        removeDraft(id: documentID, synchronous: synchronous)
    }

    private func armTimer(
        delay: TimeInterval,
        snapshotProvider: @escaping @MainActor () -> Snapshot?
    ) {
        let delayNs = UInt64(delay * 1_000_000_000)
        timerTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: delayNs)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.handleTimerFired(snapshotProvider: snapshotProvider)
        }
    }

    private func handleTimerFired(snapshotProvider: @escaping @MainActor () -> Snapshot?) {
        timerTask?.cancel()
        timerTask = nil
        let now = Date()
        let sinceFirst = now.timeIntervalSince(firstPendingDate ?? now)
        let sinceLast = now.timeIntervalSince(lastPendingEditDate ?? now)
        if sinceLast < (idleDelay - 0.05) && sinceFirst < (maxWaitDelay - 0.05) {
            let nextDelay = min(
                max(0.05, idleDelay - sinceLast),
                max(0.05, maxWaitDelay - sinceFirst)
            )
            armTimer(delay: nextDelay, snapshotProvider: snapshotProvider)
            return
        }
        if let snapshot = snapshotProvider() {
            persistIfNeeded(snapshot: snapshot, synchronous: false)
        }
    }

    private func cancelPendingTimer() {
        timerTask?.cancel()
        timerTask = nil
        firstPendingDate = nil
        lastPendingEditDate = nil
    }

    private func removeDraft(id: UUID, synchronous: Bool) {
        if synchronous {
            store.removeDraft(id: id)
        } else {
            store.removeDraftAsync(id: id)
        }
    }
}
