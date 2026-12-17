import Darwin
import Foundation

public enum POSIXFileReadError: Error, Equatable, Sendable {
    case posix(Int32)
    case notRegularFile
    case tooLarge(maxBytes: Int)
}

/// Shared POSIX file I/O primitives enforcing `O_NOFOLLOW`, `S_IFREG`/`S_IFDIR`, EINTR retry loops,
/// and bounded streaming reads (`maxBytes + 1` probe).
public enum POSIXFileIO {
    public static func readRegularFileBounded(atPath path: String, maxBytes: Int) throws -> Data {
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else {
            throw POSIXFileReadError.posix(errno)
        }
        defer { Darwin.close(fd) }
        return try readRegularFileBounded(fd: fd, maxBytes: maxBytes)
    }

    public static func readRegularFileBounded(dirFD: Int32, relativePath: String, maxBytes: Int) throws -> Data {
        let fd = Darwin.openat(dirFD, relativePath, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else {
            throw POSIXFileReadError.posix(errno)
        }
        defer { Darwin.close(fd) }
        return try readRegularFileBounded(fd: fd, maxBytes: maxBytes)
    }

    private static func readRegularFileBounded(fd: Int32, maxBytes: Int) throws -> Data {
        guard maxBytes >= 0 else {
            throw POSIXFileReadError.tooLarge(maxBytes: maxBytes)
        }
        var st = stat()
        guard Darwin.fstat(fd, &st) == 0 else {
            throw POSIXFileReadError.posix(errno)
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw POSIXFileReadError.notRegularFile
        }
        if st.st_size > Int64(maxBytes) {
            throw POSIXFileReadError.tooLarge(maxBytes: maxBytes)
        }

        var out = Data()
        out.reserveCapacity(Int(min(Int64(maxBytes), max(0, st.st_size))))
        var buf = [UInt8](repeating: 0, count: 65536)

        while true {
            let remaining = maxBytes - out.count
            // Once at maxBytes, probe 1 extra byte to catch files that grew concurrently beyond the cap.
            let chunkLimit = remaining == 0 ? 1 : min(buf.count, remaining)
            let n = buf.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, chunkLimit)
            }
            if n < 0 {
                if errno == EINTR { continue }
                throw POSIXFileReadError.posix(errno)
            }
            if n == 0 { break }
            if remaining == 0 {
                throw POSIXFileReadError.tooLarge(maxBytes: maxBytes)
            }
            out.append(contentsOf: buf[0..<n])
        }
        return out
    }

    /// Writes all bytes in `data` to `fd`, retrying on `EINTR`. Returns `nil` on success or the failing POSIX `errno`.
    public static func writeAllEINTR(fd: Int32, data: Data) -> Int32? {
        guard !data.isEmpty else { return nil }
        return data.withUnsafeBytes { rawBuffer -> Int32? in
            guard let base = rawBuffer.baseAddress else { return EIO }
            var offset = 0
            let total = rawBuffer.count
            while offset < total {
                let written = Darwin.write(fd, base.advanced(by: offset), total - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    return errno
                }
                offset += written
            }
            return nil
        }
    }

    /// Opens a directory descriptor pinned with `O_RDONLY | O_DIRECTORY` and returns its live `stat`.
    /// Caller owns `fd` and must close it.
    static func openDirectoryPin(atPath path: String) -> (fd: Int32, stat: stat)? {
        let fd = Darwin.open(path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFDIR
        else {
            Darwin.close(fd)
            return nil
        }
        return (fd, st)
    }

    /// Opens a regular file without following symlinks (`O_RDONLY | O_NOFOLLOW | O_NONBLOCK`) and returns its `stat`.
    /// Caller owns `fd` and must close it.
    static func openRegularFileNoFollow(atPath path: String) -> (fd: Int32, stat: stat)? {
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG
        else {
            Darwin.close(fd)
            return nil
        }
        return (fd, st)
    }
}
