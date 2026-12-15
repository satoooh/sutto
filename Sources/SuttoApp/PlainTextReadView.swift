import AppKit
import SuttoCore

@MainActor
public final class PlainTextReadView: NSScrollView {
    public let textView: NSTextView
    private var currentFontSize: CGFloat = 16

    public override init(frame frameRect: NSRect) {
        let contentStorage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        contentStorage.addTextLayoutManager(layoutManager)

        let container = NSTextContainer(
            size: NSSize(width: max(frameRect.width, 320), height: .greatestFiniteMagnitude)
        )
        container.widthTracksTextView = true
        container.heightTracksTextView = false
        layoutManager.textContainer = container

        let tv = NSTextView(frame: frameRect, textContainer: container)
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = false
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.backgroundColor = SuttoTheme.canvasBackground
        tv.drawsBackground = true

        self.textView = tv
        super.init(frame: frameRect)

        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        scrollerStyle = .overlay
        automaticallyAdjustsContentInsets = false
        borderType = .noBorder
        drawsBackground = true
        backgroundColor = SuttoTheme.canvasBackground
        contentView.postsBoundsChangedNotifications = true
        documentView = tv

        updateInsetsForReadingColumn()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func layout() {
        super.layout()
        updateInsetsForReadingColumn()
    }

    private func readingAttributes(fontSize: CGFloat) -> [NSAttributedString.Key: Any] {
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.68
        return [
            .font: font,
            .foregroundColor: SuttoTheme.primaryInk,
            .paragraphStyle: style
        ]
    }

    public func setText(_ text: String, fontSize: CGFloat) {
        currentFontSize = fontSize
        let attrs = readingAttributes(fontSize: fontSize)
        let savedSelection = textView.selectedRange()
        let savedOrigin = contentView.bounds.origin

        if let contentStorage = textView.textContentStorage, let storage = contentStorage.textStorage {
            contentStorage.performEditingTransaction {
                storage.replaceCharacters(
                    in: NSRange(location: 0, length: storage.length),
                    with: NSAttributedString(string: text, attributes: attrs)
                )
            }
            let len = storage.length
            let loc = min(savedSelection.location, len)
            let selLen = min(savedSelection.length, len - loc)
            textView.setSelectedRange(NSRange(location: loc, length: selLen))
        } else {
            textView.string = text
        }
        updateInsetsForReadingColumn()
        contentView.scroll(to: savedOrigin)
        reflectScrolledClipView(contentView)
    }

    public func applyDelta(oldRange: NSRange, replacement: String, fontSize: CGFloat) -> Bool {
        currentFontSize = fontSize
        guard let contentStorage = textView.textContentStorage,
              let storage = contentStorage.textStorage,
              oldRange.location >= 0,
              oldRange.location + oldRange.length <= storage.length
        else {
            return false
        }
        let attrs = readingAttributes(fontSize: fontSize)
        let savedSelection = textView.selectedRange()
        let deltaLen = (replacement as NSString).length - oldRange.length

        contentStorage.performEditingTransaction {
            storage.replaceCharacters(
                in: oldRange,
                with: NSAttributedString(string: replacement, attributes: attrs)
            )
        }

        let newTotal = storage.length
        let mappedLoc: Int
        if savedSelection.location >= oldRange.location + oldRange.length {
            mappedLoc = max(0, min(newTotal, savedSelection.location + deltaLen))
        } else {
            mappedLoc = max(0, min(newTotal, savedSelection.location))
        }
        let mappedLen = min(savedSelection.length, max(0, newTotal - mappedLoc))
        textView.setSelectedRange(NSRange(location: mappedLoc, length: mappedLen))
        return true
    }

    public func setTopContentInset(_ topInset: CGFloat) {
        let insets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
        if abs(contentInsets.top - topInset) >= 0.5 {
            let wasAtTop = contentView.bounds.origin.y <= -contentInsets.top + 1.0
            contentInsets = insets
            if wasAtTop {
                contentView.scroll(to: NSPoint(x: 0, y: -topInset))
                reflectScrolledClipView(contentView)
            }
        }
    }

    public func scrollToFraction(_ fraction: Double) {
        let clamped = min(max(fraction, 0.0), 1.0)
        let minY = -contentInsets.top
        let docHeight = textView.bounds.height
        let visHeight = contentView.bounds.height
        let maxY = max(minY, docHeight - visHeight)
        let targetY = minY + (maxY - minY) * clamped
        contentView.scroll(to: NSPoint(x: 0, y: targetY))
        reflectScrolledClipView(contentView)
    }

    private func updateInsetsForReadingColumn() {
        let targetColumnWidth = min(bounds.width - 64, currentFontSize * 40.0)
        let sideInset = max(32, floor((bounds.width - targetColumnWidth) * 0.5))
        textView.textContainerInset = NSSize(width: sideInset, height: 24)
    }
}
