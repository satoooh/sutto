import AppKit
import ImageIO
import SuttoCore
import UniformTypeIdentifiers

extension SuttoTextView {
    private static let maxClipboardImageDimension = 12_000

    public override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)) || item.action == #selector(pasteAsPlainText(_:)) {
            if isEditable && isSmartMarkdownEditingEnabled && !hasMarkedText() {
                if Self.pasteboardHasPasteableMedia(NSPasteboard.general) {
                    return true
                }
            }
        }
        return super.validateUserInterfaceItem(item)
    }

    public override func paste(_ sender: Any?) {
        pasteAsPlainText(sender)
    }

    public override func pasteAsPlainText(_ sender: Any?) {
        pasteFromPasteboard(NSPasteboard.general)
    }

    public func pasteFromPasteboard(_ pb: NSPasteboard) {
        let rawString = pb.string(forType: .string)

        // Check Finder-copied media file URLs before plain text when `.string` is absent or only lists the filenames
        if isSmartMarkdownEditingEnabled, !hasMarkedText() {
            let mediaURLs = Self.readFileURLs(from: pb).filter(Self.isMediaFileURL)
            if !mediaURLs.isEmpty {
                let isFilenameOnlyString: Bool
                if let s = rawString {
                    let trimmedLines = s
                        .components(separatedBy: .newlines)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    let expectedNames = Set(mediaURLs.map { $0.lastPathComponent })
                    let expectedPaths = Set(mediaURLs.map { $0.path })
                    isFilenameOnlyString = !trimmedLines.isEmpty && trimmedLines.allSatisfy {
                        expectedNames.contains($0) || expectedPaths.contains($0)
                    }
                } else {
                    isFilenameOnlyString = true
                }
                if isFilenameOnlyString {
                    onMediaDropped?(mediaURLs, selectedRange().location)
                    return
                }
            }
        }

        if let raw = rawString {
            if isSmartMarkdownEditingEnabled, !hasMarkedText(), selectedRange().length > 0 {
                let ns = string as NSString
                let sel = selectedRange()
                let inFence = currentFenceIndex(for: ns).isInsideNonMarkdownCodeFence(atUTF16Offset: sel.location)
                if let linkEdit = SmartMarkdownEditor.linkifySelection(
                    in: ns,
                    selectedRange: sel,
                    urlString: raw,
                    requireValidURL: true,
                    isInsideCodeFence: inFence
                ) {
                    applySmartEdit(linkEdit)
                    return
                }
            }
            let normalized = DocumentCodec.normalizeToLF(raw)
            insertText(normalized, replacementRange: selectedRange())
            return
        }

        // Clipboard image paste (screenshots / Copy Image) into Markdown when no plain text is present
        guard isSmartMarkdownEditingEnabled, !hasMarkedText() else { return }
        if let pngData = Self.extractSafeClipboardPNGData(from: pb) {
            onClipboardImagePasted?(pngData, selectedRange())
        }
    }

    private static func readFileURLs(from pb: NSPasteboard) -> [URL] {
        guard let urls = pb.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] else {
            return []
        }
        return urls.filter { $0.isFileURL && !$0.hasDirectoryPath }
    }

    private static func isMediaFileURL(_ url: URL) -> Bool {
        let cat = MediaAttachmentPolicy.classify(url: url)
        return cat == .image || cat == .video
    }

    private static func pasteboardHasPasteableMedia(_ pb: NSPasteboard) -> Bool {
        if let types = pb.types, types.contains(.png) || types.contains(.tiff) {
            return true
        }
        return readFileURLs(from: pb).contains(where: isMediaFileURL)
    }

    /// Validates image dimensions via ImageIO BEFORE decoding full pixels and always normalizes
    /// the output into genuine PNG bytes (even if a TIFF payload was mislabeled as `.png`).
    private static func extractSafeClipboardPNGData(from pb: NSPasteboard) -> Data? {
        let candidates: [(NSPasteboard.PasteboardType, Int)] = [
            (.png, ClipboardImagePolicy.maxImageBytes),
            (.tiff, ClipboardImagePolicy.maxImageBytes * 4)
        ]
        for (pbType, maxInputBytes) in candidates {
            guard let raw = pb.data(forType: pbType),
                  !raw.isEmpty,
                  raw.count <= maxInputBytes,
                  let source = CGImageSourceCreateWithData(raw as CFData, nil),
                  CGImageSourceGetCount(source) > 0,
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0,
                  width <= maxClipboardImageDimension,
                  height <= maxClipboardImageDimension
            else {
                continue
            }

            // If input is genuinely PNG and already within size cap, preserve bytes directly
            if let sourceType = CGImageSourceGetType(source) as String?,
               sourceType == UTType.png.identifier,
               raw.count <= ClipboardImagePolicy.maxImageBytes
            {
                return raw
            }

            // Otherwise transcode cleanly to genuine PNG via ImageIO
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            let outData = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(outData, UTType.png.identifier as CFString, 1, nil) else {
                continue
            }
            CGImageDestinationAddImage(dest, cgImage, nil)
            guard CGImageDestinationFinalize(dest),
                  outData.length > 0,
                  outData.length <= ClipboardImagePolicy.maxImageBytes
            else {
                continue
            }
            return outData as Data
        }
        return nil
    }

    public override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        var types = super.acceptableDragTypes
        if !types.contains(.fileURL) {
            types.append(.fileURL)
        }
        return types
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let classified = classifyDroppedFiles(sender)
        cachedDragClassification = classified
        if let intent = classified.intent {
            if preDragSelectedRanges == nil {
                preDragSelectedRanges = selectedRanges
                preDragSelectionAffinity = selectionAffinity
            }
            publishDropIntent(intent)
            if !classified.mediaURLs.isEmpty && !hasMarkedText() {
                updateDropInsertionCaret(for: sender)
            }
            return .copy
        }
        return super.draggingEntered(sender)
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let classified = cachedDragClassification ?? classifyDroppedFiles(sender)
        if let intent = classified.intent {
            publishDropIntent(intent)
            if !classified.mediaURLs.isEmpty && !hasMarkedText() {
                updateDropInsertionCaret(for: sender)
            }
            return .copy
        }
        return super.draggingUpdated(sender)
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) {
        resetDragSession(restoreSelection: true)
        super.draggingExited(sender)
    }

    public override func draggingEnded(_ sender: NSDraggingInfo) {
        resetDragSession(restoreSelection: true)
        super.draggingEnded(sender)
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let classified = cachedDragClassification ?? classifyDroppedFiles(sender)
        resetDragSession(restoreSelection: false)
        if !classified.mediaURLs.isEmpty {
            let localPoint = convert(sender.draggingLocation, from: nil)
            let dropIndex = min(characterIndexForInsertion(at: localPoint), (string as NSString).length)
            onMediaDropped?(classified.mediaURLs, dropIndex)
            if !classified.documentURLs.isEmpty {
                onFilesDropped?(classified.documentURLs)
            }
            return true
        }
        if !classified.documentURLs.isEmpty {
            onFilesDropped?(classified.documentURLs)
            return true
        }
        return super.performDragOperation(sender)
    }

    private func resetDragSession(restoreSelection: Bool) {
        if restoreSelection {
            if let saved = preDragSelectedRanges {
                preDragSelectedRanges = nil
                if !hasMarkedText() {
                    restoreClampedSelection(saved, affinity: preDragSelectionAffinity)
                }
            }
        } else {
            preDragSelectedRanges = nil
        }
        cachedDragClassification = nil
        publishDropIntent(nil)
    }

    private func publishDropIntent(_ intent: EditorDropIntent?) {
        guard intent != lastPublishedDropIntent else { return }
        lastPublishedDropIntent = intent
        onDropIntentChanged?(intent)
    }

    private func updateDropInsertionCaret(for info: NSDraggingInfo) {
        let localPoint = convert(info.draggingLocation, from: nil)
        let idx = min(characterIndexForInsertion(at: localPoint), (string as NSString).length)
        if selectedRange().location != idx || selectedRange().length != 0 {
            setSelectedRange(NSRange(location: idx, length: 0))
        }
    }

    private func classifyDroppedFiles(_ info: NSDraggingInfo) -> (mediaURLs: [URL], documentURLs: [URL], intent: EditorDropIntent?) {
        let urls = Self.readFileURLs(from: info.draggingPasteboard)
        guard !urls.isEmpty else { return ([], [], nil) }
        var images = 0
        var videos = 0
        var mediaURLs: [URL] = []
        var docURLs: [URL] = []
        for url in urls {
            switch MediaAttachmentPolicy.classify(url: url) {
            case .image:
                images += 1
                mediaURLs.append(url)
            case .video:
                videos += 1
                mediaURLs.append(url)
            case .document:
                docURLs.append(url)
            case .unsupported:
                break
            }
        }
        if !mediaURLs.isEmpty && !docURLs.isEmpty {
            return (
                mediaURLs,
                docURLs,
                .insertMediaAndOpenDocuments(mediaCount: mediaURLs.count, docCount: docURLs.count)
            )
        }
        if !mediaURLs.isEmpty {
            let intent: EditorDropIntent
            if images > 0 && videos == 0 {
                intent = .insertImages(images)
            } else if videos > 0 && images == 0 {
                intent = .insertVideos(videos)
            } else {
                intent = .insertMedia(mediaURLs.count)
            }
            return (mediaURLs, docURLs, intent)
        }
        if !docURLs.isEmpty {
            return ([], docURLs, .openDocuments(docURLs.count))
        }
        return ([], [], nil)
    }
}
