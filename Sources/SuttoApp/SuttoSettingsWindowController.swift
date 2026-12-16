import AppKit
import QuartzCore
import SuttoCore

/// Apple macOS HIG Settings window (`⌘,`) using a native `.preference` toolbar,
/// visual Light / Dark / System appearance cards, inset grouped cards with
/// native `NSSwitch` controls, and explicit Auto Layout constraint chains
/// that prevent container collapse or hit-test clipping.
@MainActor
final class SuttoSettingsWindowController: NSWindowController, NSToolbarDelegate {
    enum SettingsTab: String, CaseIterable {
        case general
        case preview
        case system

        var toolbarItemIdentifier: NSToolbarItem.Identifier {
            NSToolbarItem.Identifier("sutto.settings.tab.\(rawValue)")
        }

        var title: String {
            switch self {
            case .general:
                return L10n.tr("settings.tab.general", fallback: "General")
            case .preview:
                return L10n.tr("settings.tab.preview", fallback: "Preview")
            case .system:
                return L10n.tr("settings.tab.system", fallback: "System")
            }
        }

        var symbolName: String {
            switch self {
            case .general:
                return "gearshape"
            case .preview:
                return "doc.richtext"
            case .system:
                return "terminal"
            }
        }
    }

    private static let paneWidth: CGFloat = 520

    private let preferencesStore: AppPreferencesStore
    private let extensionStore: ExtensionSettingsStore
    private weak var updater: SuttoUpdater?
    private let observerBag = ObserverBag()

    private(set) var selectedTab: SettingsTab = .general
    private var panes: [SettingsTab: NSView] = [:]
    private let paneHostView = NSView()
    private var activePaneConstraints: [NSLayoutConstraint] = []

    // Controls — General
    private let themePicker = AppearancePickerView()
    private let fontStyleControl = NSSegmentedControl(labels: [], trackingMode: .selectOne, target: nil, action: nil)
    private let lineWidthControl = NSSegmentedControl(labels: [], trackingMode: .selectOne, target: nil, action: nil)
    private let tabWidthControl = NSSegmentedControl(labels: [], trackingMode: .selectOne, target: nil, action: nil)
    private let syntaxHighlightSwitch = SettingsSwitchRow.makeSwitch()
    private let autosaveSwitch = SettingsSwitchRow.makeSwitch()
    private let autoReloadSwitch = SettingsSwitchRow.makeSwitch()

    // Controls — Preview
    private let remoteMediaSwitch = SettingsSwitchRow.makeSwitch()
    private let alertsSwitch = SettingsSwitchRow.makeSwitch()
    private let mathSwitch = SettingsSwitchRow.makeSwitch()
    private let mermaidSwitch = SettingsSwitchRow.makeSwitch()
    private let markmapSwitch = SettingsSwitchRow.makeSwitch()

    // Controls — System
    private let autoCheckUpdatesSwitch = SettingsSwitchRow.makeSwitch()
    private let autoDownloadUpdatesSwitch = SettingsSwitchRow.makeSwitch()
    private let checkNowButton = NSButton(title: "", target: nil, action: nil)
    private let updatesStatusLabel = NSTextField(labelWithString: "")
    private let cliStatusLabel = NSTextField(labelWithString: "")
    private let installCLIButton = NSButton(title: "", target: nil, action: nil)

    // Internal testing hooks (used by BenchAndCaptureRunner GUI E2E verification)
    static let bodyLabelIdentifier = NSUserInterfaceItemIdentifier("sutto.settings.bodyLabel")
    static let statusLabelIdentifier = NSUserInterfaceItemIdentifier("sutto.settings.statusLabel")

    var appearancePickerForTesting: NSView { themePicker }
    var installCLIButtonForTesting: NSButton { installCLIButton }
    var themeCardsForTesting: [AppearancePreference: NSControl] {
        themePicker.cardsByPreference
    }
    var mathSwitchForTesting: NSSwitch { mathSwitch }
    var alertsSwitchForTesting: NSSwitch { alertsSwitch }
    var mermaidSwitchForTesting: NSSwitch { mermaidSwitch }
    var markmapSwitchForTesting: NSSwitch { markmapSwitch }
    var remoteMediaSwitchForTesting: NSSwitch { remoteMediaSwitch }
    var syntaxHighlightSwitchForTesting: NSSwitch { syntaxHighlightSwitch }
    var autosaveSwitchForTesting: NSSwitch { autosaveSwitch }
    var autoReloadSwitchForTesting: NSSwitch { autoReloadSwitch }
    var fontStyleControlForTesting: NSSegmentedControl { fontStyleControl }
    var lineWidthControlForTesting: NSSegmentedControl { lineWidthControl }
    var tabWidthControlForTesting: NSSegmentedControl { tabWidthControl }

    init(
        preferencesStore: AppPreferencesStore,
        extensionStore: ExtensionSettingsStore,
        updater: SuttoUpdater
    ) {
        self.preferencesStore = preferencesStore
        self.extensionStore = extensionStore
        self.updater = updater

        let window = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.paneWidth, height: 360),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = SettingsTab.general.title
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.toolbarStyle = .preference
        window.backgroundColor = .windowBackgroundColor
        window.center()

        super.init(window: window)
        window.onTabShortcut = { [weak self] index in
            guard let self, SettingsTab.allCases.indices.contains(index) else { return }
            let target = SettingsTab.allCases[index]
            if target != self.selectedTab {
                // Frequency-gated motion: keyboard tab switches stay crisp and instant
                self.selectTab(target, animated: false)
            }
        }

        configureToolbar(on: window)
        configureContentHost(on: window)
        buildAllPanes()
        refreshFromStores()
        selectTab(.general, animated: false)

        observerBag.addObserver(forName: AppDelegate.appPreferencesDidChangeNotification) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshFromStores()
            }
        }
        observerBag.addObserver(forName: AppDelegate.extensionSettingsDidChangeNotification) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshFromStores()
            }
        }
        observerBag.addObserver(forName: SuttoUpdater.stateDidChangeNotification) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshFromStores()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showSettings() {
        refreshFromStores()
        if let window {
            let clamped = clampFrameToVisibleScreen(window.frame, on: window)
            if clamped != window.frame {
                window.setFrame(clamped, display: false)
            }
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func selectTab(_ tab: SettingsTab, animated: Bool) {
        guard let pane = panes[tab], let window else { return }
        selectedTab = tab
        window.title = tab.title
        window.toolbar?.selectedItemIdentifier = tab.toolbarItemIdentifier

        NSLayoutConstraint.deactivate(activePaneConstraints)
        for subview in paneHostView.subviews {
            subview.removeFromSuperview()
        }

        pane.translatesAutoresizingMaskIntoConstraints = false
        pane.alphaValue = (animated && !SuttoTheme.shouldReduceMotion) ? 0.0 : 1.0
        paneHostView.addSubview(pane)
        activePaneConstraints = [
            pane.topAnchor.constraint(equalTo: paneHostView.topAnchor),
            pane.leadingAnchor.constraint(equalTo: paneHostView.leadingAnchor),
            pane.trailingAnchor.constraint(equalTo: paneHostView.trailingAnchor),
            pane.widthAnchor.constraint(equalToConstant: Self.paneWidth)
        ]
        NSLayoutConstraint.activate(activePaneConstraints)

        pane.layoutSubtreeIfNeeded()
        let targetContentHeight = max(220, ceil(pane.fittingSize.height))
        let targetContentSize = NSSize(width: Self.paneWidth, height: targetContentHeight)

        let currentFrame = window.frame
        let newFrameRect = window.frameRect(forContentRect: NSRect(origin: .zero, size: targetContentSize))
        let deltaH = newFrameRect.height - currentFrame.height
        let pinnedOrigin = NSPoint(x: currentFrame.origin.x, y: currentFrame.origin.y - deltaH)
        let targetFrame = clampFrameToVisibleScreen(NSRect(origin: pinnedOrigin, size: newFrameRect.size), on: window)

        // Apply window frame synchronously so rapid pointer->keyboard switches can never race
        // with an in-flight NSWindow frame animation and clip rows out of the content view.
        window.setFrame(targetFrame, display: true)
        window.layoutIfNeeded()

        if animated && !SuttoTheme.shouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = SuttoTheme.easeOutTimingFunction
                pane.animator().alphaValue = 1.0
            }
        } else {
            pane.alphaValue = 1.0
        }
    }

    private func clampFrameToVisibleScreen(_ frame: NSRect, on window: NSWindow) -> NSRect {
        guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else {
            return frame
        }
        var clamped = frame
        if clamped.minY < visible.minY {
            clamped.origin.y = visible.minY
        }
        if clamped.maxY > visible.maxY {
            clamped.origin.y = max(visible.minY, visible.maxY - clamped.height)
        }
        if clamped.minX < visible.minX {
            clamped.origin.x = visible.minX
        }
        if clamped.maxX > visible.maxX {
            clamped.origin.x = max(visible.minX, visible.maxX - clamped.width)
        }
        return clamped
    }

    /// Returns all interactive controls currently visible on the selected tab for automated geometry & hitTest checks.
    func interactiveControlsForTesting() -> [(name: String, view: NSView)] {
        switch selectedTab {
        case .general:
            return [
                ("theme.system", themePicker.card(for: .system)),
                ("theme.light", themePicker.card(for: .light)),
                ("theme.dark", themePicker.card(for: .dark)),
                ("segmented.fontStyle", fontStyleControl),
                ("segmented.lineWidth", lineWidthControl),
                ("segmented.tabWidth", tabWidthControl),
                ("switch.syntaxHighlight", syntaxHighlightSwitch),
                ("switch.autosave", autosaveSwitch),
                ("switch.autoReload", autoReloadSwitch)
            ]
        case .preview:
            var items: [(String, NSView)] = [
                ("switch.remoteMedia", remoteMediaSwitch)
            ]
            if MarkdownPreviewController.hasBundledExtensionsDirectory() {
                items.append(("switch.alerts", alertsSwitch))
                items.append(("switch.math", mathSwitch))
                items.append(("switch.mermaid", mermaidSwitch))
                items.append(("switch.markmap", markmapSwitch))
            }
            return items
        case .system:
            return [
                ("button.installCLI", installCLIButton),
                ("switch.autoCheckUpdates", autoCheckUpdatesSwitch),
                ("switch.autoDownloadUpdates", autoDownloadUpdatesSwitch),
                ("button.checkNow", checkNowButton)
            ]
        }
    }

    // MARK: - Toolbar

    private func configureToolbar(on window: NSWindow) {
        let toolbar = NSToolbar(identifier: "SuttoSettingsToolbar")
        toolbar.delegate = self
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        toolbar.displayMode = .iconAndLabel
        window.toolbar = toolbar
        toolbar.selectedItemIdentifier = SettingsTab.general.toolbarItemIdentifier
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.toolbarItemIdentifier)
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.toolbarItemIdentifier)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.toolbarItemIdentifier)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard let tab = SettingsTab.allCases.first(where: { $0.toolbarItemIdentifier == itemIdentifier }) else {
            return nil
        }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = tab.title
        item.paletteLabel = tab.title
        item.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: tab.title)
        item.target = self
        item.action = #selector(toolbarTabClicked(_:))
        return item
    }

    @objc private func toolbarTabClicked(_ sender: NSToolbarItem) {
        guard let tab = SettingsTab.allCases.first(where: { $0.toolbarItemIdentifier == sender.itemIdentifier }) else {
            return
        }
        guard tab != selectedTab else { return }
        selectTab(tab, animated: true)
    }

    // MARK: - Pane Construction

    private func configureContentHost(on window: NSWindow) {
        guard let contentView = window.contentView else { return }
        paneHostView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(paneHostView)
        NSLayoutConstraint.activate([
            paneHostView.topAnchor.constraint(equalTo: contentView.topAnchor),
            paneHostView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            paneHostView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            paneHostView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
    }

    private func buildAllPanes() {
        panes[.general] = buildGeneralPane()
        panes[.preview] = buildPreviewPane()
        panes[.system] = buildSystemPane()
    }

    private func buildGeneralPane() -> NSView {
        // 1. Visual Appearance Picker Card
        themePicker.onSelect = { [weak self] appearance in
            self?.applySelectedAppearance(appearance)
        }
        let appearanceCard = SettingsCardView(rows: [themePicker], dividerLeadingInset: 14)
        let appearanceSection = SettingsSectionView(
            title: L10n.tr("settings.section.appearance", fallback: "Appearance"),
            card: appearanceCard
        )

        // 2. Typography & Layout Card
        configureSegmentedControl(
            fontStyleControl,
            labels: [
                L10n.tr("settings.editor.font.mono", fallback: "SF Mono"),
                L10n.tr("settings.editor.font.proportional", fallback: "SF Pro"),
                L10n.tr("settings.editor.font.menlo", fallback: "Menlo")
            ],
            action: #selector(fontStyleChanged(_:))
        )
        configureSegmentedControl(
            lineWidthControl,
            labels: [
                L10n.tr("settings.editor.width.narrow", fallback: "Narrow"),
                L10n.tr("settings.editor.width.standard", fallback: "Standard"),
                L10n.tr("settings.editor.width.wide", fallback: "Wide")
            ],
            action: #selector(lineWidthChanged(_:))
        )
        configureSegmentedControl(
            tabWidthControl,
            labels: [
                L10n.tr("settings.editor.tab.2", fallback: "2 Spaces"),
                L10n.tr("settings.editor.tab.4", fallback: "4 Spaces")
            ],
            action: #selector(tabWidthChanged(_:))
        )

        let fontRow = SettingsSegmentedRow(
            title: L10n.tr("settings.editor.font", fallback: "Editor Font"),
            control: fontStyleControl
        )
        let widthRow = SettingsSegmentedRow(
            title: L10n.tr("settings.editor.width", fallback: "Line Width"),
            control: lineWidthControl
        )
        let tabRow = SettingsSegmentedRow(
            title: L10n.tr("settings.editor.tab", fallback: "Tab Width"),
            control: tabWidthControl
        )

        // 3. Editing & Saving Card
        syntaxHighlightSwitch.target = self
        syntaxHighlightSwitch.action = #selector(syntaxHighlightToggled(_:))
        autosaveSwitch.target = self
        autosaveSwitch.action = #selector(autosaveToggled(_:))
        autoReloadSwitch.target = self
        autoReloadSwitch.action = #selector(autoReloadToggled(_:))

        let syntaxRow = SettingsSwitchRow(
            icon: nil,
            title: L10n.tr("settings.editing.syntaxHighlight", fallback: "Highlight Markdown syntax in editor"),
            subtitle: L10n.tr("settings.editing.syntaxHighlight.subtitle", fallback: "Color headings, emphasis, links, and code in the editor."),
            toggleSwitch: syntaxHighlightSwitch
        )
        let autosaveRow = SettingsSwitchRow(
            icon: nil,
            title: L10n.tr("settings.autosave.title", fallback: "Automatically save changes to saved files"),
            subtitle: L10n.tr("settings.autosave.caption", fallback: "Untitled documents aren’t saved to a file until you press ⌘S (a local recovery draft protects unsaved text)."),
            toggleSwitch: autosaveSwitch
        )
        let autoReloadRow = SettingsSwitchRow(
            icon: nil,
            title: L10n.tr("settings.editing.autoReload", fallback: "Reload unmodified files automatically when changed externally"),
            subtitle: L10n.tr("settings.editing.autoReload.subtitle", fallback: "Refresh clean files when another app edits them on disk."),
            toggleSwitch: autoReloadSwitch
        )

        let editingCard = SettingsCardView(
            rows: [fontRow, widthRow, tabRow, syntaxRow, autosaveRow, autoReloadRow],
            dividerLeadingInset: 14
        )
        let editingSection = SettingsSectionView(
            title: L10n.tr("settings.section.editing", fallback: "Editing & Saving"),
            card: editingCard
        )

        return makePaneContainer(sections: [appearanceSection, editingSection])
    }

    private func configureSegmentedControl(_ control: NSSegmentedControl, labels: [String], action: Selector) {
        control.segmentCount = labels.count
        control.segmentStyle = .rounded
        control.controlSize = .small
        control.trackingMode = .selectOne
        for (idx, label) in labels.enumerated() {
            control.setLabel(label, forSegment: idx)
        }
        control.target = self
        control.action = action
        control.translatesAutoresizingMaskIntoConstraints = false
    }

    private func buildPreviewPane() -> NSView {
        var sections: [NSView] = []

        // 1. Media section
        remoteMediaSwitch.target = self
        remoteMediaSwitch.action = #selector(remoteMediaToggled(_:))
        let remoteMediaRow = SettingsSwitchRow(
            icon: SettingsIconBadge(symbolName: "photo.on.rectangle.angled", tint: .systemBlue),
            title: L10n.tr("settings.preview.remoteMedia", fallback: "Load remote HTTPS images and videos"),
            subtitle: L10n.tr("settings.preview.remoteMediaCaption", fallback: "Document-folder and dropped media render offline."),
            toggleSwitch: remoteMediaSwitch
        )
        let mediaCard = SettingsCardView(rows: [remoteMediaRow], dividerLeadingInset: 50)
        sections.append(
            SettingsSectionView(
                title: L10n.tr("settings.section.media", fallback: "Media"),
                card: mediaCard
            )
        )

        // 2. Bundled Extensions section (GitHub Alerts, TeX Math, Mermaid)
        if MarkdownPreviewController.hasBundledExtensionsDirectory() {
            alertsSwitch.target = self
            alertsSwitch.action = #selector(extensionToggled(_:))
            mathSwitch.target = self
            mathSwitch.action = #selector(extensionToggled(_:))
            mermaidSwitch.target = self
            mermaidSwitch.action = #selector(extensionToggled(_:))
            markmapSwitch.target = self
            markmapSwitch.action = #selector(extensionToggled(_:))

            let alertsRow = SettingsSwitchRow(
                icon: SettingsIconBadge(symbolName: "exclamationmark.bubble.fill", tint: .systemBlue),
                title: L10n.tr("menu.view.ext.alerts", fallback: "GitHub Alerts"),
                subtitle: L10n.tr("settings.preview.alerts.subtitle", fallback: "Render [!NOTE], [!TIP], [!WARNING], and other callouts."),
                toggleSwitch: alertsSwitch
            )
            let mathRow = SettingsSwitchRow(
                icon: SettingsIconBadge(symbolName: "function", tint: .systemPurple),
                title: L10n.tr("menu.view.ext.math", fallback: "TeX Math (KaTeX)"),
                subtitle: L10n.tr("settings.preview.math.subtitle", fallback: "Render inline $…$ and block $$…$$ equations offline with KaTeX."),
                toggleSwitch: mathSwitch
            )
            let mermaidRow = SettingsSwitchRow(
                icon: SettingsIconBadge(symbolName: "point.3.connected.trianglepath.dotted", tint: .systemTeal),
                title: L10n.tr("menu.view.ext.mermaid", fallback: "Mermaid Diagrams"),
                subtitle: L10n.tr("settings.preview.mermaid.subtitle", fallback: "Render fenced mermaid code blocks as SVG diagrams offline."),
                toggleSwitch: mermaidSwitch
            )
            let markmapRow = SettingsSwitchRow(
                icon: SettingsIconBadge(symbolName: "flowchart", tint: .systemIndigo),
                title: L10n.tr("menu.view.ext.markmap", fallback: "Markmap Mind Maps"),
                subtitle: L10n.tr("settings.preview.markmap.subtitle", fallback: "Render markmap blocks and full documents as interactive mind maps."),
                toggleSwitch: markmapSwitch
            )

            let extCard = SettingsCardView(
                rows: [alertsRow, mathRow, mermaidRow, markmapRow],
                dividerLeadingInset: 50
            )
            sections.append(
                SettingsSectionView(
                    title: L10n.tr("settings.section.extensions", fallback: "Extensions"),
                    card: extCard
                )
            )
        }

        return makePaneContainer(sections: sections)
    }

    private func buildSystemPane() -> NSView {
        // 1. CLI section
        cliStatusLabel.font = .systemFont(ofSize: 11.5)
        cliStatusLabel.textColor = .secondaryLabelColor
        cliStatusLabel.lineBreakMode = .byTruncatingMiddle
        cliStatusLabel.maximumNumberOfLines = 1
        cliStatusLabel.identifier = Self.statusLabelIdentifier

        installCLIButton.title = L10n.tr("settings.cli.install", fallback: "Install…")
        installCLIButton.bezelStyle = .rounded
        installCLIButton.controlSize = .regular
        installCLIButton.target = self
        installCLIButton.action = #selector(installCLIClicked(_:))

        let cliRow = SettingsActionRow(
            icon: SettingsIconBadge(symbolName: "terminal.fill", tint: .secondaryLabelColor),
            title: L10n.tr("settings.cli.title", fallback: "‘sutto’ Command"),
            subtitleLabel: cliStatusLabel,
            button: installCLIButton
        )

        let cliHintRow = SettingsHintRow(
            text: L10n.tr("settings.cli.hint", fallback: "sutto README.md  ·  cat notes.md | sutto")
        )

        let cliCard = SettingsCardView(rows: [cliRow, cliHintRow], dividerLeadingInset: 14)
        let cliSection = SettingsSectionView(
            title: L10n.tr("settings.section.cli", fallback: "Command Line Tool"),
            card: cliCard
        )

        // 2. Software Updates section
        autoCheckUpdatesSwitch.target = self
        autoCheckUpdatesSwitch.action = #selector(autoCheckUpdatesToggled(_:))
        autoDownloadUpdatesSwitch.target = self
        autoDownloadUpdatesSwitch.action = #selector(autoDownloadUpdatesToggled(_:))

        let autoCheckRow = SettingsSwitchRow(
            icon: nil,
            title: L10n.tr("settings.updates.autoCheck", fallback: "Automatically check for updates"),
            subtitle: nil,
            toggleSwitch: autoCheckUpdatesSwitch
        )
        let autoDownloadRow = SettingsSwitchRow(
            icon: nil,
            title: L10n.tr("settings.updates.autoDownload", fallback: "Automatically download and install updates"),
            subtitle: nil,
            toggleSwitch: autoDownloadUpdatesSwitch
        )

        updatesStatusLabel.font = .systemFont(ofSize: 12)
        updatesStatusLabel.textColor = .secondaryLabelColor
        updatesStatusLabel.lineBreakMode = .byWordWrapping
        updatesStatusLabel.maximumNumberOfLines = 2
        updatesStatusLabel.identifier = Self.bodyLabelIdentifier

        checkNowButton.title = L10n.tr("settings.updates.checkNow", fallback: "Check Now…")
        checkNowButton.bezelStyle = .rounded
        checkNowButton.controlSize = .regular
        checkNowButton.target = self
        checkNowButton.action = #selector(checkForUpdatesNow(_:))

        let checkRow = SettingsActionRow(
            icon: SettingsIconBadge(symbolName: "arrow.triangle.2.circlepath", tint: .systemGreen),
            title: L10n.tr("settings.updates.currentVersion", fallback: "Current Version"),
            subtitleLabel: updatesStatusLabel,
            button: checkNowButton
        )

        let updatesCard = SettingsCardView(
            rows: [autoCheckRow, autoDownloadRow, checkRow],
            dividerLeadingInset: 14
        )
        let updatesSection = SettingsSectionView(
            title: L10n.tr("settings.section.updates", fallback: "Software Updates"),
            card: updatesCard
        )

        return makePaneContainer(sections: [cliSection, updatesSection])
    }

    private func makePaneContainer(sections: [NSView]) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        var previous: NSView?
        for section in sections {
            section.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(section)
            NSLayoutConstraint.activate([
                section.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
                section.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20)
            ])
            if let prev = previous {
                section.topAnchor.constraint(equalTo: prev.bottomAnchor, constant: 18).isActive = true
            } else {
                section.topAnchor.constraint(equalTo: container.topAnchor, constant: 18).isActive = true
            }
            previous = section
        }

        if let last = previous {
            last.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -22).isActive = true
        }
        return container
    }

    // MARK: - State Sync

    private func refreshFromStores() {
        let prefs = preferencesStore.load()
        themePicker.selectedPreference = prefs.appearance
        if let idx = EditorFontStyle.allCases.firstIndex(of: prefs.editorFontStyle) {
            fontStyleControl.selectedSegment = idx
        }
        if let idx = EditorLineWidth.allCases.firstIndex(of: prefs.editorLineWidth) {
            lineWidthControl.selectedSegment = idx
        }
        if let idx = TabWidthPreference.allCases.firstIndex(of: prefs.tabWidth) {
            tabWidthControl.selectedSegment = idx
        }

        syntaxHighlightSwitch.state = prefs.syntaxHighlightingEnabled ? .on : .off
        autosaveSwitch.state = prefs.autosaveEnabled ? .on : .off
        autoReloadSwitch.state = prefs.autoReloadCleanFilesEnabled ? .on : .off
        remoteMediaSwitch.state = prefs.loadRemoteMediaEnabled ? .on : .off

        switch CLIInstaller.currentStatus() {
        case .installed(let path):
            cliStatusLabel.stringValue = L10n.format("settings.cli.installedAt", fallback: "Installed at %@", path)
            installCLIButton.title = L10n.tr("settings.cli.reinstall", fallback: "Reinstall")
        case .notInstalled:
            cliStatusLabel.stringValue = L10n.tr("settings.cli.notInstalled", fallback: "Open files or piped stdin via ‘sutto’.")
            installCLIButton.title = L10n.tr("settings.cli.install", fallback: "Install…")
        }

        let ext = extensionStore.load()
        alertsSwitch.state = ext.githubAlertsEnabled ? .on : .off
        mathSwitch.state = ext.texMathEnabled ? .on : .off
        mermaidSwitch.state = ext.mermaidEnabled ? .on : .off
        markmapSwitch.state = ext.markmapEnabled ? .on : .off

        let configured = updater?.isConfigured ?? false
        let ready = updater?.isReady ?? false
        let autoCheck = configured && ready ? (updater?.automaticallyChecksForUpdates ?? false) : false
        let autoDownload = configured && ready ? (updater?.automaticallyDownloadsUpdates ?? false) : false
        autoCheckUpdatesSwitch.state = autoCheck ? .on : .off
        autoCheckUpdatesSwitch.isEnabled = configured && ready
        autoDownloadUpdatesSwitch.state = autoDownload ? .on : .off
        autoDownloadUpdatesSwitch.isEnabled = configured && ready && autoCheck
        checkNowButton.isEnabled = updater?.canCheckForUpdates ?? false

        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        if !configured {
            updatesStatusLabel.stringValue = L10n.format(
                "settings.updates.unconfigured",
                fallback: "Version %@ · Automatic updates unavailable in this build.",
                ver
            )
        } else {
            updatesStatusLabel.stringValue = L10n.format(
                "settings.updates.version",
                fallback: "Version %@",
                ver
            )
        }
    }

    // MARK: - Actions

    private func applySelectedAppearance(_ appearance: AppearancePreference) {
        var prefs = preferencesStore.load()
        prefs.appearance = appearance
        preferencesStore.save(prefs)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
    }

    @objc private func fontStyleChanged(_ sender: NSSegmentedControl) {
        let styles = EditorFontStyle.allCases
        guard sender.selectedSegment >= 0, sender.selectedSegment < styles.count else { return }
        var prefs = preferencesStore.load()
        prefs.editorFontStyle = styles[sender.selectedSegment]
        preferencesStore.save(prefs)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
    }

    @objc private func lineWidthChanged(_ sender: NSSegmentedControl) {
        let widths = EditorLineWidth.allCases
        guard sender.selectedSegment >= 0, sender.selectedSegment < widths.count else { return }
        var prefs = preferencesStore.load()
        prefs.editorLineWidth = widths[sender.selectedSegment]
        preferencesStore.save(prefs)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
    }

    @objc private func tabWidthChanged(_ sender: NSSegmentedControl) {
        let widths = TabWidthPreference.allCases
        guard sender.selectedSegment >= 0, sender.selectedSegment < widths.count else { return }
        var prefs = preferencesStore.load()
        prefs.tabWidth = widths[sender.selectedSegment]
        preferencesStore.save(prefs)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
    }

    @objc private func syntaxHighlightToggled(_ sender: NSSwitch) {
        var prefs = preferencesStore.load()
        prefs.syntaxHighlightingEnabled = (sender.state == .on)
        preferencesStore.save(prefs)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
    }

    @objc private func autosaveToggled(_ sender: NSSwitch) {
        var prefs = preferencesStore.load()
        prefs.autosaveEnabled = (sender.state == .on)
        preferencesStore.save(prefs)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
    }

    @objc private func autoReloadToggled(_ sender: NSSwitch) {
        var prefs = preferencesStore.load()
        prefs.autoReloadCleanFilesEnabled = (sender.state == .on)
        preferencesStore.save(prefs)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
    }

    @objc private func remoteMediaToggled(_ sender: NSSwitch) {
        var prefs = preferencesStore.load()
        prefs.loadRemoteMediaEnabled = (sender.state == .on)
        preferencesStore.save(prefs)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
    }

    @objc private func extensionToggled(_ sender: NSSwitch) {
        let updated = ExtensionSettings(
            githubAlertsEnabled: alertsSwitch.state == .on,
            texMathEnabled: mathSwitch.state == .on,
            mermaidEnabled: mermaidSwitch.state == .on,
            markmapEnabled: markmapSwitch.state == .on
        )
        extensionStore.save(updated)
        NotificationCenter.default.post(name: AppDelegate.extensionSettingsDidChangeNotification, object: nil)
    }

    @objc private func installCLIClicked(_ sender: Any?) {
        do {
            let path = try CLIInstaller.install()
            cliStatusLabel.stringValue = L10n.format("settings.cli.installedAt", fallback: "Installed at %@", path)
            installCLIButton.title = L10n.tr("settings.cli.reinstall", fallback: "Reinstall")
        } catch {
            NSApp.presentError(error)
        }
    }

    @objc private func autoCheckUpdatesToggled(_ sender: NSSwitch) {
        updater?.automaticallyChecksForUpdates = (sender.state == .on)
        refreshFromStores()
    }

    @objc private func autoDownloadUpdatesToggled(_ sender: NSSwitch) {
        updater?.automaticallyDownloadsUpdates = (sender.state == .on)
        refreshFromStores()
    }

    @objc private func checkForUpdatesNow(_ sender: Any?) {
        updater?.checkForUpdates(sender)
    }
}

// MARK: - Section & Inset Card Views (Zero NSBox — explicit Auto Layout chains)

@MainActor
private final class SettingsSectionView: NSView {
    init(title: String, card: NSView) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let header = NSTextField(labelWithString: title)
        header.font = .systemFont(ofSize: 12, weight: .semibold)
        header.textColor = .secondaryLabelColor
        header.translatesAutoresizingMaskIntoConstraints = false
        header.setContentCompressionResistancePriority(.required, for: .vertical)

        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        addSubview(card)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            header.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),

            card.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
private final class SettingsCardView: NSView {
    private var dividerViews: [SettingsHairlineView] = []

    init(rows: [NSView], dividerLeadingInset: CGFloat) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        setContentCompressionResistancePriority(.required, for: .vertical)

        var previous: NSView?
        for (index, row) in rows.enumerated() {
            if index > 0, let prev = previous {
                let divider = SettingsHairlineView()
                dividerViews.append(divider)
                addSubview(divider)
                NSLayoutConstraint.activate([
                    divider.topAnchor.constraint(equalTo: prev.bottomAnchor),
                    divider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: dividerLeadingInset),
                    divider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
                    divider.heightAnchor.constraint(equalToConstant: 1)
                ])
                previous = divider
            }

            row.translatesAutoresizingMaskIntoConstraints = false
            row.setContentCompressionResistancePriority(.required, for: .vertical)
            addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: leadingAnchor),
                row.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
            if let prev = previous {
                row.topAnchor.constraint(equalTo: prev.bottomAnchor).isActive = true
            } else {
                row.topAnchor.constraint(equalTo: topAnchor).isActive = true
            }
            previous = row
        }

        if let last = previous {
            last.bottomAnchor.constraint(equalTo: bottomAnchor).isActive = true
        }
        applyCardAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        applyCardAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        applyCardAppearance()
    }

    private func applyCardAppearance() {
        guard let layer else { return }
        let dark = effectiveAppearance.isDarkAppearance
        let highContrast = SuttoTheme.shouldIncreaseContrast
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.cornerRadius = 10
            layer.masksToBounds = false
            layer.borderWidth = highContrast ? 1.0 : 0.75
            if dark {
                layer.backgroundColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.045).cgColor
                layer.borderColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: highContrast ? 0.28 : 0.10).cgColor
            } else {
                layer.backgroundColor = NSColor.white.cgColor
                layer.borderColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: highContrast ? 0.24 : 0.08).cgColor
            }
        }
    }
}

@MainActor
private final class SettingsSegmentedRow: NSView {
    init(title: String, control: NSSegmentedControl) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .regular)
        titleLabel.textColor = .labelColor
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        control.setAccessibilityLabel(title)
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(titleLabel)
        addSubview(control)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            control.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            control.centerYAnchor.constraint(equalTo: centerYAnchor),
            control.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 12),
            control.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8),
            bottomAnchor.constraint(greaterThanOrEqualTo: control.bottomAnchor, constant: 8)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
private final class SettingsHairlineView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = SuttoTheme.hairlineSeparator.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
private final class SettingsIconBadge: NSView {
    private let tint: NSColor
    private let imageView = NSImageView()

    init(symbolName: String, tint: NSColor) {
        self.tint = tint
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        imageView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        imageView.contentTintColor = tint
        imageView.setAccessibilityElement(false)
        imageView.translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(false)
        addSubview(imageView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 26),
            heightAnchor.constraint(equalToConstant: 26),
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        applyBadgeAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        applyBadgeAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private func applyBadgeAppearance() {
        guard let layer else { return }
        let dark = effectiveAppearance.isDarkAppearance
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.cornerRadius = 6
            layer.backgroundColor = tint.withAlphaComponent(dark ? 0.18 : 0.12).cgColor
        }
    }
}

// MARK: - Settings Rows

@MainActor
private final class SettingsSwitchRow: NSView {
    static func makeSwitch() -> NSSwitch {
        let control = NSSwitch()
        control.controlSize = .small
        control.translatesAutoresizingMaskIntoConstraints = false
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .vertical)
        return control
    }

    init(icon: SettingsIconBadge?, title: String, subtitle: String?, toggleSwitch: NSSwitch) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.required, for: .vertical)

        let textContainer = NSView()
        textContainer.translatesAutoresizingMaskIntoConstraints = false
        textContainer.setContentCompressionResistancePriority(.required, for: .vertical)

        let titleLabel = NSTextField(wrappingLabelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .regular)
        titleLabel.textColor = .labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textContainer.addSubview(titleLabel)

        var textConstraints: [NSLayoutConstraint] = [
            titleLabel.topAnchor.constraint(equalTo: textContainer.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: textContainer.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: textContainer.trailingAnchor)
        ]

        if let subtitle, !subtitle.isEmpty {
            let subLabel = NSTextField(wrappingLabelWithString: subtitle)
            subLabel.font = .systemFont(ofSize: 11.5)
            subLabel.textColor = .secondaryLabelColor
            subLabel.identifier = SuttoSettingsWindowController.bodyLabelIdentifier
            subLabel.translatesAutoresizingMaskIntoConstraints = false
            subLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
            subLabel.setContentCompressionResistancePriority(.required, for: .vertical)
            subLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            textContainer.addSubview(subLabel)
            textConstraints.append(contentsOf: [
                subLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
                subLabel.leadingAnchor.constraint(equalTo: textContainer.leadingAnchor),
                subLabel.trailingAnchor.constraint(equalTo: textContainer.trailingAnchor),
                subLabel.bottomAnchor.constraint(equalTo: textContainer.bottomAnchor)
            ])
        } else {
            textConstraints.append(titleLabel.bottomAnchor.constraint(equalTo: textContainer.bottomAnchor))
        }
        NSLayoutConstraint.activate(textConstraints)

        toggleSwitch.setAccessibilityLabel(title)
        addSubview(textContainer)
        addSubview(toggleSwitch)

        let verticalPad: CGFloat = subtitle == nil ? 10 : 11
        var constraints: [NSLayoutConstraint] = [
            textContainer.topAnchor.constraint(equalTo: topAnchor, constant: verticalPad),
            textContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -verticalPad),
            textContainer.trailingAnchor.constraint(equalTo: toggleSwitch.leadingAnchor, constant: -16),

            toggleSwitch.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            toggleSwitch.centerYAnchor.constraint(equalTo: centerYAnchor),
            toggleSwitch.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8),
            toggleSwitch.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8),
            heightAnchor.constraint(greaterThanOrEqualToConstant: subtitle == nil ? 38 : 48)
        ]

        if let icon {
            addSubview(icon)
            constraints.append(contentsOf: [
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                textContainer.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10)
            ])
        } else {
            constraints.append(textContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14))
        }
        NSLayoutConstraint.activate(constraints)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
private final class SettingsActionRow: NSView {
    init(icon: SettingsIconBadge?, title: String, subtitleLabel: NSTextField, button: NSButton) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.required, for: .vertical)

        let textContainer = NSView()
        textContainer.translatesAutoresizingMaskIntoConstraints = false
        textContainer.setContentCompressionResistancePriority(.required, for: .vertical)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .regular)
        titleLabel.textColor = .labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        subtitleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        textContainer.addSubview(titleLabel)
        textContainer.addSubview(subtitleLabel)
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: textContainer.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: textContainer.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: textContainer.trailingAnchor),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: textContainer.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: textContainer.trailingAnchor),
            subtitleLabel.bottomAnchor.constraint(equalTo: textContainer.bottomAnchor)
        ])

        button.translatesAutoresizingMaskIntoConstraints = false
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .vertical)

        addSubview(textContainer)
        addSubview(button)

        var constraints: [NSLayoutConstraint] = [
            textContainer.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            textContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -11),
            textContainer.trailingAnchor.constraint(equalTo: button.leadingAnchor, constant: -14),

            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
            button.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8),
            button.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 50)
        ]

        if let icon {
            addSubview(icon)
            constraints.append(contentsOf: [
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                textContainer.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10)
            ])
        } else {
            constraints.append(textContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14))
        }
        NSLayoutConstraint.activate(constraints)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
private final class SettingsHintRow: NSView {
    init(text: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.required, for: .vertical)

        let label = NSTextField(labelWithString: text)
        label.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.isSelectable = true
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.required, for: .vertical)

        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

// MARK: - Visual Theme Picker (macOS System Settings Style)

@MainActor
private final class AppearancePickerView: NSView {
    var onSelect: ((AppearancePreference) -> Void)?

    var selectedPreference: AppearancePreference = .system {
        didSet {
            let changed = (oldValue != selectedPreference)
            for (pref, card) in cards {
                card.isSelected = (pref == selectedPreference)
            }
            if changed {
                NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
                NSAccessibility.post(element: self, notification: .valueChanged)
                if let prev = cards[oldValue] {
                    NSAccessibility.post(element: prev, notification: .valueChanged)
                }
                if let cur = cards[selectedPreference] {
                    NSAccessibility.post(element: cur, notification: .valueChanged)
                }
            }
        }
    }

    override func accessibilitySelectedChildren() -> [Any]? {
        guard let selected = cards[selectedPreference] else { return [] }
        return [selected]
    }

    override func accessibilityValue() -> Any? {
        cards[selectedPreference]?.accessibilityLabel()
    }

    var cardsByPreference: [AppearancePreference: NSControl] {
        cards
    }

    func card(for preference: AppearancePreference) -> NSControl {
        cards[preference]!
    }

    private var cards: [AppearancePreference: ThemeOptionCard] = [:]
    private let orderedPreferences: [AppearancePreference] = [.system, .light, .dark]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.required, for: .vertical)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(L10n.tr("settings.appearance.label", fallback: "Appearance"))

        let titles: [AppearancePreference: String] = [
            .system: L10n.tr("settings.appearance.system", fallback: "System"),
            .light: L10n.tr("settings.appearance.light", fallback: "Light"),
            .dark: L10n.tr("settings.appearance.dark", fallback: "Dark")
        ]

        var orderedCards: [ThemeOptionCard] = []
        for pref in orderedPreferences {
            let card = ThemeOptionCard(preference: pref, title: titles[pref] ?? pref.rawValue)
            card.target = self
            card.action = #selector(cardSelected(_:))
            card.onArrowNavigate = { [weak self] delta in
                self?.moveSelection(by: delta)
            }
            cards[pref] = card
            orderedCards.append(card)
            addSubview(card)
        }

        // Equal-width horizontal chain with explicit 14pt outer padding and 14pt inter-card spacing.
        var constraints: [NSLayoutConstraint] = [
            heightAnchor.constraint(greaterThanOrEqualToConstant: 128)
        ]
        for (idx, card) in orderedCards.enumerated() {
            constraints.append(contentsOf: [
                card.topAnchor.constraint(equalTo: topAnchor, constant: 14),
                card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
                card.heightAnchor.constraint(equalToConstant: 102)
            ])
            if idx == 0 {
                constraints.append(card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14))
            } else {
                let prev = orderedCards[idx - 1]
                constraints.append(card.leadingAnchor.constraint(equalTo: prev.trailingAnchor, constant: 14))
                constraints.append(card.widthAnchor.constraint(equalTo: prev.widthAnchor))
            }
            if idx == orderedCards.count - 1 {
                constraints.append(card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14))
            }
        }
        NSLayoutConstraint.activate(constraints)
        setAccessibilityChildren(orderedCards)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func cardSelected(_ sender: ThemeOptionCard) {
        // Keep focus synchronized when keyboard focus is already inside the radio group
        if let fr = window?.firstResponder as? ThemeOptionCard, fr !== sender {
            window?.makeFirstResponder(sender)
        }
        selectedPreference = sender.preference
        onSelect?(sender.preference)
    }

    private func moveSelection(by delta: Int) {
        let basePref: AppearancePreference
        if let focused = window?.firstResponder as? ThemeOptionCard {
            basePref = focused.preference
        } else {
            basePref = selectedPreference
        }
        guard let idx = orderedPreferences.firstIndex(of: basePref) else { return }
        let nextIdx = (idx + delta + orderedPreferences.count) % orderedPreferences.count
        let nextPref = orderedPreferences[nextIdx]
        selectedPreference = nextPref
        if let card = cards[nextPref] {
            window?.makeFirstResponder(card)
        }
        onSelect?(nextPref)
    }
}

@MainActor
private final class ThemeOptionCard: NSControl {
    let preference: AppearancePreference
    var onArrowNavigate: ((Int) -> Void)?

    var isSelected: Bool = false {
        didSet {
            guard oldValue != isSelected else { return }
            updateVisualState(animated: window?.isVisible == true)
        }
    }

    private let previewFrameView = NSView()
    private let thumbnailView: ThemePreviewThumbnailView
    private let titleLabel: NSTextField
    private var isHovered = false
    private var isPressed = false
    private var hoverTrackingArea: NSTrackingArea?

    init(preference: AppearancePreference, title: String) {
        self.preference = preference
        self.thumbnailView = ThemePreviewThumbnailView(preference: preference)
        self.titleLabel = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        setContentCompressionResistancePriority(.required, for: .vertical)

        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(title)

        previewFrameView.translatesAutoresizingMaskIntoConstraints = false
        previewFrameView.wantsLayer = true
        previewFrameView.layer?.cornerRadius = 10

        thumbnailView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailView.wantsLayer = true
        thumbnailView.layer?.cornerRadius = 7
        thumbnailView.layer?.masksToBounds = true

        previewFrameView.addSubview(thumbnailView)
        NSLayoutConstraint.activate([
            thumbnailView.topAnchor.constraint(equalTo: previewFrameView.topAnchor, constant: 3),
            thumbnailView.bottomAnchor.constraint(equalTo: previewFrameView.bottomAnchor, constant: -3),
            thumbnailView.leadingAnchor.constraint(equalTo: previewFrameView.leadingAnchor, constant: 3),
            thumbnailView.trailingAnchor.constraint(equalTo: previewFrameView.trailingAnchor, constant: -3)
        ])

        titleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        titleLabel.alignment = .center
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(previewFrameView)
        addSubview(titleLabel)

        NSLayoutConstraint.activate([
            previewFrameView.topAnchor.constraint(equalTo: topAnchor),
            previewFrameView.leadingAnchor.constraint(equalTo: leadingAnchor),
            previewFrameView.trailingAnchor.constraint(equalTo: trailingAnchor),
            previewFrameView.heightAnchor.constraint(equalToConstant: 78),

            titleLabel.topAnchor.constraint(equalTo: previewFrameView.bottomAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2),
            titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        updateVisualState(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, isEnabled else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateVisualState(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateVisualState(animated: true)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        applyPressTransform(pressed: true)

        var releasedInside = false
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let pt = convert(next.locationInWindow, from: nil)
            let inside = bounds.contains(pt)
            if next.type == .leftMouseDragged {
                if isPressed != inside {
                    isPressed = inside
                    applyPressTransform(pressed: inside)
                }
            } else if next.type == .leftMouseUp {
                releasedInside = inside
                break
            }
        }

        isPressed = false
        applyPressTransform(pressed: false)
        if releasedInside {
            performClick(self)
        }
    }

    override func performClick(_ sender: Any?) {
        guard isEnabled else { return }
        sendAction(action, to: target)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49, 36, 76: // Space, Return, Enter
            performClick(self)
        case 123, 126: // Left / Up arrow
            onArrowNavigate?(-1)
        case 124, 125: // Right / Down arrow
            onArrowNavigate?(1)
        default:
            super.keyDown(with: event)
        }
    }

    override func accessibilityValue() -> Any? {
        isSelected ? 1 : 0
    }

    override func accessibilityPerformPress() -> Bool {
        performClick(self)
        return true
    }

    override func drawFocusRingMask() {
        let path = NSBezierPath(roundedRect: previewFrameView.frame, xRadius: 10, yRadius: 10)
        path.fill()
    }

    override var focusRingMaskBounds: NSRect {
        previewFrameView.frame
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateVisualState(animated: false)
        thumbnailView.needsDisplay = true
    }

    private func applyPressTransform(pressed: Bool) {
        guard let layer = previewFrameView.layer else { return }
        if SuttoTheme.shouldReduceMotion {
            layer.transform = CATransform3DIdentity
            return
        }
        // Center-anchored subtle tactile press (Emil Kowalski micro-interaction)
        let bounds = previewFrameView.bounds
        let scale: CGFloat = pressed ? 0.97 : 1.0
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, bounds.midX, bounds.midY, 0)
        t = CATransform3DScale(t, scale, scale, 1.0)
        t = CATransform3DTranslate(t, -bounds.midX, -bounds.midY, 0)

        let anim = CABasicAnimation(keyPath: "transform")
        anim.fromValue = layer.presentation()?.transform ?? layer.transform
        anim.toValue = t
        anim.duration = pressed ? 0.08 : 0.16
        anim.timingFunction = SuttoTheme.easeOutTimingFunction
        layer.transform = t
        layer.add(anim, forKey: "suttoPressScale")
    }

    private func updateVisualState(animated: Bool) {
        guard let frameLayer = previewFrameView.layer else { return }
        let dark = effectiveAppearance.isDarkAppearance
        let highContrast = SuttoTheme.shouldIncreaseContrast

        var targetBorderColor: CGColor = NSColor.separatorColor.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isSelected {
                targetBorderColor = NSColor.controlAccentColor.cgColor
            } else if isHovered {
                targetBorderColor = dark
                    ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.28).cgColor
                    : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.22).cgColor
            } else {
                targetBorderColor = dark
                    ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: highContrast ? 0.22 : 0.08).cgColor
                    : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: highContrast ? 0.20 : 0.08).cgColor
            }
        }
        let targetBorderWidth: CGFloat = isSelected ? 2.5 : 1.0

        if animated && !SuttoTheme.shouldReduceMotion {
            let colorAnim = CABasicAnimation(keyPath: "borderColor")
            colorAnim.fromValue = frameLayer.presentation()?.borderColor ?? frameLayer.borderColor
            colorAnim.toValue = targetBorderColor
            colorAnim.duration = 0.16
            colorAnim.timingFunction = SuttoTheme.easeOutTimingFunction
            frameLayer.add(colorAnim, forKey: "suttoSelectionRingColor")

            let widthAnim = CABasicAnimation(keyPath: "borderWidth")
            widthAnim.fromValue = frameLayer.presentation()?.borderWidth ?? frameLayer.borderWidth
            widthAnim.toValue = targetBorderWidth
            widthAnim.duration = 0.16
            widthAnim.timingFunction = SuttoTheme.easeOutTimingFunction
            frameLayer.add(widthAnim, forKey: "suttoSelectionRingWidth")
        }

        frameLayer.borderColor = targetBorderColor
        frameLayer.borderWidth = targetBorderWidth

        titleLabel.font = .systemFont(ofSize: 12, weight: isSelected ? .semibold : .regular)
        titleLabel.textColor = isSelected ? .labelColor : .secondaryLabelColor
    }
}

/// Crisp vector-drawn miniature Sutto document preview rendered inside each theme card.
@MainActor
private final class ThemePreviewThumbnailView: NSView {
    private let preference: AppearancePreference

    init(preference: AppearancePreference) {
        self.preference = preference
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let rect = bounds

        switch preference {
        case .light:
            drawMiniatureWindow(in: ctx, rect: rect, dark: false)
        case .dark:
            drawMiniatureWindow(in: ctx, rect: rect, dark: true)
        case .system:
            let midX = floor(rect.midX)
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: 0, width: midX, height: rect.height))
            drawMiniatureWindow(in: ctx, rect: rect, dark: false)
            ctx.restoreGState()

            ctx.saveGState()
            ctx.clip(to: CGRect(x: midX, y: 0, width: rect.width - midX, height: rect.height))
            drawMiniatureWindow(in: ctx, rect: rect, dark: true)
            ctx.restoreGState()

            // Crisp split seam between Light and Dark halves
            ctx.setFillColor(NSColor(srgbRed: 0.5, green: 0.5, blue: 0.54, alpha: 0.35).cgColor)
            ctx.fill(CGRect(x: midX - 0.5, y: 0, width: 1, height: rect.height))
        }

        // Subtle inner edge hairline so white Light card stands out on white surface
        let borderPath = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 6.5, yRadius: 6.5)
        borderPath.lineWidth = 1.0
        NSColor(srgbRed: 0, green: 0, blue: 0, alpha: preference == .dark ? 0.35 : 0.10).setStroke()
        borderPath.stroke()
    }

    private func drawMiniatureWindow(in ctx: CGContext, rect: CGRect, dark: Bool) {
        let bg = dark
            ? NSColor(srgbRed: 0.118, green: 0.118, blue: 0.122, alpha: 1.0)
            : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        let titleBarBg = dark
            ? NSColor(srgbRed: 0.160, green: 0.160, blue: 0.168, alpha: 1.0)
            : NSColor(srgbRed: 0.960, green: 0.960, blue: 0.968, alpha: 1.0)
        let sep = dark
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.08)
            : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.07)
        let headingAccent = dark
            ? NSColor(srgbRed: 0.392, green: 0.710, blue: 1.0, alpha: 0.95)
            : NSColor(srgbRed: 0.0, green: 0.440, blue: 0.880, alpha: 0.90)
        let linePrimary = dark
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.24)
            : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.18)
        let lineSecondary = dark
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.13)
            : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.10)
        let codeBlockBg = dark
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.06)
            : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.045)

        // Canvas
        ctx.setFillColor(bg.cgColor)
        ctx.fill(rect)

        // Miniature title bar
        let barH: CGFloat = 17
        ctx.setFillColor(titleBarBg.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: rect.width, height: barH))
        ctx.setFillColor(sep.cgColor)
        ctx.fill(CGRect(x: 0, y: barH - 0.5, width: rect.width, height: 0.5))

        // Miniature traffic-light dots
        let dotColors: [NSColor] = [
            NSColor(srgbRed: 1.0, green: 0.37, blue: 0.34, alpha: 0.85),
            NSColor(srgbRed: 1.0, green: 0.74, blue: 0.18, alpha: 0.85),
            NSColor(srgbRed: 0.15, green: 0.79, blue: 0.25, alpha: 0.85)
        ]
        for (i, color) in dotColors.enumerated() {
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: CGRect(x: 7 + CGFloat(i) * 7, y: 6.5, width: 4.5, height: 4.5))
        }

        // Miniature mode pill on right of titlebar
        let pillRect = CGRect(x: rect.width - 34, y: 4.5, width: 27, height: 8)
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.setFillColor(lineSecondary.cgColor)
        ctx.addPath(pillPath)
        ctx.fillPath()

        // Miniature Markdown document body
        let contentX: CGFloat = 14
        let contentW = rect.width - 28

        // Heading bar
        ctx.setFillColor(headingAccent.cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(x: contentX, y: barH + 10, width: contentW * 0.46, height: 5.5), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil))
        ctx.fillPath()

        // Body text lines
        ctx.setFillColor(linePrimary.cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(x: contentX, y: barH + 21, width: contentW * 0.88, height: 3.5), cornerWidth: 1.75, cornerHeight: 1.75, transform: nil))
        ctx.fillPath()

        ctx.setFillColor(lineSecondary.cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(x: contentX, y: barH + 28, width: contentW * 0.72, height: 3.5), cornerWidth: 1.75, cornerHeight: 1.75, transform: nil))
        ctx.fillPath()

        // Miniature subtle callout/code block
        ctx.setFillColor(codeBlockBg.cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(x: contentX, y: barH + 37, width: contentW * 0.92, height: 15), cornerWidth: 3.5, cornerHeight: 3.5, transform: nil))
        ctx.fillPath()

        ctx.setFillColor(linePrimary.cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(x: contentX + 6, y: barH + 42.5, width: contentW * 0.44, height: 3), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
        ctx.fillPath()
    }
}

/// Custom NSWindow for Settings supporting keyboard-first ⌘1 / ⌘2 / ⌘3 tab navigation.
@MainActor
private final class SettingsWindow: NSWindow {
    var onTabShortcut: ((Int) -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Ignore Caps Lock / NumPad flags so ⌘1–⌘3 keep working regardless of lock state
        let relevantFlags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if relevantFlags == .command, let chars = event.charactersIgnoringModifiers {
            switch chars {
            case "1":
                onTabShortcut?(0)
                return true
            case "2":
                onTabShortcut?(1)
                return true
            case "3":
                onTabShortcut?(2)
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}
