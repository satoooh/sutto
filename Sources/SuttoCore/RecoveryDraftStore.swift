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

public final class RecoveryDraftStore: Sendable {
    public let directoryURL: URL

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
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
        let fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let payload = try encoder.encode(draft)

        let targetURL = draftURL(for: draft.id)
        let tempURL = directoryURL.appendingPathComponent(".tmp-\(draft.id.uuidString)-\(UUID().uuidString).json")
        do {
            try payload.write(to: tempURL, options: [.withoutOverwriting])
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
            guard let data = try? Data(contentsOf: url),
                  let draft = try? decoder.decode(RecoveryDraft.self, from: data)
            else {
                try? fm.removeItem(at: url)
                continue
            }
            drafts.append(draft)
        }
        return drafts.sorted { $0.updatedAt < $1.updatedAt }
    }

    private func draftURL(for id: UUID) -> URL {
        directoryURL.appendingPathComponent("\(id.uuidString).json")
    }
}
