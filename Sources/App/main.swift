import AppKit
import ApplicationServices
import TrackpadInput

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var overlay: MenuBarOverlay?
    private let modifierMonitor = ModifierMonitor()
    private let touchBackend = MultitouchBackend()
    private var startupPanel: StartupPanel?
    private var selection: Int?
    private var trackpadStatus = ""
    private var settingsHint = ""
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
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit ContextBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            statusItem.menu = menu

            overlay = MenuBarOverlay(anchor: button)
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

        if !UserDefaults.standard.bool(forKey: firstLaunchKey) {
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
        panel.orderFrontRegardless()
        updateStartupPanel()
        overlay?.invalidate()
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
                                needsAccessibility: overlay != nil && !AXIsProcessTrusted(),
                                canRequestInputMonitoring: overlay != nil && modifierMonitor.canRequestInputMonitoring)
    }

    private var topPercentage: Int {
        let saved = UserDefaults.standard.integer(forKey: topPercentageKey)
        return (10...12).contains(saved) ? saved : 12
    }

    @objc private func setTopPercentage(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.tag, forKey: topPercentageKey)
        sender.menu?.items.forEach { $0.state = $0 === sender ? .on : .off }
    }

    private func optionChanged(_ down: Bool) {
        overlay?.setOptionDown(down)
        selection = nil
        updateStatusItem()
        if down {
            let result = touchBackend.start(topFraction: Float(topPercentage) / 100,
                                            controlCount: MenuBarOverlay.controls.count) { [weak self] index in
                guard let self, self.modifierMonitor.optionDown else { return }
                self.selection = index
                self.overlay?.setSelection(index)
                self.updateStatusItem()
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
            overlay?.setSelection(nil)
        }
        updateStartupPanel()
    }

    private func updateStatusItem() {
        var symbol = modifierMonitor.optionDown ? "option" : "slider.horizontal.3"
        var label = modifierMonitor.optionDown ? "ContextBar: Option held" : "ContextBar"
        if let selection {
            (symbol, label) = MenuBarOverlay.controls[selection]
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        statusItem.button?.image = image
        statusItem.button?.title = image == nil ? "CB" : ""
        statusItem.button?.toolTip = label
    }

    @objc private func requestAccessibility() {
        if !AXIsProcessTrusted() {
            let prompt = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(prompt)
        }
        openPrivacySettings(.accessibility)
    }

    @objc private func requestInputMonitoring() {
        modifierMonitor.requestInputMonitoring()
        openPrivacySettings(.inputMonitoring)
    }

    private func openPrivacySettings(_ settings: PrivacySettings) {
        let opened = settings.open()
        settingsHint = opened ? "Find ContextBar under " + settings.manualPath
            : "Open this page manually: " + settings.manualPath
        updateStartupPanel()
    }

    @objc private func refresh() {
        settingsHint = ""
        modifierMonitor.refreshPermission()
        overlay?.invalidate()
    }

    private func runSmokeTest(markerPath: String) {
        showStartupPanel()
        DispatchQueue.main.async {
            guard self.startupPanel?.isVisible == true, self.statusItem.button != nil,
                  self.statusItem.menu?.items.first?.action == #selector(self.showStartupPanel),
                  self.overlay != nil
            else { exit(EXIT_FAILURE) }
            guard PrivacySettings.accessibility.openPane(), PrivacySettings.inputMonitoring.openPane() else {
                fputs("macOS rejected a permission settings URL.\n", stderr)
                exit(EXIT_FAILURE)
            }
            do {
                try Data("ContextBar launched through Launch Services\nmacOS accepted both permission settings URLs\n".utf8)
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
