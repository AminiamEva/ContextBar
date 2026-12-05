import AppKit
import CoreGraphics
import ApplicationServices

final class MediaTimeline {
    private let element: AXUIElement
    private let pid: pid_t
    private let window: AXUIElement
    private var progressTimer: Timer?
    private var observer: AXObserver?
    private var progressNotificationPending = false
    var didChange: (() -> Void)?

    private static let players: Set<String> = [
        "com.apple.QuickTimePlayerX", "com.apple.Safari", "com.google.Chrome",
        "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev",
        "com.microsoft.edgemac.Canary", "com.google.Chrome.beta", "com.google.Chrome.dev",
        "com.brave.Browser", "org.mozilla.firefox", "org.videolan.vlc", "com.colliderli.iina"
    ]

    static func find(in application: NSRunningApplication) -> MediaTimeline? {
        guard let bundle = application.bundleIdentifier, players.contains(bundle) else { return nil }
        let pid = application.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.04)
        guard let window = elementAttribute(root, kAXFocusedWindowAttribute) else { return nil }

        let deadline = ProcessInfo.processInfo.systemUptime + 0.075
        var queue = [window]
        var pageQueue: [AXUIElement] = []
        var inspected = 0
        let skippedRoles: Set<String> = [
            kAXToolbarRole, kAXMenuBarRole, kAXMenuRole, kAXMenuItemRole, kAXScrollBarRole,
            kAXButtonRole, kAXStaticTextRole, kAXTextFieldRole, kAXLinkRole, kAXImageRole
        ]
        while inspected < 120, ProcessInfo.processInfo.systemUptime < deadline,
              !pageQueue.isEmpty || !queue.isEmpty {
            let inPage = !pageQueue.isEmpty
            let item = inPage ? pageQueue.removeFirst() : queue.removeFirst()
            inspected += 1
            _ = AXUIElementSetMessagingTimeout(item, 0.025)
            guard let role = attribute(item, kAXRoleAttribute) as? String else { continue }
            if role == kAXSliderRole {
                if isPlaybackSlider(item), let timeline = MediaTimeline(element: item, pid: pid, window: window) {
                    return timeline
                }
                continue
            }
            guard !skippedRoles.contains(role) else { continue }
            var children: CFArray?
            guard AXUIElementCopyAttributeValues(item, kAXChildrenAttribute as CFString,
                                                  0, 24, &children) == .success,
                  let children = children as? [AXUIElement] else { continue }
            if inPage || role == "AXWebArea" {
                pageQueue.append(contentsOf: children)
            } else {
                queue.append(contentsOf: children)
            }
        }
        return nil
    }

    private static func isPlaybackSlider(_ element: AXUIElement) -> Bool {
        guard (attribute(element, "AXHidden") as? Bool) != true,
              (attribute(element, kAXEnabledAttribute) as? Bool) != false else { return false }
        let fields = [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute, kAXHelpAttribute]
        return fields.contains { field in
            guard let name = attribute(element, field) as? String else { return false }
            return isPlaybackLabel(name)
        }
    }

    static func isPlaybackLabel(_ name: String) -> Bool {
        let label = name.lowercased().replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let controls = ["seek", "scrub", "playback position", "playback progress", "playback time", "video progress",
                        "media progress", "time slider", "elapsed time", "播放进度", "播放位置", "時間軸", "时间轴",
                        "播放進度", "视频进度", "影片進度"]
        return controls.contains { label.contains($0) }
            || label == "timeline" || label == "playhead"
    }

    private init?(element: AXUIElement, pid: pid_t, window: AXUIElement) {
        var writable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &writable) == .success,
              writable.boolValue, Self.readPosition(element) != nil else { return nil }
        self.element = element
        self.pid = pid
        self.window = window

        var observer: AXObserver?
        if AXObserverCreate(pid, timelineObserverCallback, &observer) == .success, let observer,
           AXObserverAddNotification(observer, element, kAXValueChangedNotification as CFString,
                                     Unmanaged.passUnretained(self).toOpaque()) == .success {
            self.observer = observer
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.didChange?() }
        progressTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    deinit {
        progressTimer?.invalidate()
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }

    func matches(_ other: MediaTimeline) -> Bool {
        pid == other.pid && CFEqual(element, other.element)
    }

    var progress: CGFloat? {
        guard let position = Self.readPosition(element) else { return nil }
        return CGFloat(min(1, max(0, (position.value - position.lower) / (position.upper - position.lower))))
    }

    func seek(to fraction: CGFloat) -> Bool {
        guard BarActions.canAct(on: pid), fraction.isFinite, (0...1).contains(fraction) else { return false }
        let root = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.05)
        guard let focusedWindow = Self.elementAttribute(root, kAXFocusedWindowAttribute), CFEqual(window, focusedWindow),
              (Self.attribute(element, "AXHidden") as? Bool) != true,
              let position = Self.readPosition(element) else { return false }
        let value = NSNumber(value: position.lower + Double(fraction) * (position.upper - position.lower))
        return AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, value) == .success
    }

    fileprivate func scheduleProgressUpdate() {
        guard !progressNotificationPending else { return }
        progressNotificationPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.125) { [weak self] in
            guard let self else { return }
            self.progressNotificationPending = false
            self.didChange?()
        }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    private static func elementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private static func readPosition(_ element: AXUIElement) -> (lower: Double, upper: Double, value: Double)? {
        var rawValues: CFArray?
        let names = [kAXMinValueAttribute, kAXMaxValueAttribute, kAXValueAttribute] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(element, names, [], &rawValues) == .success,
              let values = rawValues as? [Any], values.count == 3 else { return nil }
        func number(_ raw: Any) -> Double? {
            let value = (raw as? NSNumber)?.doubleValue ?? (raw as? String).flatMap(Double.init)
            guard let value, value.isFinite else { return nil }
            return value
        }
        guard let lower = number(values[0]), let upper = number(values[1]), let value = number(values[2]),
              upper > lower, value >= lower, value <= upper else { return nil }
        return (lower, upper, value)
    }
}

private let timelineObserverCallback: AXObserverCallback = { _, _, _, context in
    guard let context else { return }
    Unmanaged<MediaTimeline>.fromOpaque(context).takeUnretainedValue().scheduleProgressUpdate()
}
