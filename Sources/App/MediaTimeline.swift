import AppKit
import CoreGraphics
import ApplicationServices

final class MediaTimeline {
    private let element: AXUIElement
    private let pid: pid_t
    private let lower: Double
    private let upper: Double
    private var observer: AXObserver?
    private var progressNotificationPending = false
    var didChange: (() -> Void)?

    private static let players: Set<String> = [
        "com.apple.QuickTimePlayerX", "com.apple.Safari", "com.google.Chrome",
        "com.microsoft.edgemac", "org.mozilla.firefox", "org.videolan.vlc"
    ]

    static func find(in application: NSRunningApplication) -> MediaTimeline? {
        guard let bundle = application.bundleIdentifier, players.contains(bundle) else { return nil }
        let root = AXUIElementCreateApplication(application.processIdentifier)
        _ = AXUIElementSetMessagingTimeout(root, 0.04)
        guard let rawWindow = attribute(root, kAXFocusedWindowAttribute),
              CFGetTypeID(rawWindow) == AXUIElementGetTypeID()
        else { return nil }
        let window = unsafeDowncast(rawWindow, to: AXUIElement.self)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.055
        var queue = [window]
        var index = 0
        while index < queue.count, index < 80, ProcessInfo.processInfo.systemUptime < deadline {
            let item = queue[index]
            index += 1
            if attribute(item, kAXRoleAttribute) as? String == kAXSliderRole,
               isPlaybackSlider(item),
               let timeline = MediaTimeline(element: item, pid: application.processIdentifier) {
                return timeline
            }
            guard queue.count < 80 else { continue }
            var children: CFArray?
            if AXUIElementCopyAttributeValues(item, kAXChildrenAttribute as CFString,
                                              0, min(20, 80 - queue.count), &children) == .success,
               let children = children as? [AXUIElement] {
                queue.append(contentsOf: children)
            }
        }
        return nil
    }

    private static func isPlaybackSlider(_ element: AXUIElement) -> Bool {
        let fields = [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute, kAXHelpAttribute]
        let terms = ["playback position", "playback progress", "video progress", "scrub",
                     "seek", "timeline", "播放进度", "播放位置", "时间轴"]
        return fields.contains { field in
            guard let name = attribute(element, field) as? String else { return false }
            return terms.contains { name.localizedCaseInsensitiveContains($0) }
        }
    }

    private init?(element: AXUIElement, pid: pid_t) {
        var writable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &writable) == .success,
              writable.boolValue,
              let lower = Self.number(element, kAXMinValueAttribute),
              let upper = Self.number(element, kAXMaxValueAttribute),
              Self.number(element, kAXValueAttribute) != nil,
              upper > lower
        else { return nil }
        self.element = element
        self.pid = pid
        self.lower = lower
        self.upper = upper

        var observer: AXObserver?
        if AXObserverCreate(pid, timelineObserverCallback, &observer) == .success, let observer,
           AXObserverAddNotification(observer, element, kAXValueChangedNotification as CFString,
                                     Unmanaged.passUnretained(self).toOpaque()) == .success {
            self.observer = observer
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }

    deinit {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }

    var progress: CGFloat? {
        guard let value = Self.number(element, kAXValueAttribute) else { return nil }
        return CGFloat(min(1, max(0, (value - lower) / (upper - lower))))
    }

    func seek(to fraction: CGFloat) -> Bool {
        guard AXIsProcessTrusted(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              fraction.isFinite, (0...1).contains(fraction)
        else { return false }
        let value = NSNumber(value: lower + Double(fraction) * (upper - lower))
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

    private static func number(_ element: AXUIElement, _ name: String) -> Double? {
        guard let value = (attribute(element, name) as? NSNumber)?.doubleValue, value.isFinite
        else { return nil }
        return value
    }
}

private let timelineObserverCallback: AXObserverCallback = { _, _, _, context in
    guard let context else { return }
    Unmanaged<MediaTimeline>.fromOpaque(context).takeUnretainedValue().scheduleProgressUpdate()
}
