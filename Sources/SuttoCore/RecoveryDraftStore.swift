import Darwin
import Foundation

public struct RecoveryDraft: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let originalFilePath: String?
    public let text: String
    public let metadata: TextMetadata
    public let fingerprint: FileFingerprint?
    public let updatedAt: Date

    public init(
        id: UUID,
        originalFilePath: String?,
        text: String,
        metadata: TextMetadata,
        fingerprint: FileFingerprint?,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.originalFilePath = originalFilePath
        self.text = text
        self.metadata = metadata
        self.fingerprint = fingerprint
        self.updatedAt = updatedAt
    }
}

public final class RecoveryDraftStore: @unchecked Sendable {
    public let directoryURL: URL

    private let ioQueue = DispatchQueue(label: "io.github.satoooh.Sutto.recovery", qos: .utility)
    private let stateLock = NSLock()
    private var latestGenerationByID: [UUID: UInt64] = [:]

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    private func bumpGeneration(for id: UUID) -> UInt64 {
        stateLock.lock()
        let next = (latestGenerationByID[id] ?? 0) &+ 1
        latestGenerationByID[id] = next
        stateLock.unlock()
        return next
    }

    private func isLatestGeneration(_ generation: UInt64, for id: UUID) -> Bool {
        stateLock.lock()
        let latest = latestGenerationByID[id] ?? 0
        stateLock.unlock()
        return generation == latest
    }

    /// Schedules an asynchronous off-main-thread JSON encode + atomic draft save.
    /// Any stale queued save superseded by a newer save or removal is dropped before touching disk.
    public func saveDraftAsync(_ draft: RecoveryDraft) {
        let gen = bumpGeneration(for: draft.id)
        ioQueue.async { [self] in
            guard isLatestGeneration(gen, for: draft.id) else { return }
            do {
                try writeDraftAtomically(draft, expectedGeneration: gen)
            } catch {
                fputs("Sutto recovery async save failed: \(error)\n", stderr)
            }
        }
    }

    /// Cancels any pending older saves for `id` and removes the draft asynchronously off-main-thread.
    public func removeDraftAsync(id: UUID) {
        let gen = bumpGeneration(for: id)
        ioQueue.async { [self] in
            guard isLatestGeneration(gen, for: id) else { return }
            _ = removeDraftFile(id: id)
        }
    }

    /// Waits for all queued background recovery operations to finish before app resign/termination.
    public func flushPendingOperations() {
        ioQueue.sync {}
    }

    public static func defaultDirectoryURL() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport
            .appendingPathComponent("Sutto", isDirectory: true)
            .appendingPathComponent("Recovery", isDirectory: true)
    }

    public func saveDraft(_ draft: RecoveryDraft) throws {
        let gen = bumpGeneration(for: draft.id)
        try ioQueue.sync {
            guard isLatestGeneration(gen, for: draft.id) else { return }
            try writeDraftAtomically(draft, expectedGeneration: gen)
        }
    }

    private func writeDraftAtomically(_ draft: RecoveryDraft, expectedGeneration: UInt64) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let payload = try encoder.encode(draft)

        // Re-check right before disk commit so a clear/save that arrived during encoding wins
        guard isLatestGeneration(expectedGeneration, for: draft.id) else { return }

        let targetURL = draftURL(for: draft.id)
        let tempURL = directoryURL.appendingPathComponent(".tmp-\(draft.id.uuidString)-\(UUID().uuidString).json")
        do {
            try payload.write(to: tempURL, options: [.withoutOverwriting])
            guard isLatestGeneration(expectedGeneration, for: draft.id) else {
                try? fm.removeItem(at: tempURL)
                return
            }
            if fm.fileExists(atPath: targetURL.path) {
                _ = try fm.replaceItemAt(targetURL, withItemAt: tempURL, backupItemName: nil, options: [])
            } else {
                try fm.moveItem(at: tempURL, to: targetURL)
            }
        } catch {
            try? fm.removeItem(at: tempURL)
            throw error
        }
    }

    @discardableResult
    public func removeDraft(id: UUID) -> Bool {
        let gen = bumpGeneration(for: id)
        return ioQueue.sync {
            guard isLatestGeneration(gen, for: id) else { return true }
            return removeDraftFile(id: id)
        }
    }

    @discardableResult
    private func removeDraftFile(id: UUID) -> Bool {
        let url = draftURL(for: id)
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return true }
        do {
            try fm.removeItem(at: url)
            return true
        } catch {
            fputs("Sutto recovery remove failed for \(url.lastPathComponent): \(error)\n", stderr)
            return false
        }
    }

    public func loadAllDrafts() -> [RecoveryDraft] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directoryURL.path),
              let urls = try? fm.contentsOfDirectory(
                  at: directoryURL,
                  includingPropertiesForKeys: nil,
                  options: []
              )
        else {
            return []
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var drafts: [RecoveryDraft] = []
        for url in urls {
            let name = url.lastPathComponent
            if name.hasPrefix(".tmp-") {
                try? fm.removeItem(at: url)
                continue
            }
            guard url.pathExtension == "json" else { continue }
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                // Never delete drafts on transient read/permission errors
                fputs("Sutto recovery read failed for \(url.lastPathComponent): \(error)\n", stderr)
                continue
            }
            do {
                let draft = try decoder.decode(RecoveryDraft.self, from: data)
                drafts.append(draft)
            } catch {
                // Quarantine malformed draft files outside the startup scan rather than deleting user bytes
                quarantineCorruptDraft(at: url, fileManager: fm)
                fputs("Sutto quarantined corrupt recovery draft \(url.lastPathComponent): \(error)\n", stderr)
                continue
            }
        }
        return drafts.sorted { $0.updatedAt < $1.updatedAt }
    }

    public var corruptQuarantineDirectoryURL: URL {
        directoryURL.appendingPathComponent("corrupt", isDirectory: true)
    }

    private func quarantineCorruptDraft(at url: URL, fileManager fm: FileManager) {
        let quarantineDir = corruptQuarantineDirectoryURL
        do {
            try fm.createDirectory(at: quarantineDir, withIntermediateDirectories: true)
            var dest = quarantineDir.appendingPathComponent(url.lastPathComponent)
            if fm.fileExists(atPath: dest.path) {
                dest = quarantineDir.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
            }
            try fm.moveItem(at: url, to: dest)
        } catch {
            fputs("Sutto failed to quarantine corrupt recovery draft \(url.lastPathComponent): \(error)\n", stderr)
        }
    }

    private func draftURL(for id: UUID) -> URL {
        directoryURL.appendingPathComponent("\(id.uuidString).json")
    }
}
