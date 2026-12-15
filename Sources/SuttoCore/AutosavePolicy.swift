import Foundation

/// Pure decision policy for conflict-safe autosaving of already-saved files.
/// Untitled documents are never autosaved (they rely on RecoveryDraftStore until first explicit Cmd+S).
public struct AutosavePolicy: Sendable, Equatable {
    public let idleDelaySeconds: TimeInterval
    public private(set) var isSuspendedForExternalConflict: Bool = false

    public init(idleDelaySeconds: TimeInterval = 1.5) {
        self.idleDelaySeconds = max(0.2, idleDelaySeconds)
    }

    public func shouldScheduleAutosave(
        autosaveEnabled: Bool,
        hasFileURL: Bool,
        hasFileFingerprint: Bool = true,
        isDocumentEdited: Bool,
        isComposingIME: Bool,
        isSaveInFlight: Bool,
        isAutomatedBenchMode: Bool
    ) -> Bool {
        autosaveEnabled
            && hasFileURL
            && hasFileFingerprint
            && isDocumentEdited
            && !isComposingIME
            && !isSaveInFlight
            && !isAutomatedBenchMode
            && !isSuspendedForExternalConflict
    }

    public mutating func suspendForExternalConflict() {
        isSuspendedForExternalConflict = true
    }

    public mutating func clearExternalConflictSuspension() {
        isSuspendedForExternalConflict = false
    }
}
