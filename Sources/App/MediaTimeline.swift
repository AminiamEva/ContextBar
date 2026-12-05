import AppKit
import CoreGraphics
import ApplicationServices

final class MediaTimeline: PlaybackTimeline {
    private let element: AXUIElement
    private let pid: pid_t
    private let window: AXUIElement
    private let backgroundAudio: Bool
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

    private static let audioPlayers: Set<String> = [
        "com.apple.Music", "com.apple.podcasts", "com.spotify.client", "com.netease.163music",
        "com.tencent.QQMusicMac"
    ]

    static func isKnownPlayer(pid: pid_t) -> Bool {
        guard let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { return false }
        return players.contains(bundle) || audioPlayers.contains(bundle)
    }

    static func isMediaContext(for application: NSRunningApplication?) -> Bool {
        if let report = BrowserMedia.snapshot()?.report {
            if let application, BrowserMedia.supports(application) { return true }
            if !report.paused,
               NSWorkspace.shared.runningApplications.contains(where: { BrowserMedia.supports($0) && !$0.isTerminated }) {
                return true
            }
        }
        guard let application else { return false }
        if let bundle = application.bundleIdentifier,
           audioPlayers.contains(bundle) || ["com.apple.QuickTimePlayerX", "org.videolan.vlc", "com.colliderli.iina"].contains(bundle) {
            return true
        }
        guard AXIsProcessTrusted(), let media = findAvailable(for: application) else { return false }
        return media is MediaTimeline
    }

    static func findAvailable(for application: NSRunningApplication) -> (any PlaybackTimeline)? {
        if let browser = BrowserPlaybackTimeline(application: application) { return browser }
        if let foreground = find(in: application, backgroundAudio: false) { return foreground }
        let candidates = NSWorkspace.shared.runningApplications.filter {
            $0.processIdentifier != application.processIdentifier
                && ($0.bundleIdentifier.map(audioPlayers.contains) ?? false)
                && !$0.isTerminated
        }
        guard candidates.count <= 3 else { return nil }
        var playing: MediaTimeline?
        for candidate in candidates {
            guard let current = find(in: candidate, backgroundAudio: true) else { continue }
            guard playing == nil else { return nil }
            playing = current
        }
        return playing
    }

    private static func find(in application: NSRunningApplication, backgroundAudio: Bool) -> MediaTimeline? {
        guard let bundle = application.bundleIdentifier,
              players.contains(bundle) || audioPlayers.contains(bundle) else { return nil }
        let knownAudioPlayer = audioPlayers.contains(bundle)
        let pid = application.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.04)
        guard let window = elementAttribute(root, kAXFocusedWindowAttribute)
            ?? (knownAudioPlayer ? elementAttribute(root, kAXMainWindowAttribute) : nil) else { return nil }

        let deadline = ProcessInfo.processInfo.systemUptime + 0.075
        typealias Node = (element: AXUIElement, mediaContainer: Bool)
        var queue: [Node] = [(window, false)]
        var pageQueue: [Node] = []
        var inspected = 0
        var seekControl: AXUIElement?
        var playbackActive = !backgroundAudio
        let skippedRoles: Set<String> = [
            kAXToolbarRole, kAXMenuBarRole, kAXMenuRole, kAXMenuItemRole, kAXScrollBarRole,
            kAXButtonRole, kAXStaticTextRole, kAXTextFieldRole, "AXLink", kAXImageRole
        ]
        while inspected < 120, ProcessInfo.processInfo.systemUptime < deadline,
              !pageQueue.isEmpty || !queue.isEmpty {
            let inPage = !pageQueue.isEmpty
            let node = inPage ? pageQueue.removeFirst() : queue.removeFirst()
            let item = node.element
            inspected += 1
            _ = AXUIElementSetMessagingTimeout(item, 0.025)
            guard let role = attribute(item, kAXRoleAttribute) as? String else { continue }
            if role == kAXSliderRole, seekControl == nil,
               isPlaybackSlider(item, audioPlayer: knownAudioPlayer || node.mediaContainer),
               canSeek(item) {
                seekControl = item
            }
            if backgroundAudio, !playbackActive, role == kAXButtonRole {
                playbackActive = visibleLabels(item).contains {
                    let title = $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                    return ["pause", "pause playback", "pause track", "暂停", "暫停", "暂停播放", "暫停播放"].contains(title)
                }
            }
            if playbackActive, let seekControl {
                return MediaTimeline(element: seekControl, pid: pid, window: window, backgroundAudio: backgroundAudio)
            }
            let nativeToolbar = knownAudioPlayer && role == kAXToolbarRole
            guard role != kAXSliderRole, nativeToolbar || !skippedRoles.contains(role) else { continue }
            var children: CFArray?
            guard AXUIElementCopyAttributeValues(item, kAXChildrenAttribute as CFString,
                                                  0, 24, &children) == .success,
                  let children = children as? [AXUIElement] else { continue }
            let mediaContainer = node.mediaContainer || ["AXAudio", "AXVideo", "AXMediaPlayer"].contains(role)
            let childNodes = children.map { (element: $0, mediaContainer: mediaContainer) }
            if inPage || role == "AXWebArea" {
                pageQueue.append(contentsOf: childNodes)
            } else {
                queue.append(contentsOf: childNodes)
            }
        }
        return nil
    }

    private static func visibleLabels(_ element: AXUIElement) -> [String] {
        guard (attribute(element, "AXHidden") as? Bool) != true,
              (attribute(element, kAXEnabledAttribute) as? Bool) != false else { return [] }
        let fields = [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute, kAXHelpAttribute]
        return fields.compactMap { attribute(element, $0) as? String }
    }

    private static func isPlaybackSlider(_ element: AXUIElement, audioPlayer: Bool) -> Bool {
        let labels = visibleLabels(element)
        guard !labels.contains(where: { isVolumeLabel($0) }) else { return false }
        return labels.contains { isPlaybackLabel($0, audioPlayer: audioPlayer) }
    }

    private static func isVolumeLabel(_ name: String) -> Bool {
        let name = name.lowercased()
        return ["volume", "brightness", "音量", "亮度"].contains { name.contains($0) }
    }

    static func isPlaybackLabel(_ name: String, audioPlayer: Bool = false) -> Bool {
        let label = name.lowercased().replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isVolumeLabel(label) else { return false }
        let controls = ["seek", "scrub", "playback position", "playback progress", "playback time", "video progress",
                        "media progress", "time slider", "elapsed time", "audio progress", "audio position",
                        "track position", "track progress", "change progress", "播放进度", "播放位置", "時間軸",
                        "时间轴", "播放進度", "视频进度", "影片進度", "歌曲进度", "曲目进度"]
        return controls.contains { label.contains($0) }
            || label == "timeline" || label == "playhead"
            || (audioPlayer && ["progress", "progress bar", "position", "song progress", "进度", "進度"].contains(label))
    }

    private static func canSeek(_ element: AXUIElement) -> Bool {
        var writable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &writable) == .success
            && writable.boolValue && readPosition(element) != nil
    }

    private init(element: AXUIElement, pid: pid_t, window: AXUIElement, backgroundAudio: Bool) {
        self.element = element
        self.pid = pid
        self.window = window
        self.backgroundAudio = backgroundAudio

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

    func matches(_ other: any PlaybackTimeline) -> Bool {
        guard let other = other as? MediaTimeline else { return false }
        return pid == other.pid && backgroundAudio == other.backgroundAudio
            && CFEqual(window, other.window) && CFEqual(element, other.element)
    }

    var progress: CGFloat? {
        guard let position = Self.readPosition(element) else { return nil }
        return CGFloat(min(1, max(0, (position.value - position.lower) / (position.upper - position.lower))))
    }

    func seek(to fraction: CGFloat) -> Bool {
        guard fraction.isFinite, (0...1).contains(fraction),
              AXIsProcessTrusted(), backgroundAudio || BarActions.canAct(on: pid) else { return false }
        let root = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(root, 0.05)
        let currentWindow = Self.elementAttribute(root, kAXFocusedWindowAttribute)
            ?? Self.elementAttribute(root, kAXMainWindowAttribute)
        guard let currentWindow, CFEqual(window, currentWindow),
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
            let value = (raw as? NSNumber)?.doubleValue ?? (raw as? String).flatMap(parsePlayerTime)
            guard let value, value.isFinite else { return nil }
            return value
        }
        guard let lower = number(values[0]), let upper = number(values[1]), let value = number(values[2]),
              upper > lower, value >= lower, value <= upper else { return nil }
        return (lower, upper, value)
    }

    static func parsePlayerTime(_ text: String) -> Double? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let seconds = Double(value), seconds.isFinite, seconds >= 0 { return seconds }
        let fields = value.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(fields.count) else { return nil }
        let numbers = fields.compactMap { Double($0) }
        guard numbers.count == fields.count, numbers.allSatisfy({ $0.isFinite && $0 >= 0 }),
              numbers.dropFirst().allSatisfy({ $0 < 60 }) else { return nil }
        return numbers.reduce(0) { $0 * 60 + $1 }
    }

}

private let timelineObserverCallback: AXObserverCallback = { _, _, _, context in
    guard let context else { return }
    Unmanaged<MediaTimeline>.fromOpaque(context).takeUnretainedValue().scheduleProgressUpdate()
}
