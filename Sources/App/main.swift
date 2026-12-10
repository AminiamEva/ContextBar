import AppKit
import ApplicationServices
import CoreGraphics
import Geometry
import TrackpadInput

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var overlay: MenuBarOverlay?
    private let pinned = PinnedApplications()
    private var levelFeedback: LevelFeedback?
    private let modifierMonitor = ModifierMonitor()
    private let touchBackend = MultitouchBackend()
    private let pressMonitor = TrackpadPressMonitor()
    private var touchConfirmation = TouchConfirmation()
    private var touchTimeout: Timer?
    private var settingsWindow: NSWindow?
    private var updateTimer: Timer?
    private var updateStatusField: NSTextField?
    private var updateFrequencyPopup: NSPopUpButton?
    private var updateBusy = false
    private var updateInstallerLaunched = false
    private var updateStatus = ""
    private let experimentalProgressKey = "experimentalProgressControls"
    private var experimentalProgressEnabled: Bool { UserDefaults.standard.bool(forKey: experimentalProgressKey) }
    private var startupPanel: StartupPanel?
    private var dynamicMenuItems: [NSMenuItem] = []
    private var menuActions: [BarAction] = []
    private var runningApplications: [NSRunningApplication] = []
    private var trackpadStatus = ""
    private var trackpadProbe: DispatchWorkItem?
    private var settingsHint = ""
    private var updatePermissionReview: AppUpdates.PermissionMigration?
    private var lastActionStatus = ""
    private var lastPermissionCheck: Date?
    private var lastSettingsLaunch: (PrivacySettings, TimeInterval)?
    private var restarting = false
    private let compatibleClickKey = "allowUnmarkedTrackpadClick"
    private let topPercentageKey = "topTrackpadPercentage"
    private let hideInlineKey = "hideInlineControls"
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
            let settings = menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
            settings.target = self
            let updates = menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
            updates.target = self
            let range = menu.addItem(withTitle: "Trackpad Top Edge", action: nil, keyEquivalent: "")
            let percentages = NSMenu()
            for percentage in [10, 11, 12, 15, 20] {
                let item = percentages.addItem(withTitle: "\(percentage)%", action: #selector(setTopPercentage(_:)), keyEquivalent: "")
                item.target = self
                item.tag = percentage
                item.state = percentage == topPercentage ? .on : .off
            }
            range.submenu = percentages
            let compatibility = menu.addItem(withTitle: "Trackpad Click Compatibility",
                                             action: #selector(toggleTrackpadClickCompatibility(_:)), keyEquivalent: "")
            compatibility.target = self
            pressMonitor.acceptsUnmarkedPress = UserDefaults.standard.bool(forKey: compatibleClickKey)
            compatibility.state = pressMonitor.acceptsUnmarkedPress ? .on : .off
            let inline = menu.addItem(withTitle: "Show Inline Controls", action: #selector(toggleInline(_:)), keyEquivalent: "")
            inline.target = self
            inline.state = UserDefaults.standard.bool(forKey: hideInlineKey) ? .off : .on
            let preview = menu.addItem(withTitle: "Preview Timeline", action: #selector(toggleTimelinePreview(_:)), keyEquivalent: "")
            preview.target = self
            preview.isHidden = !experimentalProgressEnabled
            let edge = menu.addItem(withTitle: "Set Up Edge Media…", action: #selector(setUpEdgeMedia), keyEquivalent: "")
            edge.target = self
            let reveal = menu.addItem(withTitle: "Show ContextBar in Finder", action: #selector(revealApplication), keyEquivalent: "")
            reveal.target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit ContextBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            statusItem.menu = menu

            overlay = MenuBarOverlay(anchor: button)
            overlay?.actionInvoked = { [weak self] action in self?.perform(action) }
            overlay?.presentationDidClear = { [weak self] in self?.levelFeedback?.hide() }
            overlay?.layoutDidInvalidate = { [weak self] in self?.cancelTrackpadSelection() }
            overlay?.layoutDidUpdate = { [weak self] in
                guard let self, self.modifierMonitor.optionDown else { return }
                self.optionChanged(true)
            }
            overlay?.sliderActionFinished = { [weak self] title, accepted in
                self?.actionFinished(title, accepted: accepted)
                self?.overlay?.showActionFeedback(for: nil, accepted: accepted)
            }
            pressMonitor.claimTaggedTapEvent = { [weak self] in self?.touchBackend.claimRecentTapEvent() == true }
            pressMonitor.prepareAction = { [weak self] in self?.prepareTrackpadPress() }
            pressMonitor.unverifiedPress = { [weak self] in
                guard let self, self.modifierMonitor.optionDown, self.touchBackend.hasRecentContact else { return }
                self.trackpadStatus = "macOS did not mark the click as trackpad input. Try Trackpad Click Compatibility in the ContextBar menu."
                self.updateStartupPanel()
            }
            pressMonitor.pressEnded = { [weak self] in self?.overlay?.finishTrackpadDrag() }
            overlay?.pinnedActions = { [weak self] in self?.pinned.actions() ?? [] }
            overlay?.enabled = !UserDefaults.standard.bool(forKey: hideInlineKey)
            overlay?.setExperimentalProgress(experimentalProgressEnabled)
            pinned.didChange = { [weak self] in self?.overlay?.invalidate() }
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

        let installerError = AppUpdates.takeInstallerError()
        updatePermissionReview = AppUpdates.takePermissionMigration()
        if let installerError { updateStatus = installerError }
        if installerError == nil, AppUpdates.automatic, AppUpdates.pending() != nil,
           !CommandLine.arguments.contains("--show-status"), startUpdateInstaller(relaunch: true) {
            NSApp.terminate(nil)
            return
        }
        scheduleAutomaticCheck(minimumDelay: 8)

        if updatePermissionReview?.needsReview == true || CommandLine.arguments.contains("--show-status")
            || (!UserDefaults.standard.bool(forKey: firstLaunchKey) && !AXIsProcessTrusted()) {
            UserDefaults.standard.set(true, forKey: firstLaunchKey)
            showStartupPanel()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        updateTimer?.invalidate()
        levelFeedback?.hide()
        if !restarting, !updateInstallerLaunched, AppUpdates.automatic, AppUpdates.pending() != nil {
            _ = startUpdateInstaller(relaunch: false)
        }
    }

    private func scheduleAutomaticCheck(minimumDelay: TimeInterval = 0) {
        updateTimer?.invalidate()
        updateTimer = nil
        guard !updateBusy, !updateInstallerLaunched, let checkAt = AppUpdates.nextAutomaticCheck()
        else { return }
        let fireDate = max(checkAt, Date().addingTimeInterval(minimumDelay))
        let timer = Timer(fire: fireDate, interval: 0, repeats: false) { [weak self] _ in
            guard let self, AppUpdates.automatic else { return }
            self.updateTimer = nil
            self.performUpdateCheck(manually: false)
        }
        timer.tolerance = min(60, max(0, fireDate.timeIntervalSinceNow / 10))
        updateTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func checkForUpdates() {
        performUpdateCheck(manually: true)
    }

    private func performUpdateCheck(manually: Bool) {
        if manually, let pending = AppUpdates.pending(), !updateBusy {
            offerUpdate(pending)
            return
        }
        guard !updateBusy, !updateInstallerLaunched else { return }
        updateBusy = true
        updateTimer?.invalidate()
        updateTimer = nil
        AppUpdates.recordCheck()
        showUpdateStatus("Checking for updates…")
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.updateBusy = false
                self.scheduleAutomaticCheck()
            }
            do {
                guard let update = try await AppUpdates.check() else {
                    let message = "ContextBar \(AppUpdates.currentVersion) is up to date."
                    self.showUpdateStatus(message)
                    if manually { self.showUpdateAlert(title: "You're up to date", message: message) }
                    return
                }
                self.showUpdateStatus("Downloading ContextBar \(update.version)…")
                try await AppUpdates.download(update)
                self.showUpdateStatus("ContextBar \(update.version) is ready to install.")
                if manually { self.offerUpdate(update) }
            } catch {
                self.showUpdateStatus(error.localizedDescription)
                if manually {
                    self.showUpdateAlert(title: "Could not update ContextBar", message: error.localizedDescription)
                }
            }
        }
    }

    private func offerUpdate(_ update: AppUpdates.Update) {
        let alert = NSAlert()
        alert.messageText = "ContextBar \(update.version) is ready"
        alert.informativeText = AppUpdates.automatic
            ? "It will install automatically when you quit. You can also restart now."
            : "Restart to install the verified update."
        alert.addButton(withTitle: "Update and Restart")
        alert.addButton(withTitle: "Later")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            if startUpdateInstaller(relaunch: true) {
                NSApp.terminate(nil)
            } else {
                showUpdateAlert(title: "Could not install the update", message: updateStatus)
            }
        }
    }

    @discardableResult
    private func startUpdateInstaller(relaunch: Bool) -> Bool {
        do {
            try AppUpdates.launchInstaller(relaunch: relaunch)
            updateInstallerLaunched = true
            return true
        } catch {
            showUpdateStatus(error.localizedDescription)
            return false
        }
    }

    private func showUpdateStatus(_ message: String) {
        updateStatus = message
        updateStatusField?.stringValue = message
    }

    private func showUpdateAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        NSApp.activate()
        alert.runModal()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showStartupPanel()
        return false
    }

    @objc private func showStartupPanel() {
        let panel = startupPanel ?? StartupPanel(target: self,
                                                 accessibilityAction: #selector(requestAccessibility),
                                                 inputMonitoringAction: #selector(requestInputMonitoring),
                                                 refreshAction: #selector(refresh),
                                                 restartAction: #selector(restartApplication),
                                                 revealAction: #selector(revealApplication))
        startupPanel = panel
        panel.delegate = self
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        NSApp.activate()
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        recheckPermissions()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === startupPanel {
            recheckPermissions()
        }
    }

    private func updateStartupPanel() {
        let message = overlay?.statusMessage ?? "The menu bar icon could not be created. Quit and reopen ContextBar."
        guard let startupPanel, startupPanel.isVisible else { return }
        var lines = [modifierMonitor.statusMessage, message]
        if !trackpadStatus.isEmpty {
            lines.append(trackpadStatus)
        }
        if updatePermissionReview?.needsReview == true {
            lines.append("The update changed ContextBar’s signing identity. Use the permission buttons below to authorize this copy.")
        }
        if !settingsHint.isEmpty {
            lines.append(settingsHint)
        }
        if !lastActionStatus.isEmpty {
            lines.append(lastActionStatus)
        }
        let accessibility = AXIsProcessTrusted()
        let inputMonitoring = CGPreflightListenEventAccess()
        let optionVerified = modifierMonitor.optionInputVerified
        if (!accessibility || (!inputMonitoring && !optionVerified)), settingsHint.isEmpty {
            lines.append("If Settings already shows On, re-add the running copy shown below and click Restart ContextBar.")
        }
        startupPanel.showStatus(lines.joined(separator: "\n\n"),
                                accessibilityGranted: accessibility,
                                inputMonitoringGranted: inputMonitoring,
                                optionInputVerified: optionVerified,
                                checkedAt: lastPermissionCheck,
                                appURL: Bundle.main.bundleURL)
    }

    @objc private func showSettings() {
        if let settingsWindow {
            NSApp.activate()
            settingsWindow.makeKeyAndOrderFront(nil)
            return
        }

        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 430, height: 285),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "ContextBar Settings"
        window.isReleasedWhenClosed = false

        let heading = NSTextField(labelWithString: "Experimental")
        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        let checkbox = NSButton(checkboxWithTitle: "Enable progress bars and sliders", target: self,
                                action: #selector(toggleExperimentalProgress(_:)))
        checkbox.state = experimentalProgressEnabled ? .on : .off
        let detail = NSTextField(wrappingLabelWithString: "Show playback progress for supported media and enable volume and brightness sliders.")
        detail.textColor = .secondaryLabelColor
        let updateHeading = NSTextField(labelWithString: "Updates")
        updateHeading.font = .systemFont(ofSize: 15, weight: .semibold)
        let automaticUpdate = NSButton(checkboxWithTitle: "Install updates automatically", target: self,
                                       action: #selector(toggleAutomaticUpdates(_:)))
        automaticUpdate.state = AppUpdates.automatic ? .on : .off
        let frequency = NSPopUpButton(frame: .zero, pullsDown: false)
        for choice in AppUpdates.CheckFrequency.allCases {
            frequency.addItem(withTitle: choice.title)
            frequency.menu?.items.last?.tag = choice.rawValue
        }
        frequency.select(frequency.itemArray.first { $0.tag == AppUpdates.checkFrequency().rawValue })
        frequency.target = self
        frequency.action = #selector(changeUpdateFrequency(_:))
        frequency.setAccessibilityLabel("Check frequency")
        frequency.isEnabled = AppUpdates.automatic
        updateFrequencyPopup = frequency
        let frequencyRow = NSStackView(views: [NSTextField(labelWithString: "Check frequency"), frequency])
        frequencyRow.alignment = .centerY
        frequencyRow.spacing = 12
        let check = NSButton(title: "Check for Updates…", target: self, action: #selector(checkForUpdates))
        let currentStatus = NSTextField(wrappingLabelWithString: updateStatus.isEmpty
                                        ? "Version \(AppUpdates.currentVersion)" : updateStatus)
        currentStatus.textColor = .secondaryLabelColor
        updateStatusField = currentStatus
        let stack = NSStackView(views: [heading, checkbox, detail, updateHeading, automaticUpdate, frequencyRow, check, currentStatus])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        guard let content = window.contentView else { return }
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 21),
            detail.widthAnchor.constraint(equalTo: stack.widthAnchor),
            currentStatus.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        settingsWindow = window
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func toggleAutomaticUpdates(_ item: NSButton) {
        UserDefaults.standard.set(item.state == .on, forKey: AppUpdates.automaticKey)
        updateFrequencyPopup?.isEnabled = item.state == .on
        scheduleAutomaticCheck()
    }

    @objc private func changeUpdateFrequency(_ sender: NSPopUpButton) {
        guard let selected = sender.selectedItem, let frequency = AppUpdates.CheckFrequency(rawValue: selected.tag)
        else { return }
        AppUpdates.setCheckFrequency(frequency)
        scheduleAutomaticCheck()
    }

    @objc private func toggleExperimentalProgress(_ item: NSButton) {
        let enabled = item.state == .on
        UserDefaults.standard.set(enabled, forKey: experimentalProgressKey)
        if let preview = statusItem.menu?.items.first(where: { $0.action == #selector(toggleTimelinePreview(_:)) }) {
            preview.isHidden = !enabled
            if !enabled { preview.state = .off }
        }
        overlay?.setExperimentalProgress(enabled)
    }

    @objc private func toggleTimelinePreview(_ item: NSMenuItem) {
        let preview = item.state != .on
        item.state = preview ? .on : .off
        overlay?.setPreviewTimeline(preview)
    }

    @objc private func toggleTrackpadClickCompatibility(_ item: NSMenuItem) {
        pressMonitor.acceptsUnmarkedPress.toggle()
        item.state = pressMonitor.acceptsUnmarkedPress ? .on : .off
        UserDefaults.standard.set(pressMonitor.acceptsUnmarkedPress, forKey: compatibleClickKey)
    }

    @objc private func setUpEdgeMedia() {
        let alert = NSAlert()
        do {
            let folder = try BrowserMedia.register()
            alert.messageText = "Enable media in Microsoft Edge"
            alert.informativeText = "Open edge://extensions, turn on Developer mode, choose Load unpacked, and select the EdgeMedia folder shown in Finder. Reload your media tab."
            alert.addButton(withTitle: "Show in Finder")
            NSApp.activate()
            alert.runModal()
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch {
            alert.messageText = "Edge Media could not be set up"
            alert.informativeText = error.localizedDescription
            NSApp.activate()
            alert.runModal()
        }
    }

    @objc private func toggleInline(_ item: NSMenuItem) {
        let enabled = item.state != .on
        item.state = enabled ? .on : .off
        UserDefaults.standard.set(!enabled, forKey: hideInlineKey)
        overlay?.enabled = enabled
    }

    @objc private func chooseSystemSlider(_ item: NSMenuItem) {
        if let menu = statusItem.menu {
            menu.items.first(where: { $0.action == #selector(toggleTimelinePreview(_:)) })?.state = .off
        }
        overlay?.setSystemSlider(SystemSlider(rawValue: item.tag), showSystemControls: item.tag == -1)
    }

    @objc private func revealApplication() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    private var topPercentage: Int {
        let saved = UserDefaults.standard.integer(forKey: topPercentageKey)
        return [10, 11, 12, 15, 20].contains(saved) ? saved : 12
    }

    @objc private func setTopPercentage(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.tag, forKey: topPercentageKey)
        sender.menu?.items.forEach { $0.state = $0 === sender ? .on : .off }
    }

    func menuWillOpen(_ menu: NSMenu) {
        dynamicMenuItems.forEach { menu.removeItem($0) }
        dynamicMenuItems.removeAll(keepingCapacity: true)
        let frontmost = NSWorkspace.shared.frontmostApplication
        let app = frontmost?.processIdentifier == getpid() ? overlay?.actionApplication : frontmost
        menuActions.removeAll(keepingCapacity: true)
        if experimentalProgressEnabled, let level = AudioControls.volume {
            let item = NSMenuItem(title: "Volume", action: nil, keyEquivalent: "")
            let view = NSView(frame: NSRect(x: 0, y: 0, width: 242, height: 42))
            let label = NSTextField(labelWithString: "Volume")
            label.frame = NSRect(x: 14, y: 12, width: 60, height: 18)
            let slider = NSSlider(value: Double(level), minValue: 0, maxValue: 1,
                                  target: self, action: #selector(changeVolume(_:)))
            slider.frame = NSRect(x: 80, y: 10, width: 145, height: 21)
            slider.setAccessibilityLabel("Output Volume")
            slider.isContinuous = true
            view.addSubview(label)
            view.addSubview(slider)
            item.view = view
            appendMenuItem(item, to: menu)
        }

        let groups = [
            (app?.localizedName ?? "Current App", BarActions.context(for: app)),
            ("System", BarActions.system()),
            ("Pinned", pinned.actions())
        ]
        for (heading, actions) in groups where !actions.isEmpty {
            let item = NSMenuItem(title: heading, action: nil, keyEquivalent: "")
            item.isEnabled = false
            appendMenuItem(item, to: menu)
            for action in actions {
                let entry = actionMenuItem(action)
                entry.indentationLevel = 1
                appendMenuItem(entry, to: menu)
            }
        }

        let windows = BarActions.windows(for: app)
        if !windows.isEmpty {
            let group = NSMenuItem(title: "Switch Window", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for action in windows { submenu.addItem(actionMenuItem(action)) }
            group.submenu = submenu
            appendMenuItem(group, to: menu)
        }

        runningApplications = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.localizedName != nil && !$0.isTerminated
        }.sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
        if !runningApplications.isEmpty {
            let group = NSMenuItem(title: "Switch App", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for (index, running) in runningApplications.enumerated() {
                let item = submenu.addItem(withTitle: running.localizedName ?? "Application",
                                           action: #selector(switchApplication(_:)), keyEquivalent: "")
                item.tag = index
                item.target = self
                item.state = running == app ? .on : .off
            }
            group.submenu = submenu
            appendMenuItem(group, to: menu)
        }

        let availableSliders = experimentalProgressEnabled ? SystemSlider.allCases.filter { $0.value != nil } : []
        let group = NSMenuItem(title: "Control Strip", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let automatic = submenu.addItem(withTitle: "Automatic Controls", action: #selector(chooseSystemSlider(_:)), keyEquivalent: "")
        automatic.target = self
        automatic.state = overlay?.systemSlider == nil && overlay?.showsSystemControls != true ? .on : .off
        let system = submenu.addItem(withTitle: "System Buttons", action: #selector(chooseSystemSlider(_:)), keyEquivalent: "")
        system.target = self
        system.tag = -1
        system.state = overlay?.showsSystemControls == true ? .on : .off
        for slider in availableSliders {
            let item = submenu.addItem(withTitle: slider.title, action: #selector(chooseSystemSlider(_:)), keyEquivalent: "")
            item.target = self
            item.tag = slider.rawValue
            item.state = overlay?.systemSlider == slider ? .on : .off
        }
        group.submenu = submenu
        appendMenuItem(group, to: menu)

        let manage = NSMenuItem(title: "Manage Pinned Apps", action: nil, keyEquivalent: "")
        manage.submenu = pinned.managementMenu()
        appendMenuItem(manage, to: menu)
        appendMenuItem(.separator(), to: menu)
    }

    private func actionMenuItem(_ action: BarAction) -> NSMenuItem {
        let item = NSMenuItem(title: action.title, action: #selector(invokeMenuAction(_:)), keyEquivalent: "")
        item.target = self
        item.tag = menuActions.count
        item.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)
        menuActions.append(action)
        return item
    }

    @objc private func changeVolume(_ sender: NSSlider) {
        actionFinished("Volume", accepted: AudioControls.setVolume(sender.floatValue))
    }

    @objc private func switchApplication(_ sender: NSMenuItem) {
        guard runningApplications.indices.contains(sender.tag) else { return }
        _ = runningApplications[sender.tag].activate(from: NSRunningApplication.current, options: [])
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
        let context = overlay?.feedbackContext
        let accepted = action.perform()
        if action.id == ScreenshotShortcut.actionID {
            let status = accepted ? "Sent the macOS Screenshot shortcut."
                : (CGPreflightPostEventAccess() ? "Could not send the Screenshot shortcut."
                   : "Screenshot requires ContextBar in System Settings → Accessibility.")
            setLastActionStatus(status)
        } else {
            actionFinished(action.title, accepted: accepted)
        }
        if action.id == BarActions.playbackID { overlay?.playbackActionInvoked() }
        guard overlay?.feedbackContext == context else { return }
        overlay?.showActionFeedback(for: action.id, accepted: accepted)
        if let control = action.levelFeedback, let anchor = statusItem.button {
            if levelFeedback == nil { levelFeedback = LevelFeedback() }
            levelFeedback?.show(control, accepted: accepted, attachedTo: anchor)
        }
    }

    private func actionFinished(_ title: String, accepted: Bool) {
        setLastActionStatus(accepted ? "Last action: \(title) — accepted." : "Last action: \(title) — could not confirm.")
    }

    private func setLastActionStatus(_ status: String) {
        lastActionStatus = status
        updateStartupPanel()
    }

    private func optionChanged(_ down: Bool) {
        overlay?.setOptionDown(down)
        let name = down ? "option" : "slider.horizontal.3"
        let label = down ? "ContextBar: Option held" : "ContextBar"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: label)
        statusItem.button?.image = image
        statusItem.button?.title = image == nil ? "CB" : ""
        if down, let overlay, overlay.trackpadControlCount > 0 {
            trackpadProbe?.cancel()
            let result = touchBackend.start(topFraction: Float(topPercentage) / 100,
                                            controlCount: overlay.trackpadControlCount,
                                            continuous: overlay.usesContinuousInput,
                                            onTap: { [weak self] index, position in
                                                self?.performTrackpadTap(index: index, position: position)
                                            }) { [weak self] index, position, touched in
                guard let self, self.modifierMonitor.optionDown else { return }
                self.updateTrackpadSelection(index, position: position, touched: touched)
            }
            switch result {
            case .listening:
                trackpadStatus = "Waiting for touch on the built-in trackpad."
                _ = pressMonitor.arm()
                let probe = DispatchWorkItem { [weak self] in
                    guard let self, self.modifierMonitor.optionDown, !self.touchBackend.receivedTouchFrames else { return }
                    self.trackpadStatus = "No touch frames received. Hold Option, lift your fingers, then touch the top edge."
                    self.updateStartupPanel()
                }
                trackpadProbe = probe
                DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: probe)
            case .frameworkUnavailable:
                trackpadStatus = "The trackpad interface is unavailable on this system."
            case .builtInTrackpadUnavailable:
                trackpadStatus = "No built-in trackpad was found."
            case .couldNotStart:
                trackpadStatus = "The built-in trackpad listener could not start."
            }
        } else {
            cancelTrackpadSelection()
            if down { trackpadStatus = "There is no visible strip to select. Use the ContextBar menu." }
        }
        updateStartupPanel()
    }

    private func updateTrackpadSelection(_ index: Int?, position: Float?, touched: Bool) {
        let previousTitle = overlay?.selectedTitle
        overlay?.setSelection(index, position: position)
        if position != nil, let title = overlay?.selectedTitle, title != previousTitle {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        touchConfirmation.updateContact(present: position != nil)
        if touchConfirmation.isReady {
            if pressMonitor.arm() {
                trackpadStatus = "Selected: \(overlay?.selectedTitle ?? "Control"). Tap or press the trackpad to use it."
                watchForLostTouch()
            } else {
                trackpadStatus = "Touch detected. macOS did not enable trackpad click handling."
            }
        } else if position == nil {
            touchTimeout?.invalidate()
            touchTimeout = nil
            trackpadStatus = touched ? "Touch detected. Start with one finger at the top edge."
                : "Touch released. Start a new selection at the top edge."
        }
        let symbol = position == nil ? (touched ? "hand.point.up.left" : "option") : "hand.tap"
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: trackpadStatus)
        updateStartupPanel()
    }

    private func clearConfirmation() {
        pressMonitor.disarm()
        touchTimeout?.invalidate()
        touchTimeout = nil
    }

    private func cancelTrackpadSelection() {
        trackpadProbe?.cancel()
        trackpadProbe = nil
        clearConfirmation()
        touchConfirmation.updateContact(present: false)
        touchBackend.stop()
    }

    private func watchForLostTouch() {
        guard touchTimeout == nil else { return }
        let timer = Timer(timeInterval: 0.45, target: self,
                          selector: #selector(checkTouch(_:)), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        touchTimeout = timer
    }

    @objc private func checkTouch(_ timer: Timer) {
        guard !touchBackend.hasRecentContact else { return }
        updateTrackpadSelection(nil, position: nil, touched: false)
    }

    private func prepareTrackpadPress() -> (() -> Void)? {
        guard modifierMonitor.optionDown, let contact = touchBackend.currentSelection, let overlay else { return nil }
        overlay.setSelection(contact.index, position: contact.position)
        touchConfirmation.updateContact(present: true)
        guard let action = overlay.selectedAction(), touchConfirmation.confirm() else { return nil }
        touchBackend.claimPhysicalPress()

        return { [weak self] in
            guard let self else { return }
            self.watchForLostTouch()
            action()
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            self.trackpadStatus = "Lift your finger to make another selection."
            self.updateStartupPanel()
        }
    }

    private func performTrackpadTap(index: Int, position: Float) {
        guard modifierMonitor.optionDown, let overlay else { return }
        overlay.setSelection(index, position: position)
        guard let action = overlay.selectedAction() else { return }
        action()
        overlay.finishTrackpadDrag()
        overlay.setSelection(nil, position: nil)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        trackpadStatus = "Trackpad tap handled."
        updateStartupPanel()
    }

    @objc private func requestAccessibility() { openPrivacySettings(.accessibility) }

    @objc private func requestInputMonitoring() { openPrivacySettings(.inputMonitoring) }

    @discardableResult
    private func openPrivacySettings(_ settings: PrivacySettings) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if let (previous, at) = lastSettingsLaunch, previous == settings, now - at < 0.75 {
            return true
        }
        startupPanel?.orderOut(nil)
        let opened = settings.open()
        if opened { lastSettingsLaunch = (settings, now) }
        settingsHint = opened ? settings.setupInstructions
            : "Open this page manually: " + settings.manualPath + " " + settings.setupInstructions
        if !opened { showStartupPanel() }
        return opened
    }

    @objc private func restartApplication() {
        guard !restarting else { return }
        restarting = true
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.allowsRunningApplicationSubstitution = false
        configuration.addsToRecentItems = false
        configuration.arguments = ["--show-status"]
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { [weak self] app, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if let app, app.processIdentifier != getpid() {
                    NSApp.terminate(nil)
                } else {
                    self.restarting = false
                    self.settingsHint = "ContextBar could not restart. Quit it and open the copy in Applications."
                    self.updateStartupPanel()
                }
            }
        }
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

    private func verifyInlineButtonDispatch() -> Bool {
        guard let layout = MenuBarGeometry.buttons(in: [CGRect(x: 0, y: 0, width: 110, height: 30)], count: 2),
              let slice = layout.slices.first else { return false }
        var performed: [String] = []
        let actions = [
            BarAction(id: "first", symbol: "1.circle", title: "First") {
                performed.append("first")
                return true
            },
            BarAction(id: "second", symbol: "contextbar.nonexistent.test.symbol", title: "Second") {
                performed.append("second")
                return false
            }
        ]
        let segment = StripSegmentView(slice: slice, logicalWidth: layout.logicalWidth,
                                       firstControl: 0, controls: actions, progress: nil)
        let window = NSPanel(contentRect: slice.frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.contentView = segment
        segment.appearance = NSAppearance(named: .darkAqua)
        segment.setSelection(1)
        segment.actionInvoked = { [weak self] in self?.perform($0) }
        let buttons = segment.subviews.compactMap { $0 as? NSButton }
        segment.layoutSubtreeIfNeeded()
        guard (0.1..<0.15).contains(StripPalette.surface.alphaComponent),
              StripPalette.hover.alphaComponent < 1,
              StripPalette.selected.alphaComponent < 1,
              StripPalette.pressed.alphaComponent < 1,
              buttons.count == 2, buttons.allSatisfy({ button in
            (button.image != nil || !button.title.isEmpty) &&
            button.contentTintColor == StripPalette.ink &&
            button.frame.midY == segment.bounds.midY &&
            segment.hitTest(NSPoint(x: button.frame.midX, y: button.frame.midY)) === button
        }) else { return false }
        let staticHelp = statusItem.button?.toolTip
        buttons[0].performClick(nil)
        guard statusItem.button?.toolTip == staticHelp, buttons[0].toolTip == "First",
              lastActionStatus == "Last action: First — accepted." else { return false }
        buttons[1].performClick(nil)
        return withExtendedLifetime(window) {
            performed == ["first", "second"] && buttons[1].toolTip == "Second"
                && statusItem.button?.toolTip == staticHelp && lastActionStatus == "Last action: Second — could not confirm."
        }
    }

    private func verifyExperimentalPreference() -> Bool {
        let original = UserDefaults.standard.object(forKey: experimentalProgressKey)
        guard !experimentalProgressEnabled, let menu = statusItem.menu,
              let preview = menu.items.first(where: { $0.action == #selector(toggleTimelinePreview(_:)) })
        else { return false }
        showSettings()
        guard let settingsWindow,
              let stack = settingsWindow.contentView?.subviews.first as? NSStackView,
              let checkbox = stack.arrangedSubviews.compactMap({ $0 as? NSButton }).first,
              checkbox.state == .off else { return false }
        defer {
            checkbox.state = .off
            toggleExperimentalProgress(checkbox)
            UserDefaults.standard.set(original, forKey: experimentalProgressKey)
            settingsWindow.close()
        }
        checkbox.performClick(nil)
        return experimentalProgressEnabled && overlay?.experimentalProgressEnabled == true && !preview.isHidden
    }

    private func screenshotDispatchFailure() -> String? {
        if let failure = ScreenshotShortcut.eventTestFailure() { return failure }
        guard let menu = statusItem.menu,
              let item = menu.items.first(where: { $0.title == "Screenshot" && $0.target === self }),
              item.action == #selector(invokeMenuAction(_:)),
              menuActions.indices.contains(item.tag), menuActions[item.tag].id == ScreenshotShortcut.actionID
        else { return "The Screenshot menu item was not wired to the shortcut." }

        // The runner resets Accessibility before launching the packaged app.
        guard !CGPreflightPostEventAccess() else { return nil }
        invokeMenuAction(item)
        return lastActionStatus.contains("Screenshot requires ContextBar") ? nil : lastActionStatus
    }

    private func runSmokeTest(markerPath: String) {
        showStartupPanel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard let window = self.startupPanel, window.isVisible,
                  NSApp.orderedWindows.first === window,
                  !NSApp.isActive || window.isKeyWindow,
                  window.level == .normal,
                  self.startupPanel?.styleMask.contains(.nonactivatingPanel) == false,
                  self.statusItem.button != nil,
                  self.statusItem.menu?.items.contains(where: { $0.action == #selector(self.showStartupPanel) }) == true,
                  self.statusItem.menu?.items.contains(where: { $0.action == #selector(self.revealApplication) && $0.target === self }) == true,
                  self.statusItem.menu?.items.contains(where: { $0.action == #selector(self.showSettings) }) == true,
                  self.statusItem.menu?.items.contains(where: { $0.action == #selector(self.checkForUpdates) }) == true,
                  self.statusItem.menu?.items.first(where: { $0.action == #selector(self.toggleTimelinePreview(_:)) })?.isHidden == true,
                  self.overlay?.experimentalProgressEnabled == false,
                  Bundle.main.bundleURL.pathExtension == "app",
                  FileManager.default.fileExists(atPath: Bundle.main.bundleURL.path),
                  self.overlay != nil
            else {
                let window = self.startupPanel
                let reason = "Status launch: visible=\(window?.isVisible == true), first=\(NSApp.orderedWindows.first === window), active=\(NSApp.isActive), key=\(window?.isKeyWindow == true)."
                try? Data(reason.utf8).write(to: URL(fileURLWithPath: markerPath + ".error"))
                exit(EXIT_FAILURE)
            }
            if let menu = self.statusItem.menu {
                self.menuWillOpen(menu)
                guard menu.items.contains(where: { $0.title == "Sound Settings" && $0.target === self }),
                      menu.items.contains(where: { $0.title == "Manage Pinned Apps" && $0.submenu != nil }),
                      menu.items.contains(where: { $0.title == "Control Strip"
                          && $0.submenu?.items.contains(where: { $0.title == "System Buttons" }) == true })
                else {
                    fputs("The status menu did not expose its usable fallback controls.\n", stderr)
                    exit(EXIT_FAILURE)
                }
            }
            self.overlay?.refreshNow()
            guard AXIsProcessTrusted() || self.overlay?.needsCompactFallback == false
                || self.overlay?.hasCompactControls == true else {
                try? Data("Could not create native compact menu bar controls.".utf8)
                    .write(to: URL(fileURLWithPath: markerPath + ".error"))
                exit(EXIT_FAILURE)
            }
            self.pressMonitor.disarm()
            let compactPassed = self.overlay?.verifyCompactButtonDispatch() == true
            let inlinePassed = self.verifyInlineButtonDispatch()
            let stableSplitPassed = self.overlay?.verifySplitPreservesControlsDuringRefresh() == true
            let chromiumPassed = BarActions.verifyChromiumCommandMatching()
            let priorityPassed = BarActions.verifyStripOrdering()
            let feedbackPassed = self.statusItem.button.map { LevelFeedback.verifyPresentation(attachedTo: $0) } == true
            let tooltipPassed = self.overlay?.verifyFeedbackLifecycle() == true
            let playbackPassed = self.overlay?.verifyPlaybackUpdatesInPlace() == true
            let screenshotFailure = self.screenshotDispatchFailure()
            let updatePassed = AppUpdates.verifyReleaseSelection() && AppUpdates.verifyCheckFrequency()
            let settingsPassed = self.verifyExperimentalPreference()
            let pressPassed = TrackpadPressMonitor.verifyPressDispatch()
            let videoPassed = self.overlay?.verifyVideoTimelineContinuity() == true
            guard compactPassed, inlinePassed, stableSplitPassed, chromiumPassed, priorityPassed, feedbackPassed, tooltipPassed, playbackPassed, screenshotFailure == nil, settingsPassed, updatePassed, pressPassed, videoPassed else {
                let reason = "Control actions: compact and selected trackpad=\(compactPassed), inline=\(inlinePassed), stable split=\(stableSplitPassed), Chromium commands=\(chromiumPassed), control priority=\(priorityPassed), level feedback=\(feedbackPassed), tooltip cleanup=\(tooltipPassed), playback swap=\(playbackPassed), Screenshot shortcut=\(screenshotFailure ?? "passed"), experimental settings=\(settingsPassed), update selection=\(updatePassed), press compatibility=\(pressPassed), video timeline=\(videoPassed)."
                try? Data(reason.utf8).write(to: URL(fileURLWithPath: markerPath + ".error"))
                exit(EXIT_FAILURE)
            }
            let previousCheck = self.lastPermissionCheck
            self.refresh()
            guard self.lastPermissionCheck != previousCheck,
                  self.startupPanel?.permissionStatusText.contains("Last checked:") == true
            else {
                fputs("Refresh did not update the permissions status.\n", stderr)
                exit(EXIT_FAILURE)
            }

            for action in [#selector(self.requestAccessibility), #selector(self.requestInputMonitoring)] {
                self.startupPanel?.makeKeyAndOrderFront(nil)
                guard NSApp.sendAction(action, to: self, from: nil), self.startupPanel?.isVisible == false else {
                    fputs("Settings navigation did not open or left the status window visible.\n", stderr)
                    exit(EXIT_FAILURE)
                }
            }
            do {
                try Data("ContextBar launched through Launch Services with a frontmost normal Status window\nInline controls retained dark glyphs and translucent backing in Dark Aqua and executed their actions; compact and trackpad actions executed\nSplit and compact buttons stayed visible during action and layout changes\nChromium commands matched actionable menu and editing contexts\nExperimental progress is off by default and media actions have contextual priority\nClick compatibility and split video timeline passed\nRefresh updated permission status\nBoth settings actions opened and hid the status panel\n".utf8)
                    .write(to: URL(fileURLWithPath: markerPath), options: .atomic)
                NSApp.terminate(nil)
            } catch {
                fputs("Cannot write launch smoke test result: \(error)\n", stderr)
                exit(EXIT_FAILURE)
            }
        }
    }
}

if CommandLine.arguments.count == 7, CommandLine.arguments[1] == "--install-contextbar-update",
   let pid = Int32(CommandLine.arguments[3]) {
    let destination = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    let relaunch = CommandLine.arguments[4] == "relaunch"
    let previousGrants = AppUpdates.PermissionMigration(accessibility: CommandLine.arguments[5] == "1",
                                                        inputMonitoring: CommandLine.arguments[6] == "1")
    let exitCode: Int32
    do {
        try AppUpdates.runInstaller(for: destination, waitingFor: pid, relaunch: relaunch, previousGrants: previousGrants)
        exitCode = EXIT_SUCCESS
    } catch {
        AppUpdates.recordInstallerError(error)
        if relaunch { _ = NSWorkspace.shared.open(destination) }
        exitCode = EXIT_FAILURE
    }
    AppUpdates.cleanInstaller(URL(fileURLWithPath: CommandLine.arguments[0]))
    exit(exitCode)
}

if CommandLine.arguments.dropFirst().first == BrowserMedia.origin {
    do {
        try BrowserMedia.runHost()
        exit(EXIT_SUCCESS)
    } catch {
        fputs("ContextBar media host: \(error)\n", stderr)
        exit(EXIT_FAILURE)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
