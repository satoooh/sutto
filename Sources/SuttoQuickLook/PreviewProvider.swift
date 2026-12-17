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

            let rawData = try Self.readPreviewData(at: fileURL)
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

    private static func readPreviewData(at url: URL) throws -> Data {
        do {
            return try POSIXFileIO.readRegularFileBounded(atPath: url.path, maxBytes: maxPreviewBytes)
        } catch POSIXFileReadError.posix(let code) {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        } catch POSIXFileReadError.notRegularFile {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
        } catch POSIXFileReadError.tooLarge {
            throw NSError(
                domain: NSCocoaErrorDomain,
                code: NSFileReadTooLargeError,
                userInfo: [NSLocalizedDescriptionKey: "Markdown file exceeds the 4 MiB Quick Look preview limit."]
            )
        }
    }
}
