import Darwin
import Foundation

public struct PastedImageSaveResult: Sendable, Equatable {
    public let savedURL: URL
    public let markdownSnippet: String

    public init(savedURL: URL, markdownSnippet: String) {
        self.savedURL = savedURL
        self.markdownSnippet = markdownSnippet
    }
}

public struct MigratedImagesResult: Sendable, Equatable {
    public let updatedText: String
    public let migratedURLs: [URL]

    public init(updatedText: String, migratedURLs: [URL]) {
        self.updatedText = updatedText
        self.migratedURLs = migratedURLs
    }
}

public enum ClipboardImageSaveError: Error, LocalizedError, Equatable {
    case emptyPayload
    case payloadTooLarge(Int)
    case directoryCreationFailed(String)
    case symlinkTargetBlocked(String)
    case writeFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case .emptyPayload:
            return NSLocalizedString("error.clipboardImage.empty", value: "Clipboard image data is empty.", comment: "")
        case .payloadTooLarge(let bytes):
            let fmt = NSLocalizedString("error.clipboardImage.tooLarge", value: "Clipboard image exceeds the 25 MiB safety limit (%d bytes).", comment: "")
            return String(format: fmt, bytes)
        case .directoryCreationFailed(let path):
            let fmt = NSLocalizedString("error.clipboardImage.dirFailed", value: "Could not create image folder at %@.", comment: "")
            return String(format: fmt, path)
        case .symlinkTargetBlocked(let path):
            let fmt = NSLocalizedString("error.clipboardImage.symlink", value: "Refused to write pasted image through a symbolic link at %@.", comment: "")
            return String(format: fmt, path)
        case .writeFailed(let code):
            let fmt = NSLocalizedString("error.clipboardImage.writeFailed", value: "Could not save pasted image (POSIX error %d).", comment: "")
            return String(format: fmt, code)
        }
    }
}

/// Persists clipboard PNG data safely using directory-FD anchored operations
/// (`open(O_DIRECTORY)` + `mkdirat` + `openat(O_DIRECTORY | O_NOFOLLOW)` + `openat(O_CREAT | O_EXCL | O_NOFOLLOW)`).
/// Never follows a symlinked `assets/` or cache directory and never overwrites existing files.
public enum ClipboardImagePolicy {
    public static let maxImageBytes = 25 * 1024 * 1024

    public static func defaultUntitledCacheParentDirectoryURL() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches", isDirectory: true)
        return base.appendingPathComponent("io.github.satoooh.Sutto", isDirectory: true)
    }

    public static func defaultUntitledCacheDirectoryURL() -> URL {
        defaultUntitledCacheParentDirectoryURL().appendingPathComponent("pasted-images", isDirectory: true)
    }

    public static func savePNGData(
        _ pngData: Data,
        forDocumentURL documentURL: URL?,
        untitledDirectoryOverride: URL? = nil,
        date: Date = Date()
    ) throws -> PastedImageSaveResult {
        guard !pngData.isEmpty else {
            throw ClipboardImageSaveError.emptyPayload
        }
        guard pngData.count <= maxImageBytes else {
            throw ClipboardImageSaveError.payloadTooLarge(pngData.count)
        }

        let parentURL: URL
        let subdirName: String
        let dirMode: mode_t
        let enforceDirMode: Bool
        let fileMode: mode_t

        if let documentURL {
            parentURL = documentURL.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL
            subdirName = "assets"
            dirMode = 0o755
            enforceDirMode = false
            fileMode = 0o644
        } else if let override = untitledDirectoryOverride {
            let std = override.standardizedFileURL
            parentURL = std.deletingLastPathComponent()
            subdirName = std.lastPathComponent
            dirMode = 0o700
            enforceDirMode = true
            fileMode = 0o600
        } else {
            parentURL = defaultUntitledCacheParentDirectoryURL().standardizedFileURL
            subdirName = "pasted-images"
            dirMode = 0o700
            enforceDirMode = true
            fileMode = 0o600
        }

        // Ensure trusted parent directory exists (never chmoding an arbitrary symlink target)
        do {
            try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)
        } catch {
            throw ClipboardImageSaveError.directoryCreationFailed(parentURL.path)
        }

        let parentFD = Darwin.open(parentURL.path, O_RDONLY | O_DIRECTORY)
        guard parentFD >= 0 else {
            throw ClipboardImageSaveError.directoryCreationFailed(parentURL.path)
        }
        defer { Darwin.close(parentFD) }

        let targetSubdirURL = parentURL.appendingPathComponent(subdirName, isDirectory: true)

        // Create subdir relative to parentFD and open it strictly with O_DIRECTORY | O_NOFOLLOW
        if Darwin.mkdirat(parentFD, subdirName, dirMode) != 0 && errno != EEXIST {
            throw ClipboardImageSaveError.directoryCreationFailed(targetSubdirURL.path)
        }

        let subFD = Darwin.openat(parentFD, subdirName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        if subFD < 0 {
            if errno == ELOOP || errno == ENOTDIR {
                throw ClipboardImageSaveError.symlinkTargetBlocked(targetSubdirURL.path)
            }
            throw ClipboardImageSaveError.directoryCreationFailed(targetSubdirURL.path)
        }
        defer { Darwin.close(subFD) }

        var dirStat = stat()
        guard Darwin.fstat(subFD, &dirStat) == 0,
              (dirStat.st_mode & S_IFMT) == S_IFDIR
        else {
            throw ClipboardImageSaveError.directoryCreationFailed(targetSubdirURL.path)
        }

        if enforceDirMode {
            _ = Darwin.fchmod(subFD, dirMode)
        }

        let stamp = formattedTimestamp(from: date)
        for suffix in 0..<1000 {
            let filename = suffix == 0 ? "sutto-\(stamp).png" : "sutto-\(stamp)-\(suffix + 1).png"
            let fd = Darwin.openat(subFD, filename, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, fileMode)
            if fd < 0 {
                if errno == EEXIST { continue }
                throw ClipboardImageSaveError.writeFailed(errno)
            }

            let writeError: Int32? = pngData.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return EIO }
                var written = 0
                while written < pngData.count {
                    let n = Darwin.write(fd, base.advanced(by: written), pngData.count - written)
                    if n < 0 {
                        if errno == EINTR { continue }
                        return errno
                    }
                    written += n
                }
                return nil
            }
            let closeStatus = Darwin.close(fd)
            if let writeError {
                _ = Darwin.unlinkat(subFD, filename, 0)
                throw ClipboardImageSaveError.writeFailed(writeError)
            }
            if closeStatus != 0 {
                _ = Darwin.unlinkat(subFD, filename, 0)
                throw ClipboardImageSaveError.writeFailed(errno)
            }

            let savedURL = targetSubdirURL.appendingPathComponent(filename)
            let rawPath = MediaAttachmentPolicy.markdownPath(for: savedURL, relativeTo: documentURL)
            let snippet = "![](\(rawPath))"
            return PastedImageSaveResult(savedURL: savedURL, markdownSnippet: snippet)
        }

        throw ClipboardImageSaveError.writeFailed(EEXIST)
    }

    /// Migrates any images pasted while the document was untitled (stored in Sutto's private `pasted-images` cache)
    /// into `<savedDocumentDir>/assets/` and rewrites their Markdown references to clean relative `assets/...` links.
    public static func migrateUntitledPastedImages(
        in text: String,
        toDocumentURL documentURL: URL,
        cacheDirectoryOverride: URL? = nil
    ) -> MigratedImagesResult {
        let cacheDir = (cacheDirectoryOverride ?? defaultUntitledCacheDirectoryURL())
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let rawPrefix = cacheDir.path.hasSuffix("/") ? cacheDir.path : (cacheDir.path + "/")
        let encodedPrefix = MediaAttachmentPolicy.markdownPath(for: cacheDir, relativeTo: nil)
        let normalizedEncodedPrefix = encodedPrefix.hasSuffix("/") ? encodedPrefix : (encodedPrefix + "/")

        let prefixes = rawPrefix == normalizedEncodedPrefix ? [rawPrefix] : [normalizedEncodedPrefix, rawPrefix]
        guard prefixes.contains(where: { text.contains($0) }) else {
            return MigratedImagesResult(updatedText: text, migratedURLs: [])
        }

        let cacheFD = Darwin.open(cacheDir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard cacheFD >= 0 else {
            return MigratedImagesResult(updatedText: text, migratedURLs: [])
        }
        defer { Darwin.close(cacheFD) }

        var updated = text
        var migratedURLs: [URL] = []
        var replacementCache: [String: String] = [:]

        for prefix in prefixes {
            var searchStart = updated.startIndex
            while let range = updated.range(of: prefix, range: searchStart..<updated.endIndex) {
                let nameStart = range.upperBound
                var nameEnd = nameStart
                while nameEnd < updated.endIndex {
                    let ch = updated[nameEnd]
                    if ch == ")" || ch == "\"" || ch == "'" || ch == ">" || ch.isWhitespace {
                        break
                    }
                    nameEnd = updated.index(after: nameEnd)
                }
                let rawFilename = String(updated[nameStart..<nameEnd])
                let decodedFilename = rawFilename.removingPercentEncoding ?? rawFilename
                let fullMatch = String(updated[range.lowerBound..<nameEnd])

                guard decodedFilename.hasPrefix("sutto-"),
                      decodedFilename.hasSuffix(".png"),
                      !decodedFilename.contains("/"),
                      !decodedFilename.contains("..")
                else {
                    searchStart = nameEnd
                    continue
                }

                if let existingRel = replacementCache[fullMatch] {
                    updated.replaceSubrange(range.lowerBound..<nameEnd, with: existingRel)
                    searchStart = updated.index(range.lowerBound, offsetBy: existingRel.count)
                    continue
                }

                guard let bytes = readRegularFileBounded(dirFD: cacheFD, filename: decodedFilename, maxBytes: maxImageBytes),
                      let saved = try? savePNGData(bytes, forDocumentURL: documentURL)
                else {
                    searchStart = nameEnd
                    continue
                }

                let relPath = MediaAttachmentPolicy.markdownPath(for: saved.savedURL, relativeTo: documentURL)
                replacementCache[fullMatch] = relPath
                migratedURLs.append(saved.savedURL)
                updated.replaceSubrange(range.lowerBound..<nameEnd, with: relPath)
                _ = Darwin.unlinkat(cacheFD, decodedFilename, 0)
                searchStart = updated.index(range.lowerBound, offsetBy: relPath.count)
            }
        }

        return MigratedImagesResult(updatedText: updated, migratedURLs: migratedURLs)
    }

    private static func readRegularFileBounded(dirFD: Int32, filename: String, maxBytes: Int) -> Data? {
        let fd = Darwin.openat(dirFD, filename, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0,
              st.st_size <= maxBytes
        else { return nil }

        let size = Int(st.st_size)
        var data = Data(count: size)
        var total = 0
        let ok = data.withUnsafeMutableBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress else { return false }
            while total < size {
                let n = Darwin.read(fd, base.advanced(by: total), size - total)
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if n == 0 { break }
                total += n
            }
            return true
        }
        guard ok, total > 0 else { return nil }
        if total < size {
            data.removeSubrange(total..<size)
        }
        return data
    }

    private static func formattedTimestamp(from date: Date) -> String {
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d%02d%02d-%02d%02d%02d",
            comps.year ?? 2026,
            comps.month ?? 1,
            comps.day ?? 1,
            comps.hour ?? 0,
            comps.minute ?? 0,
            comps.second ?? 0
        )
    }
}
