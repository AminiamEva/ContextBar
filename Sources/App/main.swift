import AppKit
import ApplicationServices

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var overlay: MenuBarOverlay?
    private let modifierMonitor = ModifierMonitor()
    private lazy var startupPanel = StartupPanel(target: self,
                                                 permissionAction: #selector(requestAccessibility),
                                                 refreshAction: #selector(refresh))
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
            let status = menu.addItem(withTitle: "运行状态…", action: #selector(showStartupPanel), keyEquivalent: "")
            status.target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "退出 ContextBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            statusItem.menu = menu

            overlay = MenuBarOverlay(anchor: button)
            modifierMonitor.optionDidChange = { [weak self, weak button] down in
                self?.overlay?.setOptionDown(down)
                button?.image = NSImage(systemSymbolName: down ? "option" : "slider.horizontal.3",
                                        accessibilityDescription: down ? "ContextBar Option 已激活" : "ContextBar")
                self?.updateStartupPanel()
            }
            modifierMonitor.refreshPermission()
            overlay?.statusDidChange = { [weak self] _ in
                guard let self, self.startupPanel.isVisible else { return }
                self.updateStartupPanel()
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
        updateStartupPanel()
        startupPanel.orderFrontRegardless()
        overlay?.invalidate()
    }

    private func updateStartupPanel() {
        let message = overlay?.statusMessage ?? "系统未能创建菜单栏状态项。请退出 ContextBar 后重新打开。"
        let modifier = modifierMonitor.optionDown ? "\nOption 已按下" : ""
        startupPanel.showStatus(message + modifier, canRequestPermission: overlay != nil && !AXIsProcessTrusted())
    }

    @objc private func requestAccessibility() {
        if !AXIsProcessTrusted() {
            let prompt = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(prompt)
        }
        overlay?.invalidate()
    }

    @objc private func refresh() {
        modifierMonitor.refreshPermission()
        overlay?.invalidate()
    }

    private func runSmokeTest(markerPath: String) {
        showStartupPanel()
        DispatchQueue.main.async {
            guard self.startupPanel.isVisible, self.statusItem.button != nil,
                  self.statusItem.menu?.items.first?.action == #selector(self.showStartupPanel),
                  self.overlay != nil
            else { exit(EXIT_FAILURE) }
            do {
                try Data("ContextBar launched through Launch Services\n".utf8)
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
