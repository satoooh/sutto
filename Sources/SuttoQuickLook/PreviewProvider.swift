import Darwin
import Foundation
import QuickLookUI
import SuttoCore
import UniformTypeIdentifiers

@objc(SuttoQuickLookPreviewProvider)
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    private static let maxPreviewBytes = 4 * 1024 * 1024

    func providePreview(
        for request: QLFilePreviewRequest,
        completionHandler handler: @escaping (QLPreviewReply?, Error?) -> Void
    ) {
        let fileURL = request.fileURL
        let title = fileURL.lastPathComponent

        let reply = QLPreviewReply(
            dataOfContentType: .html,
            contentSize: CGSize(width: 820, height: 960)
        ) { replyToUpdate in
            replyToUpdate.stringEncoding = .utf8
            replyToUpdate.title = title

            let rawData = try Self.readRegularFileBounded(at: fileURL, maxBytes: Self.maxPreviewBytes)
            let decoded = try DocumentCodec.decode(rawData)
            let settings = ExtensionSettings(githubAlertsEnabled: true, texMathEnabled: false, mermaidEnabled: false, markmapEnabled: false)
            let rendered = MarkdownRenderer.render(decoded.text, settings: settings)
            let html = MarkdownExportHTML.buildStandaloneDocument(
                title: title,
                rendered: rendered,
                forceLightPaper: false
            )
            return Data(html.utf8)
        }
        handler(reply, nil)
    }

    private static func readRegularFileBounded(at url: URL, maxBytes: Int) throws -> Data {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer { Darwin.close(fd) }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
        }
        if st.st_size > maxBytes {
            throw NSError(
                domain: NSCocoaErrorDomain,
                code: NSFileReadTooLargeError,
                userInfo: [NSLocalizedDescriptionKey: "Markdown file exceeds the 4 MiB Quick Look preview limit."]
            )
        }

        let limit = maxBytes + 1
        var out = Data()
        out.reserveCapacity(Int(min(Int64(maxBytes), max(0, st.st_size))))
        var buf = [UInt8](repeating: 0, count: 65536)

        while true {
            let n = buf.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, min(raw.count, limit - out.count))
            }
            if n < 0 {
                if errno == EINTR { continue }
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            if n == 0 { break }
            out.append(contentsOf: buf[0..<n])
            if out.count > maxBytes {
                throw NSError(
                    domain: NSCocoaErrorDomain,
                    code: NSFileReadTooLargeError,
                    userInfo: [NSLocalizedDescriptionKey: "Markdown file exceeds the 4 MiB Quick Look preview limit."]
                )
            }
        }
        return out
    }
}
