import Darwin
import Foundation

public enum FileSaveError: Error, Equatable, Sendable, LocalizedError {
    case cancelled
    case externalModificationDetected(currentDiskFingerprint: FileFingerprint?)
    case writeFailed(underlyingDescription: String, originalRelocatedPath: String?)

    public var errorDescription: String? {
        switch self {
        case .cancelled:
            return "The save operation was cancelled."
        case .externalModificationDetected(let fp):
            if fp == nil {
                return "The file was moved or deleted by another application since it was loaded."
            }
            return "The file was changed by another application since it was loaded."
        case .writeFailed(let description, let relocated):
            if let relocated {
                return "Could not save the file: \(description). The original file was moved to \(relocated)."
            }
            return "Could not save the file: \(description)"
        }
    }
}

/// Synchronized cancellation gate checked inside `NSFileCoordinator` immediately before committing a replacement.
/// Once `tryEnterCommit()` succeeds, `cancel()` returns `false` to indicate the write has already committed.
public final class AtomicSaveCancellationGate: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var committed = false

    public init() {}

    /// Marks this save cancelled if commit has not started. Returns `true` if cancellation won before commit.
    @discardableResult
    public func cancel() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if committed { return false }
        cancelled = true
        return true
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func tryEnterCommit() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { return false }
        committed = true
        return true
    }
}

public struct FileSaveOutcome: Sendable, Equatable {
    public let fingerprint: FileFingerprint
    public let updatedMetadata: TextMetadata
    public let bytesWritten: Int

    public init(fingerprint: FileFingerprint, updatedMetadata: TextMetadata, bytesWritten: Int) {
        self.fingerprint = fingerprint
        self.updatedMetadata = updatedMetadata
        self.bytesWritten = bytesWritten
    }
}

public enum AtomicFileWriter {
    public static func save(
        text: String,
        metadata: TextMetadata,
        to destinationURL: URL,
        expectedFingerprint: FileFingerprint?,
        cancellationGate: AtomicSaveCancellationGate? = nil
    ) throws -> FileSaveOutcome {
        if cancellationGate?.isCancelled == true {
            throw FileSaveError.cancelled
        }
        let resolvedURL = destinationURL.resolvingSymlinksInPath()
        let encoded = DocumentCodec.encode(text, metadata: metadata)
        let directoryURL = resolvedURL.deletingLastPathComponent()
        let fm = FileManager.default

        let tempURL = directoryURL.appendingPathComponent(".sutto-tmp-\(UUID().uuidString)")
        do {
            try writeAndSync(encoded, to: tempURL)
        } catch {
            try? fm.removeItem(at: tempURL)
            throw FileSaveError.writeFailed(
                underlyingDescription: error.localizedDescription,
                originalRelocatedPath: nil
            )
        }

        if cancellationGate?.isCancelled == true {
            try? fm.removeItem(at: tempURL)
            throw FileSaveError.cancelled
        }

        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinatorError: NSError?
        var capturedError: Error?

        coordinator.coordinate(writingItemAt: resolvedURL, options: [], error: &coordinatorError) { coordinatedURL in
            let fileExists = fm.fileExists(atPath: coordinatedURL.path)
            if let expected = expectedFingerprint {
                if !fileExists {
                    try? fm.removeItem(at: tempURL)
                    capturedError = FileSaveError.externalModificationDetected(currentDiskFingerprint: nil)
                    return
                }
                do {
                    let current = try FileFingerprint.read(from: coordinatedURL)
                    if !current.matchesContent(of: expected) {
                        try? fm.removeItem(at: tempURL)
                        capturedError = FileSaveError.externalModificationDetected(currentDiskFingerprint: current)
                        return
                    }
                } catch {
                    try? fm.removeItem(at: tempURL)
                    capturedError = FileSaveError.writeFailed(
                        underlyingDescription: error.localizedDescription,
                        originalRelocatedPath: nil
                    )
                    return
                }
            }

            if let gate = cancellationGate, !gate.tryEnterCommit() {
                try? fm.removeItem(at: tempURL)
                capturedError = FileSaveError.cancelled
                return
            }

            do {
                if fileExists {
                    _ = try fm.replaceItemAt(
                        coordinatedURL,
                        withItemAt: tempURL,
                        backupItemName: nil,
                        options: []
                    )
                } else {
                    try fm.moveItem(at: tempURL, to: coordinatedURL)
                }
            } catch let error as NSError {
                try? fm.removeItem(at: tempURL)
                let relocatedURL = error.userInfo["NSFileOriginalItemLocationKey"] as? URL
                capturedError = FileSaveError.writeFailed(
                    underlyingDescription: error.localizedDescription,
                    originalRelocatedPath: relocatedURL?.path
                )
            }
        }

        if let capturedError {
            throw capturedError
        }
        if let coordinatorError {
            try? fm.removeItem(at: tempURL)
            throw FileSaveError.writeFailed(
                underlyingDescription: coordinatorError.localizedDescription,
                originalRelocatedPath: nil
            )
        }

        let values = try? resolvedURL.resourceValues(forKeys: [.contentModificationDateKey])
        let newFingerprint = FileFingerprint.compute(
            for: encoded,
            modificationDate: values?.contentModificationDate
        )
        let updatedMetadata = DocumentCodec.rebaselineMetadata(forEncodedData: encoded)
        return FileSaveOutcome(
            fingerprint: newFingerprint,
            updatedMetadata: updatedMetadata,
            bytesWritten: encoded.count
        )
    }

    private static func writeAndSync(_ data: Data, to url: URL) throws {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR | S_IRGRP | S_IROTH)
        if fd < 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { close(fd) }

        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var remaining = rawBuffer.count
            var offset = 0
            while remaining > 0 {
                let written = Darwin.write(fd, base.advanced(by: offset), remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                offset += written
                remaining -= written
            }
        }

        if fcntl(fd, F_FULLFSYNC) != 0 {
            if fsync(fd) != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
    }
}
