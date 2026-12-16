import Darwin
import Foundation

enum CLIInstallStatus: Equatable {
    case installed(path: String)
    case notInstalled
}

enum CLIInstaller {
    static let maxStdinBytes = 10 * 1024 * 1024
    static let stdinStagingPrefix = "stdin-"

    private static let statusCheckPaths: [String] = [
        "/opt/homebrew/bin/sutto",
        "/usr/local/bin/sutto",
        (NSHomeDirectory() as NSString).appendingPathComponent(".local/bin/sutto")
    ]

    private static let candidatePaths: [String] = [
        "/usr/local/bin/sutto",
        (NSHomeDirectory() as NSString).appendingPathComponent(".local/bin/sutto")
    ]

    static func stdinStagingDirectoryURL() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches", isDirectory: true)
        return base
            .appendingPathComponent("io.github.satoooh.Sutto", isDirectory: true)
            .appendingPathComponent("cli-stdin", isDirectory: true)
    }

    static func currentStatus() -> CLIInstallStatus {
        for path in statusCheckPaths {
            if isOwnedSuttoLauncher(atPath: path) || isBundledHomebrewSuttoSymlink(atPath: path) {
                return .installed(path: path)
            }
        }
        return .notInstalled
    }

    private static func isBundledHomebrewSuttoSymlink(atPath path: String) -> Bool {
        var lst = stat()
        guard Darwin.lstat(path, &lst) == 0,
              (lst.st_mode & S_IFMT) == S_IFLNK
        else { return false }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
        let allowedTargets: [URL] = [
            URL(fileURLWithPath: resolveAppBundlePath()).appendingPathComponent("Contents/Resources/sutto-cli").resolvingSymlinksInPath().standardizedFileURL,
            URL(fileURLWithPath: "/Applications/Sutto.app/Contents/Resources/sutto-cli").resolvingSymlinksInPath().standardizedFileURL
        ]
        guard allowedTargets.contains(resolved) else { return false }
        var st = stat()
        guard Darwin.lstat(resolved.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              (st.st_mode & 0o111) != 0,
              st.st_size > 0,
              st.st_size <= 65536,
              let content = try? String(contentsOfFile: resolved.path, encoding: .utf8)
        else { return false }
        return content.contains("SUTTO_CLI_LAUNCHER")
    }

    /// Returns true ONLY when `path` is a regular non-symlink executable owned by the current user
    /// and contains the `SUTTO_CLI_LAUNCHER` marker.
    static func isOwnedSuttoLauncher(atPath path: String) -> Bool {
        var st = stat()
        guard Darwin.lstat(path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == Darwin.getuid(),
              (st.st_mode & 0o111) != 0,
              st.st_size > 0,
              st.st_size <= 65536
        else {
            return false
        }
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else {
            return false
        }
        return content.contains("SUTTO_CLI_LAUNCHER")
    }

    static func install() throws -> String {
        let appPath = resolveAppBundlePath()
        let script = buildLauncherScript(appPath: appPath)
        let fm = FileManager.default

        var lastError: Error?
        for path in candidatePaths {
            let dir = (path as NSString).deletingLastPathComponent
            do {
                try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)

                var existingStat = stat()
                let exists = (Darwin.lstat(path, &existingStat) == 0)
                if exists && !isOwnedSuttoLauncher(atPath: path) {
                    lastError = NSError(
                        domain: NSPOSIXErrorDomain,
                        code: Int(EEXIST),
                        userInfo: [
                            NSLocalizedDescriptionKey: "Existing non-Sutto file at \(path) was left untouched."
                        ]
                    )
                    continue
                }

                let tmp = path + ".tmp.\(UUID().uuidString)"
                defer { _ = Darwin.unlink(tmp) }

                let fd = Darwin.open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o755)
                guard fd >= 0 else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
                let scriptBytes = Array(script.utf8)
                var written = 0
                let writeOK = scriptBytes.withUnsafeBytes { rawBuf -> Bool in
                    guard let base = rawBuf.baseAddress else { return false }
                    while written < scriptBytes.count {
                        let n = Darwin.write(fd, base.advanced(by: written), scriptBytes.count - written)
                        if n < 0 {
                            if errno == EINTR { continue }
                            return false
                        }
                        written += n
                    }
                    return true
                }
                let chmodOK = (Darwin.fchmod(fd, 0o755) == 0)
                Darwin.close(fd)
                guard writeOK && chmodOK else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }

                if exists {
                    guard isOwnedSuttoLauncher(atPath: path) else {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(EEXIST))
                    }
                    guard Darwin.rename(tmp, path) == 0 else {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                } else {
                    if Darwin.link(tmp, path) != 0 {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                }
                return path
            } catch {
                lastError = error
            }
        }
        throw lastError ?? NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
    }

    private static func isValidStagingFilename(_ name: String) -> Bool {
        // Strictly match `stdin-<pid>-<8 random alnum>` produced by `mktemp "$STAGE_DIR/stdin-$$-XXXXXXXX"`
        guard name.hasPrefix(stdinStagingPrefix),
              !name.contains("/"),
              !name.contains("..")
        else { return false }
        let rest = name.dropFirst(stdinStagingPrefix.count)
        guard let dashIdx = rest.firstIndex(of: "-") else { return false }
        let pidPart = rest[..<dashIdx]
        let randPart = rest[rest.index(after: dashIdx)...]
        guard !pidPart.isEmpty, pidPart.count <= 10, pidPart.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return false
        }
        guard randPart.count == 8, randPart.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            return false
        }
        return true
    }

    /// Opens `Library/Caches/io.github.satoooh.Sutto/cli-stdin` strictly via `O_NOFOLLOW` descriptor traversal
    /// so redirected/symlinked cache ancestors can never trick Sutto into reading or unlinking external files.
    private static func openTrustedStagingDirectoryFD() -> Int32 {
        let cachesRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches", isDirectory: true)
        let cachesFD = Darwin.open(cachesRoot.path, O_RDONLY | O_DIRECTORY)
        guard cachesFD >= 0 else { return -1 }
        defer { Darwin.close(cachesFD) }

        let appDirFD = Darwin.openat(cachesFD, "io.github.satoooh.Sutto", O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard appDirFD >= 0 else { return -1 }
        defer { Darwin.close(appDirFD) }

        var appStat = stat()
        guard Darwin.fstat(appDirFD, &appStat) == 0,
              (appStat.st_mode & S_IFMT) == S_IFDIR,
              appStat.st_uid == Darwin.getuid()
        else { return -1 }

        let stageFD = Darwin.openat(appDirFD, "cli-stdin", O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard stageFD >= 0 else { return -1 }

        var stageStat = stat()
        guard Darwin.fstat(stageFD, &stageStat) == 0,
              (stageStat.st_mode & S_IFMT) == S_IFDIR,
              stageStat.st_uid == Darwin.getuid(),
              (stageStat.st_mode & 0o077) == 0
        else {
            Darwin.close(stageFD)
            return -1
        }
        return stageFD
    }

    /// Strictly validates that `url` is a private, user-owned `0600` regular staging file inside
    /// Sutto's private `cli-stdin` cache directory using pinned directory descriptors (`openat`/`unlinkat`).
    /// Never follows symlinked cache ancestors or deletes arbitrary external files.
    static func consumeAuthorizedStdinStagingFile(at url: URL) -> Data? {
        guard url.isFileURL else { return nil }

        let filename = url.lastPathComponent
        guard isValidStagingFilename(filename) else { return nil }

        let stageDirFD = openTrustedStagingDirectoryFD()
        guard stageDirFD >= 0 else { return nil }
        defer { Darwin.close(stageDirFD) }

        // Verify the incoming URL's parent directory is literally the exact pinned `stageDirFD`
        let reqParentFD = Darwin.open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY)
        guard reqParentFD >= 0 else { return nil }
        defer { Darwin.close(reqParentFD) }
        var stageDirStat = stat()
        var reqParentStat = stat()
        guard Darwin.fstat(stageDirFD, &stageDirStat) == 0,
              Darwin.fstat(reqParentFD, &reqParentStat) == 0,
              reqParentStat.st_dev == stageDirStat.st_dev,
              reqParentStat.st_ino == stageDirStat.st_ino
        else {
            return nil
        }

        let fd = Darwin.openat(stageDirFD, filename, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var fst = stat()
        guard Darwin.fstat(fd, &fst) == 0,
              (fst.st_mode & S_IFMT) == S_IFREG,
              fst.st_uid == Darwin.getuid(),
              (fst.st_mode & 0o777) == 0o600,
              fst.st_size >= 0,
              fst.st_size <= maxStdinBytes
        else {
            return nil
        }

        let size = Int(fst.st_size)
        var data = Data(count: size)
        var totalRead = 0
        let readOK: Bool
        if size == 0 {
            readOK = true
        } else {
            readOK = data.withUnsafeMutableBytes { rawBuf -> Bool in
                guard let base = rawBuf.baseAddress else { return false }
                while totalRead < size {
                    let n = Darwin.read(fd, base.advanced(by: totalRead), size - totalRead)
                    if n < 0 {
                        if errno == EINTR { continue }
                        return false
                    }
                    if n == 0 { break }
                    totalRead += n
                }
                return true
            }
        }
        guard readOK else { return nil }
        if totalRead < size {
            data.removeSubrange(totalRead..<size)
        }

        // Unlink via pinned `stageDirFD` ONLY after every descriptor, owner, mode, and filename check succeeded
        _ = Darwin.unlinkat(stageDirFD, filename, 0)
        return data
    }

    private static func resolveAppBundlePath() -> String {
        let bundlePath = Bundle.main.bundlePath
        if bundlePath.hasSuffix(".app") {
            return bundlePath
        }
        return "/Applications/Sutto.app"
    }

    static func buildLauncherScript(appPath: String) -> String {
        let escapedApp = appPath.replacingOccurrences(of: "'", with: "'\\''")
        return """
        #!/bin/sh
        # SUTTO_CLI_LAUNCHER
        set -eu
        APP_PATH='\(escapedApp)'
        if [ ! -d "$APP_PATH" ]; then
          APP_PATH="/Applications/Sutto.app"
        fi
        if [ ! -d "$APP_PATH" ]; then
          echo "sutto: Sutto.app not found at $APP_PATH" >&2
          exit 1
        fi

        case "${1:-}" in
          -h|--help)
            echo "Usage: sutto [file ...] | command | sutto"
            echo "  sutto              Open a blank window"
            echo "  sutto README.md    Open a file in Sutto"
            echo "  cat file | sutto   Open piped UTF-8 text in a new window (up to 10 MiB)"
            echo "  sutto -            Read UTF-8 text from stdin explicitly"
            exit 0
            ;;
          -v|--version)
            /usr/bin/defaults read "$APP_PATH/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || echo "Sutto"
            exit 0
            ;;
        esac

        IS_STDIN=0
        if [ "$#" -eq 0 ] && [ ! -t 0 ] && { [ -p /dev/stdin ] || [ -f /dev/stdin ]; }; then
          IS_STDIN=1
        elif [ "$#" -eq 1 ] && [ "${1:-}" = "-" ]; then
          IS_STDIN=1
        fi

        if [ "$IS_STDIN" -eq 1 ]; then
          umask 077
          CACHE_ROOT="$HOME/Library/Caches"
          APP_CACHE="$CACHE_ROOT/io.github.satoooh.Sutto"
          STAGE_DIR="$APP_CACHE/cli-stdin"
          if [ -L "$CACHE_ROOT" ] || [ -L "$APP_CACHE" ] || [ -L "$STAGE_DIR" ]; then
            echo "sutto: refusing to use symlinked staging directory" >&2
            exit 1
          fi
          /bin/mkdir -p "$STAGE_DIR"
          if [ -L "$APP_CACHE" ] || [ -L "$STAGE_DIR" ] || [ ! -d "$STAGE_DIR" ]; then
            echo "sutto: invalid staging directory" >&2
            exit 1
          fi
          /bin/chmod 700 "$STAGE_DIR"
          TMP_FILE="$(/usr/bin/mktemp "$STAGE_DIR/stdin-$$-XXXXXXXX")"
          trap '/bin/rm -f "$TMP_FILE"' INT TERM HUP
          /bin/chmod 600 "$TMP_FILE"
          if ! /usr/bin/head -c 10485761 > "$TMP_FILE"; then
            /bin/rm -f "$TMP_FILE"
            exit 1
          fi
          BYTE_COUNT="$(/usr/bin/wc -c < "$TMP_FILE" | /usr/bin/tr -d '[:space:]')"
          if [ "$BYTE_COUNT" -gt 10485760 ]; then
            /bin/rm -f "$TMP_FILE"
            echo "sutto: piped input exceeds 10 MiB limit" >&2
            exit 1
          fi
          trap - INT TERM HUP
          if ! /usr/bin/open -a "$APP_PATH" -- "$TMP_FILE"; then
            /bin/rm -f "$TMP_FILE"
            exit 1
          fi
          exit 0
        fi

        if [ "$#" -eq 0 ]; then
          exec /usr/bin/open -a "$APP_PATH"
        fi

        for arg in "$@"; do
          case "$arg" in
            -*)
              set -- "$@" "./$arg"
              ;;
            *)
              set -- "$@" "$arg"
              ;;
          esac
          shift
        done

        exec /usr/bin/open -a "$APP_PATH" -- "$@"
        """
    }
}
