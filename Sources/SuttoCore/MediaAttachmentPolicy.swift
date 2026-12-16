import Darwin
import Foundation
import UniformTypeIdentifiers

public enum DroppedFileCategory: Sendable, Equatable {
    case image
    case video
    case document
    case unsupported
}

public enum LocalMediaKind: String, Sendable, Equatable {
    case image
    case video
}

public struct ResolvedLocalMedia: Sendable, Equatable {
    public let fileURL: URL
    public let kind: LocalMediaKind
    public let mimeType: String
    public let deviceID: Int32
    public let inode: UInt64

    public init(
        fileURL: URL,
        kind: LocalMediaKind,
        mimeType: String,
        deviceID: Int32 = 0,
        inode: UInt64 = 0
    ) {
        self.fileURL = fileURL
        self.kind = kind
        self.mimeType = mimeType
        self.deviceID = deviceID
        self.inode = inode
    }
}

public enum MediaByteRange: Sendable, Equatable {
    case range(start: UInt64, end: UInt64)
    case unsatisfiable

    /// Parses an HTTP `Range: bytes=...` header against `totalSize`.
    /// Returns `nil` when the header is syntactically invalid (per RFC 9110, caller should ignore Range and send 200).
    /// Returns `.unsatisfiable` when syntactically valid but outside `[0, totalSize)`.
    public static func parse(_ header: String, totalSize: UInt64) -> MediaByteRange? {
        let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("bytes=") else { return nil }
        let spec = String(trimmed.dropFirst(6)).split(separator: ",").first.map(String.init) ?? ""
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }

        let startStr = parts[0].trimmingCharacters(in: .whitespaces)
        let endStr = parts[1].trimmingCharacters(in: .whitespaces)
        if startStr.isEmpty && endStr.isEmpty {
            return nil
        }

        if startStr.isEmpty {
            guard let suffix = UInt64(endStr) else { return nil }
            guard totalSize > 0, suffix > 0 else { return .unsatisfiable }
            let start = totalSize > suffix ? (totalSize - suffix) : 0
            return .range(start: start, end: totalSize - 1)
        }

        guard let start = UInt64(startStr) else { return nil }
        if endStr.isEmpty {
            guard totalSize > 0, start < totalSize else { return .unsatisfiable }
            return .range(start: start, end: totalSize - 1)
        }

        guard let rawEnd = UInt64(endStr) else { return nil }
        if rawEnd < start {
            return nil
        }
        guard totalSize > 0, start < totalSize else { return .unsatisfiable }
        return .range(start: start, end: min(rawEnd, totalSize - 1))
    }
}

public enum MediaAttachmentPolicy {
    public static let imageExtensions: [String: String] = [
        "png": "image/png",
        "jpg": "image/jpeg",
        "jpeg": "image/jpeg",
        "gif": "image/gif",
        "webp": "image/webp",
        "heic": "image/heic",
        "avif": "image/avif",
        "svg": "image/svg+xml",
        "bmp": "image/bmp",
        "tiff": "image/tiff",
        "tif": "image/tiff"
    ]

    public static let videoExtensions: [String: String] = [
        "mp4": "video/mp4",
        "m4v": "video/mp4",
        "mov": "video/quicktime",
        "webm": "video/webm"
    ]

    public static let documentExtensions: Set<String> = [
        "md", "markdown", "mdown", "mkd", "txt", "text", "log",
        "json", "yaml", "yml", "toml", "csv", "tsv", "ini", "conf", "cfg",
        "xml", "html", "htm", "css", "scss", "sql", "tex", "rst", "org",
        "swift", "rs", "ts", "tsx", "js", "jsx", "py", "sh", "zsh", "bash",
        "c", "h", "cc", "cpp", "hpp", "m", "mm", "go", "rb", "java", "kt"
    ]

    public static func classify(url: URL) -> DroppedFileCategory {
        guard url.isFileURL else { return .unsupported }
        let ext = url.pathExtension.lowercased()
        if imageExtensions[ext] != nil {
            return .image
        }
        if videoExtensions[ext] != nil {
            return .video
        }
        if ext.isEmpty || documentExtensions.contains(ext) {
            return .document
        }
        if let utType = UTType(filenameExtension: ext),
           utType.conforms(to: .text) || utType.conforms(to: .sourceCode)
        {
            return .document
        }
        return .unsupported
    }

    public static func mediaKind(forPathExtension ext: String) -> (LocalMediaKind, String)? {
        let lower = ext.lowercased()
        if let mime = imageExtensions[lower] {
            return (.image, mime)
        }
        if let mime = videoExtensions[lower] {
            return (.video, mime)
        }
        return nil
    }

    public static func isAllowedRemoteHTTPSMediaURL(_ raw: String) -> (URL, LocalMediaKind)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host,
              !host.isEmpty,
              let url = components.url
        else {
            return nil
        }
        let ext = url.pathExtension.lowercased()
        if videoExtensions[ext] != nil {
            return (url, .video)
        }
        return (url, .image)
    }

    /// Computes a clean Markdown-safe relative path from `documentURL`'s directory to `fileURL`,
    /// falling back to a POSIX path when the document has not been saved yet.
    /// Keeps readable non-ASCII characters (e.g. Japanese filenames) while percent-encoding
    /// Markdown/URL/entity delimiters (`%`, `&`, `:`, space, `()`, `<>`, `#`, `?`, controls).
    public static func markdownPath(for fileURL: URL, relativeTo documentURL: URL?) -> String {
        let target = fileURL.standardizedFileURL
        let rawPath: String
        if let docDir = documentURL?.deletingLastPathComponent().standardizedFileURL {
            rawPath = relativePOSIXPath(from: docDir, to: target)
        } else {
            rawPath = target.path
        }
        return escapeMarkdownDestination(rawPath)
    }

    /// Formats Markdown attachment syntax for one or more dropped image/video URLs.
    public static func markdownSnippet(for mediaURLs: [URL], relativeTo documentURL: URL?) -> String {
        let lines: [String] = mediaURLs.compactMap { url in
            let cat = classify(url: url)
            guard cat == .image || cat == .video else { return nil }
            let dest = markdownPath(for: url, relativeTo: documentURL)
            switch cat {
            case .image:
                let stem = escapeMarkdownLabel(url.deletingPathExtension().lastPathComponent)
                return "![\(stem)](\(dest))"
            case .video:
                let name = escapeMarkdownLabel(url.lastPathComponent)
                return "[\(name)](\(dest))"
            case .document, .unsupported:
                return nil
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Resolves a local Markdown media reference strictly within:
    /// 1) `documentDirectory` (canonicalized, symlink-resolved, no `..` escape), OR
    /// 2) `allowedDroppedURLs` explicitly dropped into this document window during the session.
    /// Rejects external schemes, empty-path `#`/`?` refs, non-media extensions, and non-regular files (FIFOs/sockets/devices).
    /// Records the file's `(st_dev, st_ino)` identity so the scheme handler can verify it did not swap to a symlink before read.
    public static func resolveAuthorizedLocalMedia(
        rawSource: String,
        documentDirectory: URL?,
        allowedDroppedURLs: Set<URL>
    ) -> ResolvedLocalMedia? {
        let trimmed = rawSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Reject any explicit URI scheme (a ':' before any '/', '?', or '#')
        if let colonIdx = trimmed.firstIndex(of: ":") {
            let prefix = trimmed[..<colonIdx]
            if !prefix.isEmpty && prefix.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." }) {
                return nil
            }
        }

        // Strip literal query/fragment; reject empty path prefixes such as "#foo.png" or "?foo.png"
        let pathPart: String
        if let delimIdx = trimmed.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            pathPart = String(trimmed[..<delimIdx])
        } else {
            pathPart = trimmed
        }
        guard !pathPart.isEmpty else { return nil }

        let decodedPath = pathPart.removingPercentEncoding ?? pathPart
        guard !decodedPath.isEmpty, !decodedPath.contains("\0") else { return nil }

        let candidateURL: URL
        if decodedPath.hasPrefix("/") {
            candidateURL = URL(fileURLWithPath: decodedPath)
        } else if let docDir = documentDirectory {
            candidateURL = docDir.appendingPathComponent(decodedPath)
        } else {
            return nil
        }

        let canonical = candidateURL.resolvingSymlinksInPath().standardizedFileURL
        guard let (kind, mime) = mediaKind(forPathExtension: canonical.pathExtension) else {
            return nil
        }

        // Verify via lstat that the canonical path is an existing REGULAR file (never a FIFO/socket/device/symlink)
        var st = stat()
        guard lstat(canonical.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG
        else {
            return nil
        }

        // Check explicit dropped-file allowlist first
        if allowedDroppedURLs.contains(canonical) {
            return ResolvedLocalMedia(
                fileURL: canonical,
                kind: kind,
                mimeType: mime,
                deviceID: st.st_dev,
                inode: st.st_ino
            )
        }

        // Otherwise require strict containment within canonical documentDirectory
        guard let docDir = documentDirectory?.resolvingSymlinksInPath().standardizedFileURL else {
            return nil
        }
        let docComponents = docDir.pathComponents
        let targetComponents = canonical.pathComponents
        guard targetComponents.count > docComponents.count,
              Array(targetComponents.prefix(docComponents.count)) == docComponents
        else {
            return nil
        }
        return ResolvedLocalMedia(
            fileURL: canonical,
            kind: kind,
            mimeType: mime,
            deviceID: st.st_dev,
            inode: st.st_ino
        )
    }

    public struct AuthorizedDirectoryPin: Equatable, Sendable {
        public let canonicalURL: URL
        public let deviceID: dev_t
        public let inode: ino_t

        public init(canonicalURL: URL, deviceID: dev_t, inode: ino_t) {
            self.canonicalURL = canonicalURL
            self.deviceID = deviceID
            self.inode = inode
        }
    }

    public static func pinDirectory(_ directoryURL: URL) -> AuthorizedDirectoryPin? {
        let canonical = directoryURL.resolvingSymlinksInPath().standardizedFileURL
        let fd = Darwin.open(canonical.path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFDIR
        else { return nil }
        return AuthorizedDirectoryPin(canonicalURL: canonical, deviceID: st.st_dev, inode: st.st_ino)
    }

    public struct ResolvedRelativeMarkdownLink: Equatable, Sendable {
        public let fileURL: URL
        public let fragment: String?
        public let deviceID: dev_t
        public let inode: ino_t

        public init(fileURL: URL, fragment: String?, deviceID: dev_t = 0, inode: ino_t = 0) {
            self.fileURL = fileURL
            self.fragment = fragment
            self.deviceID = deviceID
            self.inode = inode
        }

        /// Re-verifies that `fileURL` still resolves to the exact authorized regular file identity.
        public func verifyCurrentFileIdentity() -> Bool {
            let fd = Darwin.open(fileURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { return false }
            defer { Darwin.close(fd) }
            var st = stat()
            guard Darwin.fstat(fd, &st) == 0,
                  (st.st_mode & S_IFMT) == S_IFREG
            else { return false }
            if inode != 0 {
                return st.st_dev == deviceID && st.st_ino == inode
            }
            return true
        }
    }

    /// Resolves a relative Markdown link (e.g. `docs/guide.md#intro`) strictly within `documentDirectory`.
    /// Rejects URI schemes, absolute paths, `..` escapes, symlinks pointing outside `documentDirectory`,
    /// retargeted/swapped directories when `directoryPin` is provided, non-regular files, and non-Markdown file types.
    public static func resolveAuthorizedRelativeMarkdownLink(
        rawHref: String,
        documentDirectory: URL?,
        directoryPin: AuthorizedDirectoryPin? = nil
    ) -> ResolvedRelativeMarkdownLink? {
        guard let docDir = documentDirectory else { return nil }
        let trimmed = rawHref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\0"), !trimmed.contains("\\") else { return nil }

        let pathPart: String
        let fragmentPart: String?
        if let hashIdx = trimmed.firstIndex(of: "#") {
            pathPart = String(trimmed[..<hashIdx])
            let rawFrag = String(trimmed[trimmed.index(after: hashIdx)...])
            let decodedFrag = rawFrag.removingPercentEncoding ?? rawFrag
            fragmentPart = decodedFrag.isEmpty ? nil : decodedFrag
        } else {
            pathPart = trimmed
            fragmentPart = nil
        }

        // Ignore empty path (same-document #fragment) or query strings / URI schemes / absolute paths
        guard !pathPart.isEmpty, !pathPart.hasPrefix("/"), !pathPart.contains("?") else { return nil }
        if let colon = pathPart.firstIndex(of: ":") {
            let beforeColon = pathPart[..<colon]
            if !beforeColon.contains("/") {
                return nil
            }
        }

        let decodedPath = pathPart.removingPercentEncoding ?? pathPart
        guard !decodedPath.isEmpty,
              !decodedPath.hasPrefix("/"),
              !decodedPath.contains("\0"),
              !decodedPath.contains("\\")
        else { return nil }

        let segments = decodedPath.split(separator: "/", omittingEmptySubsequences: false)
        if segments.contains("..") {
            return nil
        }

        // Verify the authorized root directory via live descriptor + pinned identity (prevents directory-to-symlink swap)
        let dirFD = Darwin.open(docDir.path, O_RDONLY | O_DIRECTORY)
        guard dirFD >= 0 else { return nil }
        defer { Darwin.close(dirFD) }

        var dirStat = stat()
        guard Darwin.fstat(dirFD, &dirStat) == 0,
              (dirStat.st_mode & S_IFMT) == S_IFDIR
        else { return nil }

        if let pin = directoryPin {
            guard dirStat.st_dev == pin.deviceID && dirStat.st_ino == pin.inode else {
                return nil
            }
        }

        var pathBuf = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard Darwin.fcntl(dirFD, F_GETPATH, &pathBuf) == 0 else { return nil }
        let canonicalDirPath = pathBuf.withUnsafeBufferPointer { ptr -> String in
            let cstr = ptr.baseAddress!
            return String(cString: cstr)
        }
        let canonicalDir = URL(fileURLWithPath: canonicalDirPath, isDirectory: true).standardizedFileURL

        let candidate = canonicalDir.appendingPathComponent(decodedPath)
        let canonicalTarget = candidate.resolvingSymlinksInPath().standardizedFileURL

        let docComps = canonicalDir.pathComponents
        let targetComps = canonicalTarget.pathComponents
        guard targetComps.count > docComps.count,
              Array(targetComps.prefix(docComps.count)) == docComps
        else {
            return nil
        }

        guard DocumentFileFormat.detect(from: canonicalTarget) == .markdown else {
            return nil
        }

        let targetFD = Darwin.open(canonicalTarget.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard targetFD >= 0 else { return nil }
        defer { Darwin.close(targetFD) }

        var targetStat = stat()
        guard Darwin.fstat(targetFD, &targetStat) == 0,
              (targetStat.st_mode & S_IFMT) == S_IFREG
        else {
            return nil
        }

        // Re-verify root directory path identity after opening target (blocks concurrent directory swap)
        let recheckFD = Darwin.open(docDir.path, O_RDONLY | O_DIRECTORY)
        guard recheckFD >= 0 else { return nil }
        defer { Darwin.close(recheckFD) }
        var recheckDirStat = stat()
        guard Darwin.fstat(recheckFD, &recheckDirStat) == 0,
              recheckDirStat.st_dev == dirStat.st_dev,
              recheckDirStat.st_ino == dirStat.st_ino
        else {
            return nil
        }

        return ResolvedRelativeMarkdownLink(
            fileURL: canonicalTarget,
            fragment: fragmentPart,
            deviceID: targetStat.st_dev,
            inode: targetStat.st_ino
        )
    }

    private static func escapeMarkdownLabel(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
            .replacingOccurrences(of: "&", with: "\\&")
    }

    private static func relativePOSIXPath(from baseDir: URL, to target: URL) -> String {
        let baseComps = baseDir.pathComponents
        let targetComps = target.pathComponents
        var common = 0
        while common < baseComps.count && common < targetComps.count && baseComps[common] == targetComps[common] {
            common += 1
        }
        let upCount = baseComps.count - common
        var parts = Array(repeating: "..", count: upCount)
        parts.append(contentsOf: targetComps.dropFirst(common))
        return parts.joined(separator: "/")
    }

    private static func escapeMarkdownDestination(_ path: String) -> String {
        path
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { encodeDestinationSegment(String($0)) }
            .joined(separator: "/")
    }

    private static func encodeDestinationSegment(_ segment: String) -> String {
        var out = ""
        out.reserveCapacity(segment.count)
        for scalar in segment.unicodeScalars {
            let v = scalar.value
            let mustEncode = v <= 0x20 || v == 0x7F
                || scalar == "%" || scalar == "&" || scalar == ":"
                || scalar == "(" || scalar == ")" || scalar == "<" || scalar == ">"
                || scalar == "#" || scalar == "?" || scalar == "\"" || scalar == "\\"
            if mustEncode {
                for byte in String(scalar).utf8 {
                    out.append(String(format: "%%%02X", byte))
                }
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }
}
