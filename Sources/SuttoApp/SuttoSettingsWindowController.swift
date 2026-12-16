import AppKit
import SuttoCore

/// Apple macOS HIG Settings window (Cmd+,) with grouped preference rows,
/// live Appearance switching, Autosave toggle, Preview media/extension toggles,
/// and Sparkle automatic update controls.
@MainActor
final class SuttoSettingsWindowController: NSWindowController {
    private let preferencesStore: AppPreferencesStore
    private let extensionStore: ExtensionSettingsStore
    private weak var updater: SuttoUpdater?
    private let observerBag = ObserverBag()

    private let appearanceSegment = NSSegmentedControl()
    private let syntaxHighlightCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let autosaveCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let autoReloadCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let remoteMediaCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let alertsCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let mathCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let mermaidCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let autoCheckUpdatesCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let autoDownloadUpdatesCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let checkNowButton = NSButton(title: "", target: nil, action: nil)
    private let updatesStatusLabel = NSTextField(labelWithString: "")
    private let cliStatusLabel = NSTextField(labelWithString: "")
    private let installCLIButton = NSButton(title: "", target: nil, action: nil)

    init(
        preferencesStore: AppPreferencesStore,
        extensionStore: ExtensionSettingsStore,
        updater: SuttoUpdater
    ) {
        self.preferencesStore = preferencesStore
        self.extensionStore = extensionStore
        self.updater = updater

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 472),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.tr("settings.window.title", fallback: "Settings")
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.titlebarAppearsTransparent = false
        window.center()

        super.init(window: window)
        buildUI()
        refreshFromStores()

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
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func buildUI() {
        guard let contentView = window?.contentView else { return }

        let rootStack = NSStackView()
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 16
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            rootStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            rootStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            rootStack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -20)
        ])

        // 1. Appearance section
        appearanceSegment.segmentCount = 3
        appearanceSegment.segmentStyle = .rounded
        appearanceSegment.trackingMode = .selectOne
        appearanceSegment.setLabel(L10n.tr("settings.appearance.system", fallback: "System"), forSegment: 0)
        appearanceSegment.setLabel(L10n.tr("settings.appearance.light", fallback: "Light"), forSegment: 1)
        appearanceSegment.setLabel(L10n.tr("settings.appearance.dark", fallback: "Dark"), forSegment: 2)
        appearanceSegment.target = self
        appearanceSegment.action = #selector(appearanceChanged(_:))

        let appearanceRow = makeLabeledControlRow(
            title: L10n.tr("settings.appearance.label", fallback: "Appearance"),
            control: appearanceSegment
        )
        rootStack.addArrangedSubview(
            makeSectionCard(
                title: L10n.tr("settings.section.appearance", fallback: "Appearance"),
                rows: [appearanceRow]
            )
        )

        // 2. Editing & Saving section
        syntaxHighlightCheckbox.title = L10n.tr("settings.editing.syntaxHighlight", fallback: "Highlight Markdown syntax in editor")
        syntaxHighlightCheckbox.font = .systemFont(ofSize: 13)
        syntaxHighlightCheckbox.target = self
        syntaxHighlightCheckbox.action = #selector(syntaxHighlightToggled(_:))

        autosaveCheckbox.title = L10n.tr("settings.autosave.title", fallback: "Automatically save changes to saved files")
        autosaveCheckbox.font = .systemFont(ofSize: 13)
        autosaveCheckbox.target = self
        autosaveCheckbox.action = #selector(autosaveToggled(_:))

        let autosaveCaption = makeCaptionLabel(
            L10n.tr("settings.autosave.caption", fallback: "Untitled documents aren’t saved to a file until you press ⌘S (a local recovery draft protects unsaved text).")
        )

        autoReloadCheckbox.title = L10n.tr("settings.editing.autoReload", fallback: "Reload unmodified files automatically when changed externally")
        autoReloadCheckbox.font = .systemFont(ofSize: 13)
        autoReloadCheckbox.target = self
        autoReloadCheckbox.action = #selector(autoReloadToggled(_:))

        rootStack.addArrangedSubview(
            makeSectionCard(
                title: L10n.tr("settings.section.editing", fallback: "Editing & Saving"),
                rows: [syntaxHighlightCheckbox, makeHairlineDivider(), autosaveCheckbox, autosaveCaption, autoReloadCheckbox]
            )
        )

        // 3. Preview section
        remoteMediaCheckbox.title = L10n.tr("settings.preview.remoteMedia", fallback: "Load remote HTTPS images and videos")
        remoteMediaCheckbox.font = .systemFont(ofSize: 13)
        remoteMediaCheckbox.target = self
        remoteMediaCheckbox.action = #selector(remoteMediaToggled(_:))

        let remoteMediaCaption = makeCaptionLabel(
            L10n.tr("settings.preview.remoteMediaCaption", fallback: "Local media in the document folder or dropped during this session renders locally when available.")
        )

        alertsCheckbox.title = L10n.tr("menu.view.ext.alerts", fallback: "GitHub Alerts")
        alertsCheckbox.font = .systemFont(ofSize: 13)
        alertsCheckbox.target = self
        alertsCheckbox.action = #selector(extensionToggled(_:))

        mathCheckbox.title = L10n.tr("menu.view.ext.math", fallback: "TeX Math (KaTeX)")
        mathCheckbox.font = .systemFont(ofSize: 13)
        mathCheckbox.target = self
        mathCheckbox.action = #selector(extensionToggled(_:))

        mermaidCheckbox.title = L10n.tr("menu.view.ext.mermaid", fallback: "Mermaid Diagrams")
        mermaidCheckbox.font = .systemFont(ofSize: 13)
        mermaidCheckbox.target = self
        mermaidCheckbox.action = #selector(extensionToggled(_:))

        var previewRows: [NSView] = [remoteMediaCheckbox, remoteMediaCaption]
        if MarkdownPreviewController.hasBundledExtensionsDirectory() {
            previewRows.append(makeHairlineDivider())
            previewRows.append(contentsOf: [alertsCheckbox, mathCheckbox, mermaidCheckbox])
        }
        rootStack.addArrangedSubview(
            makeSectionCard(
                title: L10n.tr("settings.section.preview", fallback: "Preview"),
                rows: previewRows
            )
        )

        // 4. Software Updates section
        autoCheckUpdatesCheckbox.title = L10n.tr("settings.updates.autoCheck", fallback: "Automatically check for updates")
        autoCheckUpdatesCheckbox.font = .systemFont(ofSize: 13)
        autoCheckUpdatesCheckbox.target = self
        autoCheckUpdatesCheckbox.action = #selector(autoCheckUpdatesToggled(_:))

        autoDownloadUpdatesCheckbox.title = L10n.tr("settings.updates.autoDownload", fallback: "Automatically download and install updates")
        autoDownloadUpdatesCheckbox.font = .systemFont(ofSize: 13)
        autoDownloadUpdatesCheckbox.target = self
        autoDownloadUpdatesCheckbox.action = #selector(autoDownloadUpdatesToggled(_:))

        checkNowButton.title = L10n.tr("settings.updates.checkNow", fallback: "Check Now…")
        checkNowButton.bezelStyle = .rounded
        checkNowButton.controlSize = .regular
        checkNowButton.target = self
        checkNowButton.action = #selector(checkForUpdatesNow(_:))

        updatesStatusLabel.font = .systemFont(ofSize: 11)
        updatesStatusLabel.textColor = .secondaryLabelColor
        updatesStatusLabel.lineBreakMode = .byWordWrapping
        updatesStatusLabel.maximumNumberOfLines = 2

        let updatesFooter = NSStackView(views: [updatesStatusLabel, NSView(), checkNowButton])
        updatesFooter.orientation = .horizontal
        updatesFooter.alignment = .centerY
        updatesFooter.spacing = 8
        updatesFooter.translatesAutoresizingMaskIntoConstraints = false

        rootStack.addArrangedSubview(
            makeSectionCard(
                title: L10n.tr("settings.section.updates", fallback: "Software Updates"),
                rows: [autoCheckUpdatesCheckbox, autoDownloadUpdatesCheckbox, updatesFooter]
            )
        )

        // 5. Command Line Tool section
        cliStatusLabel.font = .systemFont(ofSize: 11)
        cliStatusLabel.textColor = .secondaryLabelColor
        cliStatusLabel.lineBreakMode = .byTruncatingMiddle

        installCLIButton.title = L10n.tr("settings.cli.install", fallback: "Install ‘sutto’…")
        installCLIButton.bezelStyle = .rounded
        installCLIButton.controlSize = .regular
        installCLIButton.target = self
        installCLIButton.action = #selector(installCLIClicked(_:))

        let cliRow = NSStackView(views: [cliStatusLabel, NSView(), installCLIButton])
        cliRow.orientation = .horizontal
        cliRow.alignment = .centerY
        cliRow.spacing = 8
        cliRow.translatesAutoresizingMaskIntoConstraints = false

        rootStack.addArrangedSubview(
            makeSectionCard(
                title: L10n.tr("settings.section.cli", fallback: "Command Line Tool"),
                rows: [cliRow]
            )
        )

        for arranged in rootStack.arrangedSubviews {
            arranged.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        }
        window?.layoutIfNeeded()
        if let fitting = window?.contentView?.fittingSize, fitting.height > 200 {
            window?.setContentSize(NSSize(width: 480, height: max(560, ceil(fitting.height))))
        }
    }

    private func makeSectionCard(title: String, rows: [NSView]) -> NSView {
        let wrapper = NSStackView()
        wrapper.orientation = .vertical
        wrapper.alignment = .leading
        wrapper.spacing = 6
        wrapper.translatesAutoresizingMaskIntoConstraints = false

        let header = NSTextField(labelWithString: title)
        header.font = .systemFont(ofSize: 12, weight: .semibold)
        header.textColor = .secondaryLabelColor
        wrapper.addArrangedSubview(header)

        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.borderWidth = 1
        box.borderColor = NSColor.separatorColor.withAlphaComponent(0.6)
        box.fillColor = NSColor.controlBackgroundColor
        box.contentViewMargins = NSSize(width: 12, height: 10)
        box.translatesAutoresizingMaskIntoConstraints = false

        let inner = NSStackView(views: rows)
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 8
        inner.translatesAutoresizingMaskIntoConstraints = false

        if let boxContent = box.contentView {
            boxContent.addSubview(inner)
            NSLayoutConstraint.activate([
                inner.topAnchor.constraint(equalTo: boxContent.topAnchor),
                inner.leadingAnchor.constraint(equalTo: boxContent.leadingAnchor),
                inner.trailingAnchor.constraint(equalTo: boxContent.trailingAnchor),
                inner.bottomAnchor.constraint(equalTo: boxContent.bottomAnchor)
            ])
        }
        for row in rows {
            row.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true
        }

        wrapper.addArrangedSubview(box)
        box.widthAnchor.constraint(equalTo: wrapper.widthAnchor).isActive = true
        return wrapper
    }

    private func makeLabeledControlRow(title: String, control: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13)
        label.textColor = .labelColor
        let row = NSStackView(views: [label, NSView(), control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    private func makeCaptionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    private func makeHairlineDivider() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        return line
    }

    private func refreshFromStores() {
        let prefs = preferencesStore.load()
        switch prefs.appearance {
        case .system:
            appearanceSegment.selectedSegment = 0
        case .light:
            appearanceSegment.selectedSegment = 1
        case .dark:
            appearanceSegment.selectedSegment = 2
        }
        syntaxHighlightCheckbox.state = prefs.syntaxHighlightingEnabled ? .on : .off
        autosaveCheckbox.state = prefs.autosaveEnabled ? .on : .off
        autoReloadCheckbox.state = prefs.autoReloadCleanFilesEnabled ? .on : .off
        remoteMediaCheckbox.state = prefs.loadRemoteMediaEnabled ? .on : .off

        switch CLIInstaller.currentStatus() {
        case .installed(let path):
            cliStatusLabel.stringValue = L10n.format("settings.cli.installedAt", fallback: "Installed at %@", path)
            installCLIButton.title = L10n.tr("settings.cli.reinstall", fallback: "Reinstall")
        case .notInstalled:
            cliStatusLabel.stringValue = L10n.tr("settings.cli.notInstalled", fallback: "Open files or piped stdin from Terminal via ‘sutto’.")
            installCLIButton.title = L10n.tr("settings.cli.install", fallback: "Install ‘sutto’…")
        }

        let ext = extensionStore.load()
        alertsCheckbox.state = ext.githubAlertsEnabled ? .on : .off
        mathCheckbox.state = ext.texMathEnabled ? .on : .off
        mermaidCheckbox.state = ext.mermaidEnabled ? .on : .off

        let configured = updater?.isConfigured ?? false
        let ready = updater?.isReady ?? false
        let autoCheck = configured && ready ? (updater?.automaticallyChecksForUpdates ?? false) : false
        let autoDownload = configured && ready ? (updater?.automaticallyDownloadsUpdates ?? false) : false
        autoCheckUpdatesCheckbox.state = autoCheck ? .on : .off
        autoCheckUpdatesCheckbox.isEnabled = configured && ready
        autoDownloadUpdatesCheckbox.state = autoDownload ? .on : .off
        autoDownloadUpdatesCheckbox.isEnabled = configured && ready && autoCheck
        checkNowButton.isEnabled = updater?.canCheckForUpdates ?? false

        if !configured {
            updatesStatusLabel.stringValue = L10n.tr(
                "settings.updates.unconfigured",
                fallback: "Automatic updates are enabled in signed release builds."
            )
        } else {
            let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
            updatesStatusLabel.stringValue = L10n.format(
                "settings.updates.version",
                fallback: "Version %@",
                ver
            )
        }
    }

    @objc private func appearanceChanged(_ sender: NSSegmentedControl) {
        var prefs = preferencesStore.load()
        switch sender.selectedSegment {
        case 1:
            prefs.appearance = .light
        case 2:
            prefs.appearance = .dark
        default:
            prefs.appearance = .system
        }
        preferencesStore.save(prefs)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
    }

    @objc private func syntaxHighlightToggled(_ sender: NSButton) {
        var prefs = preferencesStore.load()
        prefs.syntaxHighlightingEnabled = (sender.state == .on)
        preferencesStore.save(prefs)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
    }

    @objc private func autosaveToggled(_ sender: NSButton) {
        var prefs = preferencesStore.load()
        prefs.autosaveEnabled = (sender.state == .on)
        preferencesStore.save(prefs)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
    }

    @objc private func autoReloadToggled(_ sender: NSButton) {
        var prefs = preferencesStore.load()
        prefs.autoReloadCleanFilesEnabled = (sender.state == .on)
        preferencesStore.save(prefs)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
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

    @objc private func remoteMediaToggled(_ sender: NSButton) {
        var prefs = preferencesStore.load()
        prefs.loadRemoteMediaEnabled = (sender.state == .on)
        preferencesStore.save(prefs)
        NotificationCenter.default.post(name: AppDelegate.appPreferencesDidChangeNotification, object: nil)
    }

    @objc private func extensionToggled(_ sender: NSButton) {
        let updated = ExtensionSettings(
            githubAlertsEnabled: alertsCheckbox.state == .on,
            texMathEnabled: mathCheckbox.state == .on,
            mermaidEnabled: mermaidCheckbox.state == .on
        )
        extensionStore.save(updated)
        NotificationCenter.default.post(name: AppDelegate.extensionSettingsDidChangeNotification, object: nil)
    }

    @objc private func autoCheckUpdatesToggled(_ sender: NSButton) {
        updater?.automaticallyChecksForUpdates = (sender.state == .on)
        refreshFromStores()
    }

    @objc private func autoDownloadUpdatesToggled(_ sender: NSButton) {
        updater?.automaticallyDownloadsUpdates = (sender.state == .on)
        refreshFromStores()
    }

    @objc private func checkForUpdatesNow(_ sender: Any?) {
        updater?.checkForUpdates(sender)
    }
}
