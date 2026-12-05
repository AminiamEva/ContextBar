import AppKit
import ApplicationServices

struct BarAction {
    let id: String
    let symbol: String
    let title: String
    var levelFeedback: SystemSlider? = nil
    let perform: () -> Bool

    func icon(size: CGFloat, weight: NSFont.Weight) -> NSImage? {
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            ?? NSImage(systemSymbolName: "circle", accessibilityDescription: title) else { return nil }
        return image.withSymbolConfiguration(.init(pointSize: size, weight: weight)) ?? image
    }
}

enum BarActions {
    static func system() -> [BarAction] {
        var actions: [BarAction] = []
        if AudioControls.canChangeVolume {
            actions += [
                BarAction(id: "volume-down", symbol: "speaker.wave.1", title: "Volume Down", levelFeedback: .volume) { AudioControls.adjust(by: -0.0625) },
                BarAction(id: "volume-up", symbol: "speaker.wave.3", title: "Volume Up", levelFeedback: .volume) { AudioControls.adjust(by: 0.0625) }
            ]
        }
        if BuiltInBrightness.level != nil {
            actions += [
                BarAction(id: "brightness-down", symbol: "sun.min", title: "Brightness Down", levelFeedback: .brightness) { BuiltInBrightness.adjust(by: -0.0625) },
                BarAction(id: "brightness-up", symbol: "sun.max", title: "Brightness Up", levelFeedback: .brightness) { BuiltInBrightness.adjust(by: 0.0625) }
            ]
        }
        if AudioControls.isMuted != nil {
            actions.append(BarAction(id: "mute", symbol: "speaker.slash", title: "Mute / Unmute", levelFeedback: .volume) {
                AudioControls.toggleMute()
            })
        }
        if let missionControl = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.exposelauncher") {
            actions.append(BarAction(id: "mission-control", symbol: "rectangle.on.rectangle",
                                     title: "Mission Control") { NSWorkspace.shared.open(missionControl) })
        }
        let screenshotTool = "/usr/sbin/screencapture"
        if FileManager.default.isExecutableFile(atPath: screenshotTool) {
            actions.append(BarAction(id: "screenshot", symbol: "screenshot", title: "Screenshot") {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: screenshotTool)
                process.arguments = ["-i", "-U", "-u"]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    return true
                } catch {
                    return false
                }
            })
        }
        actions.append(BarAction(id: "sound", symbol: "speaker.wave.2", title: "Sound Settings") {
            openSoundSettings()
        })
        return actions
    }

    private static let mediaAdjustmentIDs: Set<String> = [
        "volume-down", "volume-up", "brightness-down", "brightness-up"
    ]
    static let playbackID = "play-pause"
    private static let playbackCommandIDs: Set<String> = ["play", "pause", playbackID]
    private static let mediaTransportIDs = playbackCommandIDs.union(["previous-track", "next-track"])

    static func playbackAction(paused: Bool, perform: @escaping () -> Bool) -> BarAction {
        BarAction(id: playbackID, symbol: paused ? "play.fill" : "pause.fill",
                  title: paused ? "Play" : "Pause", perform: perform)
    }

    private static func browserPlayback(for application: NSRunningApplication) -> BarAction? {
        guard BrowserMedia.supports(application), let report = BrowserMedia.snapshot()?.report,
              report.supportsTransport == true else { return nil }
        let pid = application.processIdentifier
        return playbackAction(paused: report.paused) {
            guard canAct(on: pid) else { return false }
            return BrowserMedia.queuePlayback(token: report.token, paused: !report.paused)
        }
    }

    static func currentPlayback(for application: NSRunningApplication) -> BarAction? {
        if let browser = browserPlayback(for: application) { return browser }
        guard AXIsProcessTrusted(), application.processIdentifier != getpid() else { return nil }
        let pid = application.processIdentifier
        let chromium = application.bundleIdentifier.map(chromiumBrowsers.contains) ?? false
        let targets = discover(in: pid, chromium: chromium,
                               commands: commands.filter { playbackCommandIDs.contains($0.id) })
        return nativePlayback(in: targets, pid: pid, chromium: chromium)
    }

    private static func nativePlayback(in targets: [String: [Target]], pid: pid_t, chromium: Bool) -> BarAction? {
        let explicit = commands.filter { ($0.id == "play" || $0.id == "pause") && targets[$0.id]?.isEmpty == false }
        let toolbar = explicit.filter { targets[$0.id]?.contains(where: { $0.window != nil }) == true }
        let candidates = toolbar.isEmpty ? explicit : toolbar
        if candidates.count == 1, let command = candidates.first {
            return playbackAction(paused: command.id == "play") {
                execute(command, targets: targets, pid: pid, chromium: chromium)
            }
        }
        guard let command = commands.first(where: { $0.id == playbackID }),
              targets[playbackID]?.isEmpty == false else { return nil }
        return BarAction(id: playbackID, symbol: command.symbol, title: "Play / Pause") {
            execute(command, targets: targets, pid: pid, chromium: chromium)
        }
    }

    static func stripOrder(context: [BarAction], pinned: [BarAction], system: [BarAction],
                           media: Bool, systemOnly: Bool) -> [BarAction] {
        if systemOnly { return system }
        let utilities = system.filter { !mediaAdjustmentIDs.contains($0.id) && $0.id != "mute" }
        if !media { return context + pinned + utilities }

        let adjustments = system.filter { mediaAdjustmentIDs.contains($0.id) }
        let transport = context.filter { mediaTransportIDs.contains($0.id) }
        return transport.filter { $0.id == playbackID } + adjustments + transport.filter { $0.id != playbackID }
            + context.filter { !mediaTransportIDs.contains($0.id) } + pinned + utilities
    }

    static func verifyStripOrdering() -> Bool {
        func sample(_ id: String) -> BarAction {
            BarAction(id: id, symbol: "circle", title: id) { true }
        }
        let context = ["back", playbackID, "new-tab"].map(sample)
        let pinned = ["app-pinned"].map(sample)
        let system = ["volume-down", "volume-up", "brightness-down", "brightness-up", "mute",
                      "mission-control", "screenshot"].map(sample)
        let normal = stripOrder(context: context, pinned: pinned, system: system, media: false, systemOnly: false)
        let media = stripOrder(context: context, pinned: pinned, system: system, media: true, systemOnly: false)
        let manual = stripOrder(context: context, pinned: pinned, system: system, media: false, systemOnly: true)
        return normal.map(\.id) == ["back", playbackID, "new-tab", "app-pinned", "mission-control", "screenshot"]
            && media.prefix(5).map(\.id) == [playbackID, "volume-down", "volume-up", "brightness-down", "brightness-up"]
            && manual.map(\.id) == system.map(\.id)
            && playbackAction(paused: true, perform: { true }).symbol == "play.fill"
            && playbackAction(paused: false, perform: { true }).symbol == "pause.fill"
    }

    static func context(for application: NSRunningApplication?) -> [BarAction] {
        guard AXIsProcessTrusted(), let application, application.processIdentifier != getpid()
        else { return [] }

        let pid = application.processIdentifier
        let chromium = application.bundleIdentifier.map(chromiumBrowsers.contains) ?? false
        let targets = discover(in: pid, chromium: chromium)
        let playback = browserPlayback(for: application) ?? nativePlayback(in: targets, pid: pid, chromium: chromium)
        var actions = commands.compactMap { command -> BarAction? in
            guard let target = targets[command.id]?.first,
                  playback == nil || !playbackCommandIDs.contains(command.id) else { return nil }
            return BarAction(id: command.id, symbol: command.symbol, title: target.title) {
                execute(command, targets: targets, pid: pid, chromium: chromium)
            }
        }
        if let playback { actions.insert(playback, at: 0) }
        return actions
    }

    private static func execute(_ command: Command, targets: [String: [Target]], pid: pid_t, chromium: Bool) -> Bool {
        guard canAct(on: pid), !chromium || !command.editsText || editingContext(in: pid).allows(command)
        else { return false }

        var attempted: [AXUIElement] = []
        func press(_ candidate: Target) -> Bool? {
            guard canAct(on: pid), targetIsCurrent(candidate, command: command, pid: pid),
                  !attempted.contains(where: { CFEqual($0, candidate.element) })
            else { return nil }
            attempted.append(candidate.element)
            _ = AXUIElementSetMessagingTimeout(candidate.element, 0.25)
            switch AXUIElementPerformAction(candidate.element, kAXPressAction as CFString) {
            case .success: return true
            case .invalidUIElement, .actionUnsupported, .notImplemented: return nil
            default: return false
            }
        }

        for candidate in targets[command.id] ?? [] {
            if let result = press(candidate) { return result }
        }
        for candidate in discover(in: pid, chromium: chromium, commands: [command])[command.id] ?? [] {
            if let result = press(candidate) { return result }
        }
        return false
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

    private static let chromiumBrowsers: Set<String> = [
        "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev",
        "com.microsoft.edgemac.Canary", "com.google.Chrome", "com.google.Chrome.beta",
        "com.google.Chrome.dev", "com.google.Chrome.canary", "com.brave.Browser"
    ]

    private struct EditingContext {
        let editable: Bool
        let hasSelection: Bool

        func allows(_ command: Command) -> Bool {
            switch command.id {
            case "cut": return editable && hasSelection
            case "copy": return hasSelection
            default: return editable
            }
        }
    }

    private static func editingContext(in pid: pid_t) -> EditingContext {
        let root = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.05)
        guard let field = elementAttribute(root, kAXFocusedUIElementAttribute) else {
            return EditingContext(editable: false, hasSelection: false)
        }
        _ = AXUIElementSetMessagingTimeout(field, 0.05)
        let role = attribute(field, kAXRoleAttribute) as? String
        let editable = (attribute(field, "AXEditable") as? Bool)
            ?? (role == kAXTextFieldRole || role == kAXTextAreaRole)
        // Inspect the range without reading the selected text or clipboard.
        let selection = attribute(field, kAXSelectedTextRangeAttribute)
        var range = CFRange(location: 0, length: 0)
        if let selection, CFGetTypeID(selection) == AXValueGetTypeID() {
            let value = unsafeDowncast(selection, to: AXValue.self)
            if AXValueGetType(value) == .cfRange { _ = AXValueGetValue(value, .cfRange, &range) }
        }
        return EditingContext(editable: editable, hasSelection: range.length > 0)
    }

    private static func discover(in pid: pid_t, chromium: Bool, commands requestedCommands: [Command]? = nil) -> [String: [Target]] {
        let root = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.05)
        var scope = requestedCommands ?? commands
        if chromium, scope.contains(where: \.editsText) {
            let context = editingContext(in: pid)
            scope.removeAll { $0.editsText && !context.allows($0) }
        }
        guard !scope.isEmpty else { return [:] }
        var targets: [String: [Target]] = [:]

        func collect(_ item: AXUIElement, window: AXUIElement?, deadline: TimeInterval,
                     menuTitle: String? = nil, inspectSubmenu: Bool = true) {
            _ = AXUIElementSetMessagingTimeout(item, 0.04)
            let fromToolbar = window != nil
            let attributes = fromToolbar
                ? [kAXRoleAttribute, kAXEnabledAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
                : [kAXRoleAttribute, kAXEnabledAttribute, kAXTitleAttribute]
            var result: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(item, attributes as CFArray, [], &result) == .success,
                  let values = result as? [Any], values.count == attributes.count,
                  let role = values[0] as? String, role == (fromToolbar ? kAXButtonRole : kAXMenuItemRole),
                  (values[1] as? Bool) == true else { return }

            let labels = values.dropFirst(2).compactMap { $0 as? String }
            let hasExplicitTransport = labels.contains { title in
                scope.contains { ($0.id == "play" || $0.id == "pause") && $0.matches(normalized(title)) }
            }
            for title in labels {
                let label = normalized(title)
                guard let match = scope.first(where: {
                    (!fromToolbar || $0.canUseToolbar) && $0.matches(label)
                        && (!hasExplicitTransport || $0.id != playbackID)
                        && (!chromium || fromToolbar || $0.belongsToBrowserMenu(menuTitle))
                }), targets[match.id, default: []].count < 2 else { continue }
                if !fromToolbar, let submenu = children(of: item, limit: 1).first,
                   attribute(submenu, kAXRoleAttribute) as? String == kAXMenuRole {
                    if inspectSubmenu {
                        for child in children(of: submenu, limit: 16) {
                            guard ProcessInfo.processInfo.systemUptime < deadline else { break }
                            collect(child, window: nil, deadline: deadline, menuTitle: menuTitle, inspectSubmenu: false)
                        }
                    }
                    break
                }
                guard actions(of: item).contains(kAXPressAction) else { continue }
                targets[match.id, default: []].append(Target(element: item, title: title, window: window))
                break
            }
        }

        if scope.contains(where: \.canUseToolbar),
           let window = elementAttribute(root, kAXFocusedWindowAttribute) {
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

        let transport = scope.filter { playbackCommandIDs.contains($0.id) }
        if !transport.isEmpty, !transport.contains(where: { targets[$0.id]?.isEmpty == false }),
           MediaTimeline.isKnownPlayer(pid: pid),
           let window = elementAttribute(root, kAXFocusedWindowAttribute) {
            let deadline = ProcessInfo.processInfo.systemUptime + 0.045
            var pending = children(of: window, limit: 24)
            var index = 0
            let originalScope = scope
            scope = transport
            while index < pending.count, index < 60, ProcessInfo.processInfo.systemUptime < deadline {
                let item = pending[index]
                index += 1
                _ = AXUIElementSetMessagingTimeout(item, 0.025)
                switch attribute(item, kAXRoleAttribute) as? String {
                case kAXButtonRole:
                    collect(item, window: window, deadline: deadline)
                case kAXGroupRole, kAXScrollAreaRole, kAXSplitGroupRole, "AXWebArea", "AXVideo", "AXAudio", "AXMediaPlayer":
                    pending.append(contentsOf: children(of: item, limit: 16))
                default:
                    break
                }
            }
            scope = originalScope
        }

        guard let menuBar = elementAttribute(root, kAXMenuBarAttribute) else { return targets }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.095
        for barItem in children(of: menuBar, limit: 24) {
            guard ProcessInfo.processInfo.systemUptime < deadline else { break }
            let menuTitle = chromium ? (attribute(barItem, kAXTitleAttribute) as? String).map(normalized) : nil
            if chromium, !scope.contains(where: { $0.belongsToBrowserMenu(menuTitle) }) { continue }
            for menu in children(of: barItem, limit: 2) {
                for item in children(of: menu, limit: 48) {
                    guard ProcessInfo.processInfo.systemUptime < deadline else { return targets }
                    collect(item, window: nil, deadline: deadline, menuTitle: menuTitle)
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

        var editsText: Bool {
            ["undo", "redo", "cut", "copy", "paste"].contains(id)
        }

        func belongsToBrowserMenu(_ title: String?) -> Bool {
            guard let title else { return false }
            if editsText || id == "find" || id == "select-all" { return ["edit", "编辑", "編輯"].contains(title) }
            switch id {
            case "back", "forward": return ["history", "历史记录", "記錄", "历史", "歷史記錄"].contains(title)
            case "reload", "stop-loading": return ["view", "显示", "显示方式", "查看", "顯示方式"].contains(title)
            case "new-tab", "close-tab", "duplicate-tab", "reopen-tab":
                return ["file", "tab", "window", "history", "文件", "檔案", "标签页", "分頁", "窗口", "視窗"].contains(title)
            default: return false
            }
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
        Command(id: "reload", symbol: "arrow.clockwise", names: ["reload", "reload page", "reload this page", "refresh", "refresh page", "refresh this page", "刷新", "重新载入", "重新载入页面"]),
        Command(id: "stop-loading", symbol: "xmark", names: ["stop loading", "stop loading this page", "停止载入"]),
        Command(id: "play", symbol: "play", names: ["play", "resume", "resume playback", "play (k)", "播放", "继续播放", "繼續播放"]),
        Command(id: "pause", symbol: "pause", names: ["pause", "pause playback", "pause track", "pause (k)", "暂停", "暫停", "暂停播放", "暫停播放"]),
        Command(id: "play-pause", symbol: "playpause", names: ["play/pause", "play / pause", "play or pause", "播放/暂停", "播放／暫停"]),
        Command(id: "next-track", symbol: "forward.end", names: ["next track", "next song", "skip to next track", "下一首"]),
        Command(id: "previous-track", symbol: "backward.end", names: ["previous track", "previous song", "skip to previous track", "上一首"]),
        Command(id: "new-tab", symbol: "plus.square.on.square", names: ["new tab", "open a new tab", "新建标签页", "新建标签"]),
        Command(id: "close-tab", symbol: "rectangle.badge.xmark", names: ["close tab", "关闭标签页"]),
        Command(id: "duplicate-tab", symbol: "rectangle.on.rectangle", names: ["duplicate tab", "复制标签页", "複製分頁"]),
        Command(id: "reopen-tab", symbol: "arrow.counterclockwise", names: ["reopen closed tab", "reopen last closed tab", "重新打开关闭的标签页"]),
        Command(id: "finder-window", symbol: "macwindow.badge.plus", names: ["new finder window", "新建 Finder 窗口".lowercased()]),
        Command(id: "get-info", symbol: "info.circle", names: ["get info", "显示简介", "顯示簡介"]),
        Command(id: "view-options", symbol: "list.bullet", names: ["show view options", "显示查看选项", "顯示顯示方式選項"]),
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

    static func verifyChromiumCommandMatching() -> Bool {
        guard let back = commands.first(where: { $0.id == "back" }),
              let reload = commands.first(where: { $0.id == "reload" }),
              let cut = commands.first(where: { $0.id == "cut" }),
              let undo = commands.first(where: { $0.id == "undo" }) else { return false }
        return back.belongsToBrowserMenu("history") && !back.belongsToBrowserMenu("favourites")
            && reload.matches(normalized("Refresh (⌘R)"))
            && reload.matches(normalized("Reload This Page\t⌘R"))
            && !reload.matches(normalized("Refresh Favorites"))
            && !EditingContext(editable: false, hasSelection: false).allows(undo)
            && !EditingContext(editable: true, hasSelection: false).allows(cut)
            && EditingContext(editable: true, hasSelection: true).allows(cut)
    }

    private static func normalized(_ title: String) -> String {
        let label = title.split(separator: "\t", maxSplits: 1).first.map(String.init) ?? title
        let withoutShortcut = label.contains("(")
            ? label.replacingOccurrences(of: #"\s*\([^()]*(?:⌘|⌥|⌃|⇧)[^()]*\)$"#, with: "", options: .regularExpression)
            : label
        return withoutShortcut.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".…")))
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
