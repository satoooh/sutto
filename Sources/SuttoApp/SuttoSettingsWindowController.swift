import AppKit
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
    private let syntaxHighlightSwitch = SettingsRowView.makeSwitch()
    private let autosaveSwitch = SettingsRowView.makeSwitch()
    private let autoReloadSwitch = SettingsRowView.makeSwitch()

    // Controls — Preview
    private let remoteMediaSwitch = SettingsRowView.makeSwitch()
    private let alertsSwitch = SettingsRowView.makeSwitch()
    private let mathSwitch = SettingsRowView.makeSwitch()
    private let mermaidSwitch = SettingsRowView.makeSwitch()
    private let markmapSwitch = SettingsRowView.makeSwitch()

    // Controls — System
    private let autoCheckUpdatesSwitch = SettingsRowView.makeSwitch()
    private let autoDownloadUpdatesSwitch = SettingsRowView.makeSwitch()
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

        for name in [
            AppDelegate.appPreferencesDidChangeNotification,
            AppDelegate.extensionSettingsDidChangeNotification,
            SuttoUpdater.stateDidChangeNotification
        ] {
            observerBag.addObserver(forName: name) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refreshFromStores()
                }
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
        contentView.addSubview(paneHostView)
        paneHostView.pinToSuperview(contentView)
    }

    private func buildAllPanes() {
        panes[.general] = buildGeneralPane()
        panes[.preview] = buildPreviewPane()
        panes[.system] = buildSystemPane()
    }

    private func buildGeneralPane() -> NSView {
        // 1. Visual Appearance Picker Card
        themePicker.onSelect = { [weak self] appearance in
            self?.preferencesStore.update { $0.appearance = appearance }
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
            action: #selector(preferenceSegmentChanged(_:))
        )
        configureSegmentedControl(
            lineWidthControl,
            labels: [
                L10n.tr("settings.editor.width.narrow", fallback: "Narrow"),
                L10n.tr("settings.editor.width.standard", fallback: "Standard"),
                L10n.tr("settings.editor.width.wide", fallback: "Wide")
            ],
            action: #selector(preferenceSegmentChanged(_:))
        )
        configureSegmentedControl(
            tabWidthControl,
            labels: [
                L10n.tr("settings.editor.tab.2", fallback: "2 Spaces"),
                L10n.tr("settings.editor.tab.4", fallback: "4 Spaces")
            ],
            action: #selector(preferenceSegmentChanged(_:))
        )

        let fontRow = SettingsRowView.segmented(
            title: L10n.tr("settings.editor.font", fallback: "Editor Font"),
            control: fontStyleControl
        )
        let widthRow = SettingsRowView.segmented(
            title: L10n.tr("settings.editor.width", fallback: "Line Width"),
            control: lineWidthControl
        )
        let tabRow = SettingsRowView.segmented(
            title: L10n.tr("settings.editor.tab", fallback: "Tab Width"),
            control: tabWidthControl
        )

        // 3. Editing & Saving Card
        for toggle in [syntaxHighlightSwitch, autosaveSwitch, autoReloadSwitch] {
            toggle.target = self
            toggle.action = #selector(preferenceSwitchToggled(_:))
        }

        let syntaxRow = SettingsRowView.toggle(
            title: L10n.tr("settings.editing.syntaxHighlight", fallback: "Highlight Markdown syntax in editor"),
            subtitle: L10n.tr("settings.editing.syntaxHighlight.subtitle", fallback: "Color headings, emphasis, links, and code in the editor."),
            toggleSwitch: syntaxHighlightSwitch
        )
        let autosaveRow = SettingsRowView.toggle(
            title: L10n.tr("settings.autosave.title", fallback: "Automatically save changes to saved files"),
            subtitle: L10n.tr("settings.autosave.caption", fallback: "Untitled documents aren’t saved to a file until you press ⌘S (a local recovery draft protects unsaved text)."),
            toggleSwitch: autosaveSwitch
        )
        let autoReloadRow = SettingsRowView.toggle(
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
        remoteMediaSwitch.action = #selector(preferenceSwitchToggled(_:))
        let remoteMediaRow = SettingsRowView.toggle(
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

        // 2. Bundled Extensions section (GitHub Alerts, TeX Math, Mermaid, Markmap)
        if MarkdownPreviewController.hasBundledExtensionsDirectory() {
            for toggle in [alertsSwitch, mathSwitch, mermaidSwitch, markmapSwitch] {
                toggle.target = self
                toggle.action = #selector(extensionToggled(_:))
            }

            let alertsRow = SettingsRowView.toggle(
                icon: SettingsIconBadge(symbolName: "exclamationmark.bubble.fill", tint: .systemBlue),
                title: L10n.tr("menu.view.ext.alerts", fallback: "GitHub Alerts"),
                subtitle: L10n.tr("settings.preview.alerts.subtitle", fallback: "Render [!NOTE], [!TIP], [!WARNING], and other callouts."),
                toggleSwitch: alertsSwitch
            )
            let mathRow = SettingsRowView.toggle(
                icon: SettingsIconBadge(symbolName: "function", tint: .systemPurple),
                title: L10n.tr("menu.view.ext.math", fallback: "TeX Math (KaTeX)"),
                subtitle: L10n.tr("settings.preview.math.subtitle", fallback: "Render inline $…$ and block $$…$$ equations offline with KaTeX."),
                toggleSwitch: mathSwitch
            )
            let mermaidRow = SettingsRowView.toggle(
                icon: SettingsIconBadge(symbolName: "point.3.connected.trianglepath.dotted", tint: .systemTeal),
                title: L10n.tr("menu.view.ext.mermaid", fallback: "Mermaid Diagrams"),
                subtitle: L10n.tr("settings.preview.mermaid.subtitle", fallback: "Render fenced mermaid code blocks as SVG diagrams offline."),
                toggleSwitch: mermaidSwitch
            )
            let markmapRow = SettingsRowView.toggle(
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

        let cliRow = SettingsRowView.action(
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

        let autoCheckRow = SettingsRowView.toggle(
            title: L10n.tr("settings.updates.autoCheck", fallback: "Automatically check for updates"),
            toggleSwitch: autoCheckUpdatesSwitch
        )
        let autoDownloadRow = SettingsRowView.toggle(
            title: L10n.tr("settings.updates.autoDownload", fallback: "Automatically download and install updates"),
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

        let checkRow = SettingsRowView.action(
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

    @objc private func preferenceSegmentChanged(_ sender: NSSegmentedControl) {
        let idx = sender.selectedSegment
        guard idx >= 0 else { return }
        switch sender {
        case fontStyleControl where idx < EditorFontStyle.allCases.count:
            preferencesStore.update { $0.editorFontStyle = EditorFontStyle.allCases[idx] }
        case lineWidthControl where idx < EditorLineWidth.allCases.count:
            preferencesStore.update { $0.editorLineWidth = EditorLineWidth.allCases[idx] }
        case tabWidthControl where idx < TabWidthPreference.allCases.count:
            preferencesStore.update { $0.tabWidth = TabWidthPreference.allCases[idx] }
        default:
            break
        }
    }

    @objc private func preferenceSwitchToggled(_ sender: NSSwitch) {
        let enabled = (sender.state == .on)
        switch sender {
        case syntaxHighlightSwitch:
            preferencesStore.update { $0.syntaxHighlightingEnabled = enabled }
        case autosaveSwitch:
            preferencesStore.update { $0.autosaveEnabled = enabled }
        case autoReloadSwitch:
            preferencesStore.update { $0.autoReloadCleanFilesEnabled = enabled }
        case remoteMediaSwitch:
            preferencesStore.update { $0.loadRemoteMediaEnabled = enabled }
        default:
            break
        }
    }

    @objc private func extensionToggled(_ sender: NSSwitch) {
        extensionStore.update { settings in
            settings.githubAlertsEnabled = (alertsSwitch.state == .on)
            settings.texMathEnabled = (mathSwitch.state == .on)
            settings.mermaidEnabled = (mermaidSwitch.state == .on)
            settings.markmapEnabled = (markmapSwitch.state == .on)
        }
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
