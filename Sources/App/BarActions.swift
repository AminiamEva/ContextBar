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
        if AudioControls.isMuted != nil {
            actions.append(BarAction(id: "mute", symbol: "speaker.slash", title: "Mute / Unmute") {
                AudioControls.toggleMute()
            })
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
        let targets = discover(in: pid)
        return commands.compactMap { command in
            guard let target = targets[command.id]?.first else { return nil }
            return BarAction(id: command.id, symbol: command.symbol, title: target.title) {
                guard canAct(on: pid) else { return false }
                if targetIsCurrent(target, command: command, pid: pid) {
                    switch AXUIElementPerformAction(target.element, kAXPressAction as CFString) {
                    case .success: return true
                    case .invalidUIElement, .actionUnsupported: break
                    default: return false
                    }
                }
                for candidate in discover(in: pid, only: command)[command.id] ?? [] {
                    guard canAct(on: pid) else { return false }
                    switch AXUIElementPerformAction(candidate.element, kAXPressAction as CFString) {
                    case .success: return true
                    case .invalidUIElement, .actionUnsupported: continue
                    default: return false
                    }
                }
                return false
            }
        }
    }

    private struct Target {
        let element: AXUIElement
        let title: String
        let window: AXUIElement?
    }

    private static func targetIsCurrent(_ target: Target, command: Command, pid: pid_t) -> Bool {
        guard (attribute(target.element, kAXEnabledAttribute) as? Bool) == true else { return false }
        if let window = target.window {
            let root = AXUIElementCreateApplication(pid)
            _ = AXUIElementSetMessagingTimeout(root, 0.05)
            guard let focused = elementAttribute(root, kAXFocusedWindowAttribute), CFEqual(window, focused)
            else { return false }
        }
        let fields = target.window == nil ? [kAXTitleAttribute]
            : [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
        return fields.contains { field in
            guard let title = attribute(target.element, field) as? String else { return false }
            return command.matches(normalized(title))
        }
    }

    private static func discover(in pid: pid_t, only command: Command? = nil) -> [String: [Target]] {
        let root = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.05)
        let scope = command.map { [$0] } ?? commands
        var targets: [String: [Target]] = [:]

        func collect(_ item: AXUIElement, window: AXUIElement?, deadline: TimeInterval, mayOpenSubmenu: Bool = true) {
            let fromToolbar = window != nil
            let attributes = fromToolbar
                ? [kAXRoleAttribute, kAXEnabledAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
                : [kAXRoleAttribute, kAXEnabledAttribute, kAXTitleAttribute]
            var result: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(item, attributes as CFArray, [], &result) == .success,
                  let values = result as? [Any], values.count == attributes.count,
                  let role = values[0] as? String, role == (fromToolbar ? kAXButtonRole : kAXMenuItemRole),
                  (values[1] as? Bool) == true else { return }

            for title in values.dropFirst(2).compactMap({ $0 as? String }) {
                guard let match = scope.first(where: {
                    (!fromToolbar || $0.canUseToolbar) && $0.matches(normalized(title))
                }), targets[match.id, default: []].count < 2 else { continue }
                if !fromToolbar, let submenu = children(of: item, limit: 1).first,
                   attribute(submenu, kAXRoleAttribute) as? String == kAXMenuRole {
                    if mayOpenSubmenu {
                        for child in children(of: submenu, limit: 16) {
                            guard ProcessInfo.processInfo.systemUptime < deadline else { break }
                            collect(child, window: nil, deadline: deadline, mayOpenSubmenu: false)
                        }
                    }
                    break
                }
                guard actions(of: item).contains(kAXPressAction) else { continue }
                targets[match.id, default: []].append(Target(element: item, title: title, window: window))
                break
            }
        }

        if scope.contains(where: \.canUseToolbar), let window = elementAttribute(root, kAXFocusedWindowAttribute) {
            let deadline = ProcessInfo.processInfo.systemUptime + 0.045
            var toolbars: [AXUIElement]
            if let toolbar = elementAttribute(window, "AXToolbar") {
                toolbars = [toolbar]
            } else {
                toolbars = children(of: window, limit: 24).filter {
                    ProcessInfo.processInfo.systemUptime < deadline
                        && (attribute($0, kAXRoleAttribute) as? String) == kAXToolbarRole
                }
            }
            var pending = toolbars.flatMap { children(of: $0, limit: 24) }
            var index = 0
            while index < pending.count, index < 48, ProcessInfo.processInfo.systemUptime < deadline {
                let item = pending[index]
                index += 1
                collect(item, window: window, deadline: deadline)
                if let role = attribute(item, kAXRoleAttribute) as? String,
                   role == kAXGroupRole || role == kAXToolbarRole, pending.count < 48 {
                    pending.append(contentsOf: children(of: item, limit: min(12, 48 - pending.count)))
                }
            }
        }

        guard let menuBar = elementAttribute(root, kAXMenuBarAttribute) else { return targets }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.095
        for barItem in children(of: menuBar, limit: 24) {
            guard ProcessInfo.processInfo.systemUptime < deadline else { break }
            for menu in children(of: barItem, limit: 2) {
                for item in children(of: menu, limit: 48) {
                    guard ProcessInfo.processInfo.systemUptime < deadline else { return targets }
                    collect(item, window: nil, deadline: deadline)
                }
            }
        }
        return targets
    }

    static func canAct(on pid: pid_t) -> Bool {
        guard AXIsProcessTrusted(), let frontmost = NSWorkspace.shared.frontmostApplication
        else { return false }
        return frontmost.processIdentifier == pid || frontmost.processIdentifier == getpid()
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
                guard canAct(on: pid) else { return false }
                return AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
            }
        }
    }

    private struct Command {
        let id: String
        let symbol: String
        let names: Set<String>

        var canUseToolbar: Bool {
            ["back", "forward", "reload", "stop-loading", "new-tab", "play", "pause",
             "play-pause", "next-track", "previous-track"].contains(id)
        }

        func matches(_ title: String) -> Bool {
            if names.contains(title) { return true }
            guard ["undo", "redo", "quick-look"].contains(id) else { return false }
            return names.contains { title.hasPrefix($0 + " ") }
        }
    }

    private static let commands = [
        Command(id: "back", symbol: "chevron.left", names: ["back", "go back", "go to previous page", "go to the previous page", "后退", "返回"]),
        Command(id: "forward", symbol: "chevron.right", names: ["forward", "go forward", "go to next page", "go to the next page", "前进"]),
        Command(id: "reload", symbol: "arrow.clockwise", names: ["reload", "reload page", "reload this page", "refresh page", "重新载入", "重新载入页面"]),
        Command(id: "stop-loading", symbol: "xmark", names: ["stop loading", "stop loading this page", "停止载入"]),
        Command(id: "play", symbol: "play", names: ["play", "播放"]),
        Command(id: "pause", symbol: "pause", names: ["pause", "暂停"]),
        Command(id: "play-pause", symbol: "playpause", names: ["play/pause", "play / pause", "播放/暂停"]),
        Command(id: "next-track", symbol: "forward.end", names: ["next track", "next song", "skip to next track", "下一首"]),
        Command(id: "previous-track", symbol: "backward.end", names: ["previous track", "previous song", "skip to previous track", "上一首"]),
        Command(id: "new-tab", symbol: "plus.square.on.square", names: ["new tab", "open a new tab", "新建标签页", "新建标签"]),
        Command(id: "close-tab", symbol: "rectangle.badge.xmark", names: ["close tab", "关闭标签页"]),
        Command(id: "quick-look", symbol: "eye", names: ["quick look", "快速查看", "快速查看项目"]),
        Command(id: "new-folder", symbol: "folder.badge.plus", names: ["new folder", "新建文件夹"]),
        Command(id: "undo", symbol: "arrow.uturn.backward", names: ["undo", "撤销", "复原"]),
        Command(id: "redo", symbol: "arrow.uturn.forward", names: ["redo", "重做"]),
        Command(id: "cut", symbol: "scissors", names: ["cut", "剪切", "剪下"]),
        Command(id: "copy", symbol: "document.on.document", names: ["copy", "拷贝", "复制"]),
        Command(id: "paste", symbol: "document.on.clipboard", names: ["paste", "粘贴"]),
        Command(id: "find", symbol: "magnifyingglass", names: ["find", "find in page", "find on page", "查找", "搜索"]),
        Command(id: "select-all", symbol: "selection.pin.in.out", names: ["select all", "全选"])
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

    private static func elementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    static func openApplication(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        return NSWorkspace.shared.open(url)
    }

    private static func openSoundSettings() -> Bool {
        guard let settings = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")
        else { return false }
        return NSWorkspace.shared.open(settings)
    }
}
