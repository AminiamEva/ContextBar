import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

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
        menu.addItem(withTitle: "Quit ContextBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu

        if CommandLine.arguments.contains("--smoke-test") {
            exit(button.image != nil && statusItem.menu === menu ? EXIT_SUCCESS : EXIT_FAILURE)
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
