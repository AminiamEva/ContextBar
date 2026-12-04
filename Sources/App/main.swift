import AppKit
import ApplicationServices
import CoreGraphics
import TrackpadInput

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var overlay: MenuBarOverlay?
    private let modifierMonitor = ModifierMonitor()
    private let touchBackend = MultitouchBackend()
    private var startupPanel: StartupPanel?
    private var dynamicMenuItems: [NSMenuItem] = []
    private var menuActions: [BarAction] = []
    private var trackpadStatus = ""
    private var settingsHint = ""
    private var lastPermissionCheck: Date?
    private let topPercentageKey = "topTrackpadPercentage"
    private let firstLaunchKey = "hasShownStartupPanel"

    func applicationDidFinishLaunching(_ notification: Notification) {
        let button = statusItem.button
        if let button {
            button.image = NSImage(
                systemSymbolName: "slider.horizontal.3",
                accessibilityDescription: "ContextBar"
            )
            if button.image == nil {
                button.title = "CB"
            }
            button.toolTip = "ContextBar"

            let menu = NSMenu()
            menu.delegate = self
            let status = menu.addItem(withTitle: "Status…", action: #selector(showStartupPanel), keyEquivalent: "")
            status.target = self
            let range = menu.addItem(withTitle: "Trackpad Top Edge", action: nil, keyEquivalent: "")
            let percentages = NSMenu()
            for percentage in 10...12 {
                let item = percentages.addItem(withTitle: "\(percentage)%", action: #selector(setTopPercentage(_:)), keyEquivalent: "")
                item.target = self
                item.tag = percentage
                item.state = percentage == topPercentage ? .on : .off
            }
            range.submenu = percentages
            let preview = menu.addItem(withTitle: "Preview Timeline", action: #selector(toggleTimelinePreview(_:)), keyEquivalent: "")
            preview.target = self
            let reveal = menu.addItem(withTitle: "Show ContextBar in Finder", action: #selector(revealApplication), keyEquivalent: "")
            reveal.target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit ContextBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            statusItem.menu = menu

            overlay = MenuBarOverlay(anchor: button)
            overlay?.actionInvoked = { [weak self] action in self?.perform(action) }
            modifierMonitor.optionDidChange = { [weak self] down in
                self?.optionChanged(down)
            }
            modifierMonitor.statusDidChange = { [weak self] in self?.updateStartupPanel() }
            modifierMonitor.refreshPermission()
            overlay?.statusDidChange = { [weak self] _ in
                self?.updateStartupPanel()
            }
        }

        if let flag = CommandLine.arguments.firstIndex(of: "--smoke-test"),
           CommandLine.arguments.indices.contains(flag + 1) {
            runSmokeTest(markerPath: CommandLine.arguments[flag + 1])
            return
        }

        if !UserDefaults.standard.bool(forKey: firstLaunchKey), !AXIsProcessTrusted() {
            UserDefaults.standard.set(true, forKey: firstLaunchKey)
            showStartupPanel()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showStartupPanel()
        return false
    }

    @objc private func showStartupPanel() {
        let panel = startupPanel ?? StartupPanel(target: self,
                                                 accessibilityAction: #selector(requestAccessibility),
                                                 inputMonitoringAction: #selector(requestInputMonitoring),
                                                 refreshAction: #selector(refresh))
        startupPanel = panel
        panel.makeKeyAndOrderFront(nil)
        recheckPermissions()
    }

    private func updateStartupPanel() {
        let message = overlay?.statusMessage ?? "The menu bar icon could not be created. Quit and reopen ContextBar."
        guard let startupPanel, startupPanel.isVisible else { return }
        var lines = [modifierMonitor.statusMessage, message]
        if modifierMonitor.optionDown, !trackpadStatus.isEmpty {
            lines.append(trackpadStatus)
        }
        if !settingsHint.isEmpty {
            lines.append(settingsHint)
        }
        startupPanel.showStatus(lines.joined(separator: "\n\n"),
                                accessibilityGranted: AXIsProcessTrusted(),
                                inputMonitoringGranted: CGPreflightListenEventAccess(),
                                canRequestInputMonitoring: modifierMonitor.canRequestInputMonitoring,
                                checkedAt: lastPermissionCheck)
    }

    @objc private func toggleTimelinePreview(_ item: NSMenuItem) {
        let preview = item.state != .on
        item.state = preview ? .on : .off
        overlay?.setPreviewTimeline(preview)
    }

    @objc private func revealApplication() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    private var topPercentage: Int {
        let saved = UserDefaults.standard.integer(forKey: topPercentageKey)
        return (10...12).contains(saved) ? saved : 12
    }

    @objc private func setTopPercentage(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.tag, forKey: topPercentageKey)
        sender.menu?.items.forEach { $0.state = $0 === sender ? .on : .off }
    }

    func menuWillOpen(_ menu: NSMenu) {
        dynamicMenuItems.forEach { menu.removeItem($0) }
        dynamicMenuItems.removeAll(keepingCapacity: true)
        let app = NSWorkspace.shared.frontmostApplication
        let context = BarActions.context(for: app)
        let system = BarActions.system()
        menuActions = context + system
        for (index, action) in menuActions.enumerated() {
            if index == 0 || index == context.count {
                let heading = index < context.count ? app?.localizedName ?? "Current App" : "System"
                let item = NSMenuItem(title: heading, action: nil, keyEquivalent: "")
                item.isEnabled = false
                appendMenuItem(item, to: menu)
            }
            let item = NSMenuItem(title: action.title, action: #selector(invokeMenuAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.indentationLevel = 1
            item.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)
            appendMenuItem(item, to: menu)
        }
        if !menuActions.isEmpty { appendMenuItem(.separator(), to: menu) }
    }

    private func appendMenuItem(_ item: NSMenuItem, to menu: NSMenu) {
        menu.insertItem(item, at: dynamicMenuItems.count)
        dynamicMenuItems.append(item)
    }

    @objc private func invokeMenuAction(_ sender: NSMenuItem) {
        guard menuActions.indices.contains(sender.tag) else { return }
        perform(menuActions[sender.tag])
    }

    private func perform(_ action: BarAction) {
        if !action.perform() {
            settingsHint = "\(action.title) is unavailable in the current app or device."
            showStartupPanel()
        } else if action.id == "mute" {
            overlay?.invalidate()
        }
    }

    private func optionChanged(_ down: Bool) {
        overlay?.setOptionDown(down)
        statusItem.button?.contentTintColor = down ? .controlAccentColor : nil
        if down, let overlay, overlay.trackpadControlCount > 0 {
            let result = touchBackend.start(topFraction: Float(topPercentage) / 100,
                                            controlCount: overlay.trackpadControlCount,
                                            continuous: overlay.usesContinuousInput) { [weak self] index, position in
                guard let self, self.modifierMonitor.optionDown else { return }
                self.overlay?.setSelection(index, position: position)
            }
            switch result {
            case .listening:
                trackpadStatus = "Touch the top edge of the built-in trackpad with one finger."
            case .frameworkUnavailable:
                trackpadStatus = "The trackpad interface is unavailable on this system."
            case .builtInTrackpadUnavailable:
                trackpadStatus = "No built-in trackpad was found."
            case .couldNotStart:
                trackpadStatus = "The built-in trackpad listener could not start."
            }
        } else {
            touchBackend.stop()
            trackpadStatus = down ? "Use the ContextBar menu when there is no inline strip." : ""
        }
        updateStartupPanel()
    }

    @objc private func requestAccessibility() {
        openPrivacySettings(.accessibility)
        if !AXIsProcessTrusted() {
            let prompt = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(prompt)
        }
    }

    @objc private func requestInputMonitoring() {
        openPrivacySettings(.inputMonitoring)
        if !CGPreflightListenEventAccess() {
            _ = CGRequestListenEventAccess()
        }
    }

    @discardableResult
    private func openPrivacySettings(_ settings: PrivacySettings) -> Bool {
        startupPanel?.orderOut(nil)
        let opened = settings.open()
        settingsHint = opened ? settings.setupInstructions
            : "Open this page manually: " + settings.manualPath + " " + settings.setupInstructions
        if !opened {
            showStartupPanel()
        }
        return opened
    }

    @objc private func refresh() {
        settingsHint = ""
        recheckPermissions()
    }

    private func recheckPermissions() {
        modifierMonitor.refreshPermission()
        overlay?.refreshNow()
        lastPermissionCheck = Date()
        updateStartupPanel()
    }

    private func runSmokeTest(markerPath: String) {
        showStartupPanel()
        DispatchQueue.main.async {
            guard self.startupPanel?.isVisible == true, self.statusItem.button != nil,
                  self.statusItem.menu?.items.contains(where: { $0.action == #selector(self.showStartupPanel) }) == true,
                  self.statusItem.menu?.items.contains(where: { $0.action == #selector(self.revealApplication) && $0.target === self }) == true,
                  self.statusItem.menu?.items.contains(where: { $0.action == #selector(self.toggleTimelinePreview(_:)) }) == true,
                  Bundle.main.bundleURL.pathExtension == "app",
                  FileManager.default.fileExists(atPath: Bundle.main.bundleURL.path),
                  self.overlay != nil
            else { exit(EXIT_FAILURE) }
            let previousCheck = self.lastPermissionCheck
            self.refresh()
            guard self.lastPermissionCheck != previousCheck,
                  self.startupPanel?.permissionStatusText.contains("Last checked:") == true
            else {
                fputs("Refresh did not update the permissions status.\n", stderr)
                exit(EXIT_FAILURE)
            }

            for settings in [PrivacySettings.accessibility, .inputMonitoring] {
                self.startupPanel?.makeKeyAndOrderFront(nil)
                guard self.openPrivacySettings(settings), self.startupPanel?.isVisible == false else {
                    fputs("Settings navigation did not open or left the status window visible.\n", stderr)
                    exit(EXIT_FAILURE)
                }
            }
            do {
                try Data("ContextBar launched through Launch Services\nRefresh updated permission status\nBoth settings actions opened and hid the status panel\n".utf8)
                    .write(to: URL(fileURLWithPath: markerPath), options: .atomic)
                NSApp.terminate(nil)
            } catch {
                fputs("Cannot write launch smoke test result: \(error)\n", stderr)
                exit(EXIT_FAILURE)
            }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
