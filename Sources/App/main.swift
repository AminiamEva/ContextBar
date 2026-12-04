import AppKit
import ApplicationServices

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var overlay: MenuBarOverlay?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let button = statusItem.button else {
            if CommandLine.arguments.contains("--smoke-test") {
                exit(EXIT_FAILURE)
            }
            return
        }

        button.image = NSImage(
            systemSymbolName: "slider.horizontal.3",
            accessibilityDescription: "ContextBar"
        )
        button.toolTip = "ContextBar"

        let menu = NSMenu()
        menu.delegate = self
        let refreshItem = menu.addItem(withTitle: "Refresh ContextBar", action: #selector(refresh), keyEquivalent: "")
        refreshItem.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit ContextBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu

        overlay = MenuBarOverlay(anchor: button)
        if CommandLine.arguments.contains("--smoke-test") {
            exit(button.image != nil && statusItem.menu === menu && overlay != nil ? EXIT_SUCCESS : EXIT_FAILURE)
        }
    }

    @objc private func refresh() {
        if !AXIsProcessTrusted() {
            let prompt = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(prompt)
        }
        overlay?.invalidate()
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        menu.items.first?.title = AXIsProcessTrusted() ? "Refresh ContextBar" : "Allow Accessibility…"
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
