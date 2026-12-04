import AppKit
import ApplicationServices

struct BarAction {
    let id: String
    let symbol: String
    let title: String
    let perform: () -> Bool
}

enum BarActions {
    static func system() -> [BarAction] {
        var actions: [BarAction] = []
        if AudioControls.canChangeVolume {
            actions += [
                BarAction(id: "volume-down", symbol: "speaker.wave.1", title: "Volume Down") { AudioControls.adjust(by: -0.0625) },
                BarAction(id: "volume-up", symbol: "speaker.wave.3", title: "Volume Up") { AudioControls.adjust(by: 0.0625) }
            ]
        }
        if BuiltInBrightness.level != nil {
            actions += [
                BarAction(id: "brightness-down", symbol: "sun.min", title: "Brightness Down") { BuiltInBrightness.adjust(by: -0.0625) },
                BarAction(id: "brightness-up", symbol: "sun.max", title: "Brightness Up") { BuiltInBrightness.adjust(by: 0.0625) }
            ]
        }
        if let muted = AudioControls.isMuted {
            actions.append(BarAction(id: "mute", symbol: muted ? "speaker.wave.2" : "speaker.slash",
                                     title: muted ? "Unmute" : "Mute") { AudioControls.toggleMute() })
        }
        if let missionControl = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.exposelauncher") {
            actions.append(BarAction(id: "mission-control", symbol: "rectangle.on.rectangle",
                                     title: "Mission Control") { NSWorkspace.shared.open(missionControl) })
        }
        if let screenshot = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.screencaptureui") {
            actions.append(BarAction(id: "screenshot", symbol: "screenshot",
                                     title: "Screenshot") { openApplication(screenshot) })
        }
        actions.append(BarAction(id: "sound", symbol: "speaker.wave.2", title: "Sound Settings") {
            openSoundSettings()
        })
        return actions
    }

    static func context(for application: NSRunningApplication?) -> [BarAction] {
        guard AXIsProcessTrusted(), let application, application.processIdentifier != getpid()
        else { return [] }

        let pid = application.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.04)
        guard let rawMenu = attribute(root, kAXMenuBarAttribute),
              CFGetTypeID(rawMenu) == AXUIElementGetTypeID() else { return [] }
        let menuBar = unsafeDowncast(rawMenu, to: AXUIElement.self)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.075
        var found: [String: BarAction] = [:]

        for barItem in children(of: menuBar, limit: 24) {
            guard ProcessInfo.processInfo.systemUptime < deadline, found.count < 5 else { break }
            let menus = children(of: barItem, limit: 2)
            for menu in menus {
                for item in children(of: menu, limit: 32) {
                    guard ProcessInfo.processInfo.systemUptime < deadline else { break }
                    guard let title = attribute(item, kAXTitleAttribute) as? String,
                          let command = commands.first(where: { $0.matches(normalized(title)) }),
                          found[command.id] == nil,
                          (attribute(item, kAXEnabledAttribute) as? Bool) == true,
                          actions(of: item).contains(kAXPressAction)
                    else { continue }
                    found[command.id] = BarAction(id: command.id, symbol: command.symbol, title: title) {
                        guard AXIsProcessTrusted(), let frontmost = NSWorkspace.shared.frontmostApplication,
                              frontmost.processIdentifier == pid || frontmost.processIdentifier == getpid(),
                              (attribute(item, kAXEnabledAttribute) as? Bool) == true
                        else { return false }
                        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
                    }
                }
            }
        }

        return commands.compactMap { found[$0.id] }.prefix(4).map { $0 }
    }

    static func windows(for application: NSRunningApplication?) -> [BarAction] {
        guard AXIsProcessTrusted(), let application, application.processIdentifier != getpid()
        else { return [] }
        let pid = application.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.04)
        var out: CFArray?
        guard AXUIElementCopyAttributeValues(root, kAXWindowsAttribute as CFString, 0, 12, &out) == .success,
              let windows = out as? [AXUIElement] else { return [] }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.05
        return windows.enumerated().compactMap { index, window in
            guard ProcessInfo.processInfo.systemUptime < deadline,
                  let title = attribute(window, kAXTitleAttribute) as? String, !title.isEmpty,
                  actions(of: window).contains(kAXRaiseAction) else { return nil }
            return BarAction(id: "window-\(index)", symbol: "macwindow", title: title) {
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
                else { return false }
                return AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
            }
        }
    }

    private struct Command {
        let id: String
        let symbol: String
        let names: Set<String>

        func matches(_ title: String) -> Bool {
            if names.contains(title) { return true }
            guard ["undo", "redo", "quick-look"].contains(id) else { return false }
            return names.contains { title.hasPrefix($0 + " ") }
        }
    }

    private static let commands = [
        Command(id: "back", symbol: "chevron.left", names: ["back", "go back", "后退", "返回"]),
        Command(id: "forward", symbol: "chevron.right", names: ["forward", "go forward", "前进"]),
        Command(id: "reload", symbol: "arrow.clockwise", names: ["reload", "reload page", "重新载入", "重新载入页面"]),
        Command(id: "play", symbol: "play", names: ["play", "播放"]),
        Command(id: "pause", symbol: "pause", names: ["pause", "暂停"]),
        Command(id: "next-track", symbol: "forward.end", names: ["next track", "next song", "下一首"]),
        Command(id: "previous-track", symbol: "backward.end", names: ["previous track", "previous song", "上一首"]),
        Command(id: "new-tab", symbol: "plus.square.on.square", names: ["new tab", "新建标签页", "新建标签"]),
        Command(id: "quick-look", symbol: "eye", names: ["quick look", "快速查看", "快速查看项目"]),
        Command(id: "new-folder", symbol: "folder.badge.plus", names: ["new folder", "新建文件夹"]),
        Command(id: "undo", symbol: "arrow.uturn.backward", names: ["undo", "撤销", "复原"]),
        Command(id: "redo", symbol: "arrow.uturn.forward", names: ["redo", "重做"]),
        Command(id: "copy", symbol: "document.on.document", names: ["copy", "拷贝", "复制"]),
        Command(id: "paste", symbol: "document.on.clipboard", names: ["paste", "粘贴"]),
        Command(id: "find", symbol: "magnifyingglass", names: ["find", "查找", "搜索"])
    ]

    private static func normalized(_ title: String) -> String {
        title.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".…")))
            .lowercased()
    }

    private static func children(of element: AXUIElement, limit: Int) -> [AXUIElement] {
        var children: CFArray?
        guard AXUIElementCopyAttributeValues(element, kAXChildrenAttribute as CFString, 0, limit, &children) == .success
        else { return [] }
        return children as? [AXUIElement] ?? []
    }

    private static func actions(of element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return names as? [String] ?? []
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    static func openApplication(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        return true
    }

    private static func openSoundSettings() -> Bool {
        guard let settings = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")
        else { return false }
        return NSWorkspace.shared.open(settings)
    }
}
