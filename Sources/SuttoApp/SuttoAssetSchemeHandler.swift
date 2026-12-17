import Darwin
import Foundation
import SuttoCore
import WebKit

private final class ActiveSchemeTaskRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var activeIDs: Set<ObjectIdentifier> = []

    func register(_ id: ObjectIdentifier) {
        lock.lock()
        activeIDs.insert(id)
        lock.unlock()
    }

    func unregister(_ id: ObjectIdentifier) {
        lock.lock()
        activeIDs.remove(id)
        lock.unlock()
    }

    func isActive(_ id: ObjectIdentifier) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeIDs.contains(id)
    }

    /// Atomically removes `id` if active and returns `true` iff it was active.
    func consumeIfActive(_ id: ObjectIdentifier) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeIDs.remove(id) != nil
    }
}

private final class SchemeTaskBox: @unchecked Sendable {
    let task: any WKURLSchemeTask
    let id: ObjectIdentifier

    init(_ task: any WKURLSchemeTask) {
        self.task = task
        self.id = ObjectIdentifier(task as AnyObject)
    }
}

final class SuttoAssetSchemeHandler: NSObject, WKURLSchemeHandler {
    nonisolated private static let maxFullTransferBytes: UInt64 = 32 * 1024 * 1024
    nonisolated private static let maxChunkBytes: UInt64 = 2 * 1024 * 1024

    private let extensionsRootURL: URL?
    private let resolveMedia: @MainActor (String) -> ResolvedLocalMedia?
    private let taskRegistry = ActiveSchemeTaskRegistry()
    private let mediaQueue = DispatchQueue(
        label: "io.github.satoooh.Sutto.mediaIO",
        qos: .userInitiated,
        attributes: .concurrent
    )

    init(
        extensionsRootURL: URL?,
        resolveMedia: @escaping @MainActor (String) -> ResolvedLocalMedia?
    ) {
        self.extensionsRootURL = extensionsRootURL?.resolvingSymlinksInPath().standardizedFileURL
        self.resolveMedia = resolveMedia
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let box = SchemeTaskBox(urlSchemeTask)
        taskRegistry.register(box.id)

        guard let url = urlSchemeTask.request.url,
              url.scheme == PreviewSecurityPolicy.assetScheme,
              (url.host ?? "").isEmpty
        else {
            finishWithError(box, NSError(domain: NSURLErrorDomain, code: NSURLErrorNoPermissionsToReadFile))
            return
        }

        let path = url.path
        guard PreviewSecurityPolicy.isAllowedAssetPath(path) else {
            finishWithError(box, NSError(domain: NSURLErrorDomain, code: NSURLErrorNoPermissionsToReadFile))
            return
        }

        if path.hasPrefix("/doc-media/") {
            serveDocumentMediaAsync(
                path: path,
                url: url,
                rangeHeader: urlSchemeTask.request.value(forHTTPHeaderField: "Range"),
                box: box
            )
            return
        }

        guard let root = extensionsRootURL else {
            finishWithError(box, NSError(domain: NSURLErrorDomain, code: NSURLErrorNoPermissionsToReadFile))
            return
        }

        let relative = String(path.dropFirst())
        let candidateURL = root.appendingPathComponent(relative).resolvingSymlinksInPath().standardizedFileURL
        let rootComponents = root.pathComponents
        let candidateComponents = candidateURL.pathComponents
        guard candidateComponents.count > rootComponents.count,
              Array(candidateComponents.prefix(rootComponents.count)) == rootComponents,
              let data = try? Data(contentsOf: candidateURL)
        else {
            finishWithError(box, NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist))
            return
        }

        let mimeType: String
        let encodingName: String?
        switch candidateURL.pathExtension.lowercased() {
        case "js":
            mimeType = "application/javascript"
            encodingName = "utf-8"
        case "css":
            mimeType = "text/css"
            encodingName = "utf-8"
        case "woff2":
            mimeType = "font/woff2"
            encodingName = nil
        default:
            mimeType = "application/octet-stream"
            encodingName = nil
        }

        let response = URLResponse(
            url: url,
            mimeType: mimeType,
            expectedContentLength: data.count,
            textEncodingName: encodingName
        )
        guard taskRegistry.consumeIfActive(box.id) else { return }
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        let id = ObjectIdentifier(urlSchemeTask as AnyObject)
        taskRegistry.unregister(id)
    }

    private func finishWithError(_ box: SchemeTaskBox, _ error: Error) {
        guard taskRegistry.consumeIfActive(box.id) else { return }
        box.task.didFailWithError(error)
    }

    private func serveDocumentMediaAsync(
        path: String,
        url: URL,
        rangeHeader: String?,
        box: SchemeTaskBox
    ) {
        let token = String(path.dropFirst("/doc-media/".count))
        let resolved: ResolvedLocalMedia? = MainActor.assumeIsolated {
            resolveMedia(token)
        }
        guard let media = resolved else {
            finishWithError(box, NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist))
            return
        }

        let registry = taskRegistry
        mediaQueue.async {
            guard registry.isActive(box.id) else { return }
            Self.readAndDeliverMedia(
                media: media,
                url: url,
                rangeHeader: rangeHeader,
                box: box,
                registry: registry
            )
        }
    }

    nonisolated private static func readAndDeliverMedia(
        media: ResolvedLocalMedia,
        url: URL,
        rangeHeader: String?,
        box: SchemeTaskBox,
        registry: ActiveSchemeTaskRegistry
    ) {
        func failOnMain(_ code: Int) {
            DispatchQueue.main.async {
                guard registry.consumeIfActive(box.id) else { return }
                box.task.didFailWithError(NSError(domain: NSURLErrorDomain, code: code))
            }
        }

        // Open non-blocking and never follow a swapped leaf symlink
        let fd = Darwin.open(media.fileURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            failOnMain(NSURLErrorFileDoesNotExist)
            return
        }
        defer { Darwin.close(fd) }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG
        else {
            failOnMain(NSURLErrorNoPermissionsToReadFile)
            return
        }

        // Verify exact file identity (st_dev, st_ino) against the authorized snapshot (blocks TOCTOU leaf/ancestor symlink swap)
        if media.inode != 0 && (st.st_dev != media.deviceID || st.st_ino != media.inode) {
            failOnMain(NSURLErrorNoPermissionsToReadFile)
            return
        }

        let totalSize = UInt64(max(0, st.st_size))

        if let rangeHeader, let parsedRange = MediaByteRange.parse(rangeHeader, totalSize: totalSize) {
            switch parsedRange {
            case .unsatisfiable:
                let headers = [
                    "Content-Range": "bytes */\(totalSize)",
                    "Cache-Control": "no-store"
                ]
                guard let resp = HTTPURLResponse(url: url, statusCode: 416, httpVersion: "HTTP/1.1", headerFields: headers) else {
                    failOnMain(NSURLErrorBadServerResponse)
                    return
                }
                DispatchQueue.main.async {
                    guard registry.consumeIfActive(box.id) else { return }
                    box.task.didReceive(resp)
                    box.task.didFinish()
                }
                return

            case .range(let start, let requestedEnd):
                let cappedEnd = min(requestedEnd, start + maxChunkBytes - 1)
                let expectedCount = Int(cappedEnd - start + 1)
                guard let data = readExactBytes(fd: fd, offset: start, count: expectedCount) else {
                    failOnMain(NSURLErrorNetworkConnectionLost)
                    return
                }
                let actualEnd = start + UInt64(data.count) - 1
                let headers = [
                    "Content-Type": media.mimeType,
                    "Accept-Ranges": "bytes",
                    "Content-Range": "bytes \(start)-\(actualEnd)/\(totalSize)",
                    "Content-Length": "\(data.count)",
                    "Cache-Control": "no-store",
                    "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'"
                ]
                guard let resp = HTTPURLResponse(url: url, statusCode: 206, httpVersion: "HTTP/1.1", headerFields: headers) else {
                    failOnMain(NSURLErrorBadServerResponse)
                    return
                }
                DispatchQueue.main.async {
                    guard registry.consumeIfActive(box.id) else { return }
                    box.task.didReceive(resp)
                    box.task.didReceive(data)
                    box.task.didFinish()
                }
                return
            }
        }

        // Non-range full transfer (images or small non-range media, capped at 32 MiB)
        if totalSize > maxFullTransferBytes {
            failOnMain(NSURLErrorDataLengthExceedsMaximum)
            return
        }

        let headers = [
            "Content-Type": media.mimeType,
            "Accept-Ranges": "bytes",
            "Content-Length": "\(totalSize)",
            "Cache-Control": "no-store",
            "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'"
        ]
        guard let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) else {
            failOnMain(NSURLErrorBadServerResponse)
            return
        }

        guard registry.isActive(box.id) else { return }
        DispatchQueue.main.async {
            guard registry.isActive(box.id) else { return }
            box.task.didReceive(resp)
        }

        var offset: UInt64 = 0
        while offset < totalSize {
            guard registry.isActive(box.id) else { return }
            let toRead = Int(min(totalSize - offset, maxChunkBytes))
            guard let chunk = readExactBytes(fd: fd, offset: offset, count: toRead) else {
                failOnMain(NSURLErrorNetworkConnectionLost)
                return
            }
            offset += UInt64(chunk.count)
            DispatchQueue.main.async {
                guard registry.isActive(box.id) else { return }
                box.task.didReceive(chunk)
            }
        }

        DispatchQueue.main.async {
            guard registry.consumeIfActive(box.id) else { return }
            box.task.didFinish()
        }
    }

    /// Reads exactly `count` bytes from `fd` starting at `offset` via `pread`.
    /// Returns `nil` on I/O error or premature EOF (file truncated mid-transfer).
    nonisolated private static func readExactBytes(fd: Int32, offset: UInt64, count: Int) -> Data? {
        guard count > 0 else { return Data() }
        var data = Data(count: count)
        var totalRead = 0
        let ok = data.withUnsafeMutableBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress else { return false }
            while totalRead < count {
                let n = Darwin.pread(fd, base.advanced(by: totalRead), count - totalRead, off_t(offset + UInt64(totalRead)))
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if n == 0 {
                    // Premature EOF before expected length
                    return false
                }
                totalRead += n
            }
            return true
        }
        return ok ? data : nil
    }
}
