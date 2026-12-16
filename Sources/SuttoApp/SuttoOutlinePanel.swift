import AppKit
import SuttoCore

/// Zero-chrome Spotlight-style floating outline overlay (Shift+Cmd+O).
/// Mounted inside the document window so it never steals window focus or breaks fullscreen.
@MainActor
final class SuttoOutlineOverlayView: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var onSelectHeading: ((MarkdownHeadingItem) -> Void)?
    var onDismiss: (() -> Void)?

    private let backdropButton = NSButton()
    private let cardView = NSVisualEffectView()
    private let searchField = NSTextField()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()

    private var allHeadings: [MarkdownHeadingItem] = []
    private var filteredHeadings: [MarkdownHeadingItem] = []
    private var cardHeightConstraint: NSLayoutConstraint?
    private weak var previousFirstResponder: NSResponder?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        isHidden = true
        wantsLayer = true
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        backdropButton.title = ""
        backdropButton.isBordered = false
        backdropButton.isTransparent = true
        backdropButton.setAccessibilityElement(false)
        backdropButton.target = self
        backdropButton.action = #selector(backdropClicked)
        backdropButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdropButton)

        cardView.material = .hudWindow
        cardView.blendingMode = .withinWindow
        cardView.state = .active
        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = 12
        cardView.layer?.cornerCurve = .continuous
        cardView.layer?.borderWidth = 1
        cardView.layer?.masksToBounds = true
        cardView.translatesAutoresizingMaskIntoConstraints = false

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.24)
        shadow.shadowBlurRadius = 24
        shadow.shadowOffset = NSSize(width: 0, height: -8)
        cardView.shadow = shadow
        addSubview(cardView)

        let searchIcon = NSImageView()
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        searchIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        searchIcon.contentTintColor = .secondaryLabelColor
        searchIcon.translatesAutoresizingMaskIntoConstraints = false

        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 14, weight: .regular)
        searchField.placeholderString = L10n.tr("outline.placeholder", fallback: "Jump to heading…")
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let searchRow = NSStackView(views: [searchIcon, searchField])
        searchRow.orientation = .horizontal
        searchRow.alignment = .centerY
        searchRow.spacing = 8
        searchRow.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(searchRow)

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(divider)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("heading"))
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.rowHeight = 30
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.selectionHighlightStyle = .regular
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(tableClicked)

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(scrollView)

        emptyLabel.stringValue = L10n.tr("outline.empty", fallback: "No headings in this document")
        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.isHidden = true
        cardView.addSubview(emptyLabel)

        let widthConstraint = cardView.widthAnchor.constraint(equalToConstant: 420)
        widthConstraint.priority = .defaultHigh
        let heightConstraint = cardView.heightAnchor.constraint(equalToConstant: 120)
        heightConstraint.priority = .defaultHigh
        cardHeightConstraint = heightConstraint

        NSLayoutConstraint.activate([
            backdropButton.topAnchor.constraint(equalTo: topAnchor),
            backdropButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdropButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdropButton.bottomAnchor.constraint(equalTo: bottomAnchor),

            cardView.centerXAnchor.constraint(equalTo: centerXAnchor),
            cardView.topAnchor.constraint(equalTo: topAnchor, constant: 64),
            cardView.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -20),
            widthConstraint,
            cardView.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            cardView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            cardView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            heightConstraint,

            searchRow.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            searchRow.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
            searchRow.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -14),

            divider.topAnchor.constraint(equalTo: searchRow.bottomAnchor, constant: 10),
            divider.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 6),
            scrollView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -6),
            scrollView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -8),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor)
        ])

        updateAppearanceColors()
    }

    func updateAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            cardView.layer?.borderColor = SuttoTheme.hairlineSeparator.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearanceColors()
    }

    func present(headings: [MarkdownHeadingItem], currentLine: Int) {
        previousFirstResponder = window?.firstResponder
        allHeadings = headings
        searchField.stringValue = ""
        applyFilter(query: "", preferredLine: currentLine)
        updateAppearanceColors()
        // Frequency-gated motion: high-frequency keyboard panels open instantly (0 ms)
        layer?.opacity = 1
        isHidden = false
        window?.makeFirstResponder(searchField)
    }

    func dismiss(notify: Bool = true) {
        guard !isHidden else { return }
        isHidden = true
        let prior = previousFirstResponder
        previousFirstResponder = nil
        if notify {
            if let prior {
                window?.makeFirstResponder(prior)
            }
            onDismiss?()
        }
    }

    override func layout() {
        super.layout()
        if !isHidden {
            updateCardHeight()
        }
    }

    private func updateCardHeight() {
        let visibleRows = max(1, min(filteredHeadings.count, 9))
        let desiredHeight = CGFloat(56 + visibleRows * 32 + 12)
        let availableMax = bounds.height > 120 ? max(120, bounds.height - 88) : 360
        cardHeightConstraint?.constant = min(desiredHeight, min(360, availableMax))
    }

    private func applyFilter(query: String, preferredLine: Int? = nil) {
        filteredHeadings = MarkdownOutlineExtractor.filter(allHeadings, query: query)
        tableView.reloadData()
        if filteredHeadings.isEmpty {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            emptyLabel.stringValue = (trimmed.isEmpty || allHeadings.isEmpty)
                ? L10n.tr("outline.empty", fallback: "No headings in this document")
                : L10n.tr("outline.noMatches", fallback: "No matching headings")
            emptyLabel.isHidden = false
        } else {
            emptyLabel.isHidden = true
        }
        updateCardHeight()

        if !filteredHeadings.isEmpty {
            var targetRow = 0
            if let preferredLine {
                for (idx, h) in filteredHeadings.enumerated() where h.lineStart <= preferredLine {
                    targetRow = idx
                }
            }
            tableView.selectRowIndexes(IndexSet(integer: targetRow), byExtendingSelection: false)
            tableView.scrollRowToVisible(targetRow)
        }
    }

    @objc private func backdropClicked() {
        dismiss(notify: true)
    }

    @objc private func tableClicked() {
        commitSelection()
    }

    private func commitSelection() {
        let row = tableView.selectedRow
        guard row >= 0, row < filteredHeadings.count else {
            dismiss(notify: true)
            return
        }
        let chosen = filteredHeadings[row]
        dismiss(notify: false)
        onSelectHeading?(chosen)
    }

    func controlTextDidChange(_ obj: Notification) {
        applyFilter(query: searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            dismiss(notify: true)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            commitSelection()
            return true
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(delta: 1)
            return true
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(delta: -1)
            return true
        default:
            return false
        }
    }

    private func moveSelection(delta: Int) {
        guard !filteredHeadings.isEmpty else { return }
        let current = max(0, tableView.selectedRow)
        let next = (current + delta + filteredHeadings.count) % filteredHeadings.count
        tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        tableView.scrollRowToVisible(next)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        filteredHeadings.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < filteredHeadings.count else { return nil }
        let item = filteredHeadings[row]

        let id = NSUserInterfaceItemIdentifier("SuttoOutlineCell")
        let cell: SuttoOutlineCellView
        if let reused = tableView.makeView(withIdentifier: id, owner: self) as? SuttoOutlineCellView {
            cell = reused
        } else {
            cell = SuttoOutlineCellView()
            cell.identifier = id
        }

        let indent = CGFloat(max(0, item.level - 1) * 14 + 10)
        cell.configure(title: item.title, level: item.level, lineStart: item.lineStart, indent: indent)
        return cell
    }
}

@MainActor
private final class SuttoOutlineCellView: NSTableCellView {
    private let titleField = NSTextField(labelWithString: "")
    private let lineField = NSTextField(labelWithString: "")
    private var titleLeadingConstraint: NSLayoutConstraint!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleField.lineBreakMode = .byTruncatingTail
        titleField.translatesAutoresizingMaskIntoConstraints = false

        lineField.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        lineField.textColor = .tertiaryLabelColor
        lineField.alignment = .right
        lineField.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleField)
        addSubview(lineField)
        textField = titleField

        titleLeadingConstraint = titleField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10)
        NSLayoutConstraint.activate([
            titleLeadingConstraint,
            lineField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            lineField.centerYAnchor.constraint(equalTo: centerYAnchor),
            lineField.widthAnchor.constraint(greaterThanOrEqualToConstant: 36),
            titleField.trailingAnchor.constraint(lessThanOrEqualTo: lineField.leadingAnchor, constant: -8),
            titleField.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, level: Int, lineStart: Int, indent: CGFloat) {
        titleField.stringValue = title
        titleField.font = level <= 2
            ? .systemFont(ofSize: 13, weight: .semibold)
            : .systemFont(ofSize: 13, weight: .regular)
        titleField.textColor = level <= 2 ? .labelColor : .secondaryLabelColor
        titleLeadingConstraint.constant = indent
        lineField.stringValue = "L\(lineStart + 1)"
    }
}
