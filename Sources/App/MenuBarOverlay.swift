import AppKit
import ApplicationServices
import CoreGraphics
import Geometry

enum SystemSlider: Int, CaseIterable {
    case volume = 1
    case brightness = 2

    var title: String {
        switch self {
        case .volume: return "Volume Slider"
        case .brightness: return "Brightness Slider"
        }
    }

    var value: CGFloat? {
        switch self {
        case .volume: return AudioControls.volume.map { CGFloat($0) }
        case .brightness: return BuiltInBrightness.level.map { CGFloat($0) }
        }
    }

    func set(_ value: CGFloat) -> Bool {
        switch self {
        case .volume: return AudioControls.setVolume(Float(value))
        case .brightness: return BuiltInBrightness.set(Float(value))
        }
    }
}

final class MenuBarOverlay: NSObject {
    private let anchor: NSStatusBarButton
    private var panels: [NSPanel] = []
    private var compactItem: NSStatusItem?
    private var compactButtons: [NSStatusItem] = []
    private var compactButtonActions: [BarAction] = []
    private var compactView: StripSegmentView?
    private var segments: [StripSegmentView] = []
    private var timeline: (any PlaybackTimeline)?
    private var focusObserver: FocusObserver?
    private var timelineEnabled = false
    private var previewTimeline = false
    private(set) var experimentalProgressEnabled = false
    private var mediaControlsActive = false
    private(set) var systemSlider: SystemSlider?
    private(set) var showsSystemControls = false
    private var previewProgress: CGFloat = 0.42
    private var touchProgress: CGFloat?
    private var pointerProgress: CGFloat?
    private var committedProgress: CGFloat = 0
    private var draggingSystemSlider = false
    private var lastSystemAdjustment: TimeInterval = 0
    private var pendingSystemAdjustment: CGFloat?
    private var layoutVersion = 0

    var usesContinuousInput: Bool { timelineEnabled }
    private var refreshTimer: Timer?
    private var occupancyTimer: Timer?
    private var playbackTimer: Timer?
    private var feedbackTimer: Timer?
    private weak var feedbackButton: NSButton?
    private(set) var feedbackContext = 0
    var presentationDidClear: (() -> Void)?
    private var lastMediaProbe: TimeInterval = 0
    private var verifyOccupancy: (() -> Void)?
    private var sessionActive = true
    private var sleeping = false
    private var optionDown = false
    private var pendingFocusRefresh = false
    private var lastDisplayRequiredSplit = false
    private var selection: Int?
    var statusDidChange: ((String) -> Void)?
    private(set) var statusMessage = "Checking the menu bar…" {
        didSet {
            if oldValue != statusMessage {
                statusDidChange?(statusMessage)
            }
        }
    }

    private var displayedActions: [BarAction] = []
    private var displayedInlineLayout: StripLayout?
    private var displayedApplicationPID: pid_t?
    private var displayedScreenFrame: CGRect?
    private var retainBoundsUntil: TimeInterval?

    var trackpadControlCount: Int {
        if compactItem?.isVisible == true,
           compactView?.window?.occlusionState.contains(.visible) != true { return 0 }
        if hasCompactButtons, !compactButtons.contains(where: {
            $0.isVisible && $0.button?.window?.occlusionState.contains(.visible) == true
        }) { return 0 }
        return timelineEnabled ? 1 : displayedActions.count
    }

    private var hasCompactButtons: Bool { compactButtons.contains { $0.isVisible } }

    var needsCompactFallback: Bool { !lastDisplayRequiredSplit }

    var hasCompactControls: Bool {
        hasCompactButtons || (compactItem?.isVisible == true && compactView != nil)
    }
    var layoutDidInvalidate: (() -> Void)?
    var actionInvoked: ((BarAction) -> Void)?
    private(set) var actionApplication: NSRunningApplication?
    var layoutDidUpdate: (() -> Void)?
    var sliderActionFinished: ((String, Bool) -> Void)?
    var pinnedActions: (() -> [BarAction])?
    var enabled = true {
        didSet {
            if oldValue != enabled { invalidate() }
        }
    }

    init(anchor: NSStatusBarButton) {
        self.anchor = anchor
        super.init()

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(environmentChanged(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(environmentChanged(_:)), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionResigned(_:)), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionBecameActive(_:)), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(willSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)

        let notifications = NotificationCenter.default
        notifications.addObserver(self, selector: #selector(environmentChanged(_:)), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification,
                     NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            notifications.addObserver(self, selector: #selector(environmentChanged(_:)), name: name, object: nil)
        }
        if let window = anchor.window {
            notifications.addObserver(self, selector: #selector(environmentChanged(_:)), name: NSWindow.didMoveNotification, object: window)
            notifications.addObserver(self, selector: #selector(environmentChanged(_:)), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        invalidate()
    }

    func invalidate(hideImmediately: Bool = false) {
        if hideImmediately || !enabled || !sessionActive || sleeping {
            refreshTimer?.invalidate()
            refreshTimer = nil
            hideStrip()
        }
        guard sessionActive, !sleeping else {
            statusMessage = "Menu bar display paused."
            return
        }
        scheduleRefresh(after: 0.09)
    }

    private func scheduleRefresh(after delay: TimeInterval) {
        guard refreshTimer == nil else { return }
        let timer = Timer(timeInterval: delay, target: self,
                          selector: #selector(update(_:)), userInfo: nil, repeats: false)
        timer.tolerance = 0.015
        refreshTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func refreshNow(allowBoundsRetry: Bool = true) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        updateLayout(allowBoundsRetry: allowBoundsRetry)
    }

    func setExperimentalProgress(_ enabled: Bool) {
        guard experimentalProgressEnabled != enabled else { return }
        experimentalProgressEnabled = enabled
        if !enabled {
            previewTimeline = false
            systemSlider = nil
        }
        refreshNow()
    }

    func setPreviewTimeline(_ enabled: Bool) {
        guard !enabled || experimentalProgressEnabled else { return }
        previewTimeline = enabled
        if enabled {
            previewProgress = 0.42
            systemSlider = nil
            showsSystemControls = false
        }
        refreshNow()
    }

    func setSystemSlider(_ slider: SystemSlider?, showSystemControls: Bool) {
        systemSlider = experimentalProgressEnabled ? slider : nil
        showsSystemControls = showSystemControls
        previewTimeline = false
        refreshNow()
    }

    func setOptionDown(_ down: Bool) {
        optionDown = down
        if !down {
            clearPresentation()
            restoreStaticHelp()
            if pendingFocusRefresh {
                pendingFocusRefresh = false
                invalidate()
            }
            finishTrackpadDrag()
            selection = nil
            touchProgress = nil
            refreshProgress()
        }
        refreshSelection()
    }

    func setSelection(_ index: Int?, position: Float?) {
        if timelineEnabled {
            touchProgress = position.map { CGFloat($0) }
            if draggingSystemSlider, let touchProgress {
                pendingSystemAdjustment = touchProgress
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastSystemAdjustment >= 0.05 {
                    commitProgress(touchProgress)
                    pendingSystemAdjustment = nil
                    lastSystemAdjustment = now
                }
            }
            refreshProgress()
        } else if index != selection {
            selection = index
            refreshSelection()
        }
    }

    func selectedAction() -> (() -> Void)? {
        guard optionDown, retainBoundsUntil == nil else { return nil }
        let version = layoutVersion
        if timelineEnabled, let fraction = touchProgress {
            return { [weak self] in
                guard let self, self.layoutVersion == version, self.retainBoundsUntil == nil else { return }
                let accepted = self.commitProgress(fraction, report: true)
                if accepted, self.systemSlider != nil {
                    self.draggingSystemSlider = true
                    self.lastSystemAdjustment = ProcessInfo.processInfo.systemUptime
                }
                self.touchProgress = nil
                self.refreshProgress()
            }
        }
        guard let selection, displayedActions.indices.contains(selection) else { return nil }
        let action = displayedActions[selection]
        return { [weak self] in
            guard let self, self.layoutVersion == version, self.retainBoundsUntil == nil else { return }
            let current = action.id == BarActions.playbackID ? self.displayedActions[selection] : action
            self.actionInvoked?(current)
        }
    }

    func finishTrackpadDrag() {
        guard draggingSystemSlider else { return }
        draggingSystemSlider = false
        if let pendingSystemAdjustment { commitProgress(pendingSystemAdjustment) }
        pendingSystemAdjustment = nil
        refreshProgress()
    }

    var selectedTitle: String? {
        if timelineEnabled, touchProgress != nil { return systemSlider?.title ?? "Playback Position" }
        guard let selection, displayedActions.indices.contains(selection) else { return nil }
        return displayedActions[selection].title
    }

    private func refreshSelection() {
        segments.forEach { $0.setSelection(selection) }
        if anchor !== feedbackButton { restoreTint(of: anchor) }
        for item in compactButtons where item.isVisible {
            guard let button = item.button, button !== feedbackButton else { continue }
            restoreTint(of: button)
        }
    }

    private func restoreTint(of button: NSButton) {
        let selected = button === anchor ? optionDown : button.tag == selection
        button.contentTintColor = selected ? .controlAccentColor : nil
    }

    func showActionFeedback(for actionID: String?, accepted: Bool) {
        guard sessionActive, !sleeping else { return }
        clearActionFeedback()
        let index = displayedActions.firstIndex { $0.id == actionID }
        let compactButton = index.flatMap { index in
            compactButtons.first { $0.isVisible && $0.button?.tag == index }?.button
        }
        let inlineButton = index.flatMap { index in segments.lazy.compactMap { $0.button(at: index) }.first }
        let button: NSButton = inlineButton ?? compactButton ?? anchor
        feedbackButton = button
        if let strip = button as? StripButton {
            strip.actionFeedback = accepted
        } else {
            button.contentTintColor = accepted ? .controlAccentColor : .systemRed
        }
        let timer = Timer(timeInterval: 0.32, repeats: false) { [weak self] timer in
            guard let self, self.feedbackTimer === timer else { return }
            self.clearActionFeedback()
        }
        timer.tolerance = 0.03
        feedbackTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func clearActionFeedback() {
        feedbackTimer?.invalidate()
        feedbackTimer = nil
        if let strip = feedbackButton as? StripButton {
            strip.actionFeedback = nil
        } else if let feedbackButton {
            restoreTint(of: feedbackButton)
        }
        feedbackButton = nil
    }

    private func restoreStaticHelp() {
        guard sessionActive, !sleeping, retainBoundsUntil == nil,
              anchor.window?.occlusionState.contains(.visible) != false else { return }
        setStaticHelpVisible(true)
    }

    private func setStaticHelpVisible(_ visible: Bool) {
        if visible {
            if anchor.toolTip != "ContextBar" { anchor.toolTip = "ContextBar" }
        } else {
            anchor.clearStaticHelp()
        }
        segments.forEach { $0.setStaticHelpVisible(visible) }
        for (slot, item) in compactButtons.enumerated() where item.isVisible {
            guard let button = item.button else { continue }
            let index = compactButtonActions.count - 1 - slot
            if visible, compactButtonActions.indices.contains(index) {
                let title = compactButtonActions[index].title
                if button.toolTip != title { button.toolTip = title }
            } else {
                button.clearStaticHelp()
            }
        }
    }

    private func clearPresentation() {
        feedbackContext += 1
        clearActionFeedback()
        setStaticHelpVisible(false)
        presentationDidClear?()
    }

    private func refreshProgress() {
        guard timelineEnabled else { return }
        let value = pointerProgress ?? touchProgress ?? committedProgress
        segments.forEach { $0.setProgress(value) }
    }

    private func hideStrip(keepingPanels: Bool = false) {
        clearInteraction()
        if !keepingPanels {
            panels.forEach { $0.orderOut(nil) }
            occupancyTimer?.invalidate()
            occupancyTimer = nil
            verifyOccupancy = nil
        }
        if compactItem?.isVisible == true { compactItem?.isVisible = false }
        compactButtons.filter(\.isVisible).forEach { $0.isVisible = false }
    }

    private func clearInteraction() {
        clearPresentation()
        playbackTimer?.invalidate()
        playbackTimer = nil
        layoutDidInvalidate?()
        draggingSystemSlider = false
        pendingSystemAdjustment = nil
        selection = nil
        timeline = nil
        displayedActions.removeAll(keepingCapacity: true)
        displayedInlineLayout = nil
        displayedApplicationPID = nil
        displayedScreenFrame = nil
        retainBoundsUntil = nil
        timelineEnabled = false
        touchProgress = nil
        pointerProgress = nil
        layoutVersion += 1
    }

    @objc private func environmentChanged(_ notification: Notification) {
        if notification.name == NSWorkspace.didActivateApplicationNotification {
            let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if (application ?? NSWorkspace.shared.frontmostApplication)?.processIdentifier == getpid() { return }
        }
        let anchorHidden = notification.name == NSWindow.didChangeOcclusionStateNotification
            && anchor.window?.occlusionState.contains(.visible) == false
        if !anchorHidden, hasCompactControls,
           [NSWindow.didMoveNotification, NSWindow.didChangeOcclusionStateNotification].contains(notification.name) {
            return
        }
        let hideImmediately = notification.name == NSApplication.didChangeScreenParametersNotification || anchorHidden
        if !hideImmediately { clearPresentation() }
        invalidate(hideImmediately: hideImmediately)
    }

    @objc private func sessionResigned(_ notification: Notification) {
        focusObserver = nil
        sessionActive = false
        invalidate()
    }

    @objc private func sessionBecameActive(_ notification: Notification) {
        sessionActive = true
        invalidate()
    }

    @objc private func willSleep(_ notification: Notification) {
        focusObserver = nil
        sleeping = true
        invalidate()
    }

    @objc private func didWake(_ notification: Notification) {
        sleeping = false
        invalidate()
    }

    @objc private func update(_ timer: Timer) {
        refreshTimer = nil
        updateLayout()
    }

    private func updateLayout(allowBoundsRetry: Bool = true) {
        let oldVersion = layoutVersion
        defer {
            restoreStaticHelp()
            if layoutVersion != oldVersion { layoutDidUpdate?() }
        }
        guard sessionActive, !sleeping else {
            statusMessage = "Menu bar display paused."
            return
        }
        if let application = NSWorkspace.shared.frontmostApplication, application.processIdentifier != getpid() {
            actionApplication = application
        }
        let frontmost = actionApplication.flatMap { $0.isTerminated ? nil : $0 }
        guard enabled else {
            focusObserver = nil
            statusMessage = "Inline controls are hidden. Actions are available in the ContextBar menu."
            return
        }
        if let screen = anchor.window?.screen ?? NSScreen.main {
            lastDisplayRequiredSplit = screen.safeAreaInsets.top > 0
                || (screen.auxiliaryTopLeftArea != nil && screen.auxiliaryTopRightArea != nil)
        }
        let requireSplit = lastDisplayRequiredSplit
        mediaControlsActive = !showsSystemControls && MediaTimeline.isMediaContext(for: frontmost)
        var usingInline = false
        var retainingInline = false
        defer {
            if !usingInline, !retainingInline {
                if !requireSplit {
                    showCompact(for: frontmost)
                } else {
                    hideStrip()
                }
            }
        }
        guard AXIsProcessTrusted() else {
            focusObserver = nil
            statusMessage = "Accessibility is required to locate the app menus."
            return
        }
        guard let frontmost,
              let anchorWindow = anchor.window, anchorWindow.occlusionState.contains(.visible),
              let screen = anchorWindow.screen, let desktopTop = NSScreen.screens.first?.frame.maxY
        else {
            statusMessage = "Show the system menu bar, then click Refresh."
            return
        }

        if focusObserver?.isWatching(frontmost) != true {
            let observer = FocusObserver(pid: frontmost.processIdentifier)
            observer.changed = { [weak self] in
                guard let self else { return }
                if self.optionDown {
                    self.pendingFocusRefresh = true
                } else {
                    self.invalidate()
                }
            }
            focusObserver = observer
        }

        let anchorFrame = anchorWindow.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let barHeight = screen.frame.maxY - anchorFrame.minY
        guard anchorFrame.intersects(screen.frame), anchorFrame.height >= 12,
              abs(screen.frame.maxY - anchorFrame.maxY) <= 18, (18...64).contains(barHeight)
        else {
            statusMessage = "The native menu bar button could not be located at the top of the screen."
            return
        }

        let bar = CGRect(x: screen.frame.minX, y: screen.frame.maxY - barHeight,
                         width: screen.frame.width, height: barHeight)
        var cutout: CGRect?
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
           right.minX > left.maxX {
            cutout = CGRect(x: left.maxX, y: bar.minY,
                            width: right.minX - left.maxX, height: bar.height)
        } else if requireSplit {
            statusMessage = "The display reports an obstruction but its exact edges are unavailable."
            return
        }

        guard let menus = MenuBarBounds.applicationRects(pid: frontmost.processIdentifier, desktopTop: desktopTop,
                                                        bar: bar, rightLimit: cutout?.minX ?? anchorFrame.minX),
              menus.contains(where: { $0.intersects(bar) })
        else {
            retainingInline = allowBoundsRetry && retryTransientBounds(on: screen)
            if !retainingInline { statusMessage = "Could not read the front app's menu bounds." }
            return
        }
        let items = MenuBarBounds.statusRects(anchorWindow: anchorWindow.windowNumber, anchorFrame: anchorFrame,
                                             menuBar: bar, desktopTop: desktopTop,
                                             excludingWindows: ownStripWindowIDs)
        guard !items.isEmpty else {
            retainingInline = allowBoundsRetry && retryTransientBounds(on: screen)
            if !retainingInline { statusMessage = "Could not read the system status item bounds." }
            return
        }

        retainBoundsUntil = nil
        defer {
            if usingInline { displayedScreenFrame = screen.frame }
        }
        verifyOccupancy = { [weak self, weak anchorWindow] in
            guard let self, let anchorWindow, self.retainBoundsUntil == nil,
                  let layout = self.displayedInlineLayout else { return }
            let frame = anchorWindow.convertToScreen(self.anchor.convert(self.anchor.bounds, to: nil))
            let occupied = MenuBarBounds.statusRects(anchorWindow: anchorWindow.windowNumber, anchorFrame: frame,
                                                     menuBar: bar, desktopTop: desktopTop,
                                                     excludingWindows: self.ownStripWindowIDs)
            if occupied.contains(where: { item in
                layout.slices.contains { $0.frame.intersects(item.insetBy(dx: -6, dy: 0)) }
            }) {
                self.refreshNow(allowBoundsRetry: false)
                return
            }

            let now = ProcessInfo.processInfo.systemUptime
            if self.timeline == nil, self.systemSlider == nil, !self.previewTimeline,
               !self.showsSystemControls, !self.optionDown, now - self.lastMediaProbe >= 3,
               let app = self.actionApplication, !app.isTerminated {
                self.lastMediaProbe = now
                let media = MediaTimeline.isMediaContext(for: app)
                if media != self.mediaControlsActive
                    || (self.experimentalProgressEnabled && MediaTimeline.findAvailable(for: app) != nil) {
                    self.refreshNow()
                }
            }
        }
        if occupancyTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.verifyOccupancy?() }
            timer.tolerance = 0.25
            occupancyTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        let spans = MenuBarGeometry.availableSpans(in: bar, after: menus, before: items, excluding: cutout, cutoutPadding: 2, statusPadding: 44)
            .map { CGRect(x: $0.minX, y: anchorFrame.midY - anchorFrame.height / 2,
                          width: $0.width, height: anchorFrame.height) }
        if experimentalProgressEnabled, let layout = MenuBarGeometry.timeline(in: spans, requireSplit: requireSplit) {
            if let systemSlider, let value = systemSlider.value {
                show(layout, progress: value)
                usingInline = true
                statusMessage = "\(systemSlider.title) is active."
                return
            }
            if previewTimeline {
                show(layout, progress: previewProgress)
                usingInline = true
                statusMessage = "Timeline preview. Drag it or hold Option and slide along the top of the trackpad."
                return
            }
            if systemSlider == nil, !showsSystemControls, let player = MediaTimeline.findAvailable(for: frontmost), let progress = player.progress {
                if let timeline, timeline.matches(player), displayedInlineLayout == layout {
                    committedProgress = progress
                    refreshProgress()
                } else {
                    show(layout, progress: progress)
                    observeTimeline(player)
                }
                usingInline = true
                statusMessage = "Playback timeline. Drag it to seek."
                return
            }
        }

        let available = orderedActions(for: frontmost)
        let minimumControls = requireSplit ? 2 : 1
        for count in stride(from: min(requireSplit ? 8 : 9, available.count), through: minimumControls, by: -1) {
            if let layout = MenuBarGeometry.buttons(in: spans, count: count, requireSplit: requireSplit,
                                                     maximumPerSide: requireSplit ? 4 : .max) {
                show(layout, progress: nil, actions: Array(available.prefix(count)))
                usingInline = true
                if let systemSlider {
                    statusMessage = "\(systemSlider.title) is unavailable in the current layout or device."
                } else if previewTimeline {
                    statusMessage = "There is not enough room for a timeline."
                } else {
                    statusMessage = layout.slices.count == 2 ? "Controls are displayed on both sides of the cutout."
                        : "Controls are displayed in one available menu bar area."
                }
                return
            }
        }
        statusMessage = requireSplit
            ? "Controls need room on both sides of the camera cutout. Open the ContextBar menu for actions."
            : "There is not enough room for inline controls. Open the ContextBar menu for actions."
    }

    private var ownStripWindowIDs: Set<Int> {
        var numbers = Set(panels.map(\.windowNumber))
        numbers.formUnion(compactButtons.compactMap { $0.button?.window?.windowNumber })
        if let number = compactItem?.button?.window?.windowNumber { numbers.insert(number) }
        return numbers
    }

    private func retryTransientBounds(on screen: NSScreen) -> Bool {
        guard displayedScreenFrame == screen.frame, let layout = displayedInlineLayout,
              panels.prefix(layout.slices.count).allSatisfy(\.isVisible) else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        let deadline = retainBoundsUntil ?? now + 0.18
        guard now < deadline else { return false }
        retainBoundsUntil = deadline
        clearPresentation()
        panels.forEach { $0.ignoresMouseEvents = true }
        scheduleRefresh(after: min(0.065, deadline - now))
        return true
    }

    private func observeTimeline(_ player: any PlaybackTimeline) {
        timeline = player
        player.didChange = { [weak self, weak player] in
            guard let self, let player, self.timeline === player else { return }
            guard let progress = player.progress else {
                self.invalidate()
                return
            }
            self.committedProgress = progress
            self.refreshProgress()
        }
    }

    private func showCompact(for app: NSRunningApplication?) {
        let height = NSStatusBar.system.thickness
        let rect = CGRect(x: 0, y: 0, width: 146, height: height)
        if experimentalProgressEnabled, let layout = MenuBarGeometry.timeline(in: [rect]) {
            if let systemSlider, let value = systemSlider.value {
                timeline = nil
                showCompact(layout, progress: value)
                statusMessage = "\(systemSlider.title) is in the compact menu bar strip."
                return
            }
            if previewTimeline {
                timeline = nil
                showCompact(layout, progress: previewProgress)
                statusMessage = "Timeline preview is in the compact menu bar strip."
                return
            }
            if systemSlider == nil, !showsSystemControls, AXIsProcessTrusted(), let app,
               let player = MediaTimeline.findAvailable(for: app), let progress = player.progress {
                if timeline?.matches(player) != true { observeTimeline(player) }
                showCompact(layout, progress: progress)
                statusMessage = "Playback timeline is in the compact menu bar strip."
                return
            }
        }

        let available = orderedActions(for: app)
        let hasPlayback = available.contains { $0.id == BarActions.playbackID }
        let count = hasPlayback ? 5 : (mediaControlsActive ? 4 : 3)
        let actions = Array(available.prefix(count))
        let reason = statusMessage
        showCompactButtons(actions)
        if let systemSlider {
            statusMessage = "\(systemSlider.title) is unavailable on the current device."
        } else {
            statusMessage = "Compact controls. Split layout: " + reason
        }
    }

    private func orderedActions(for application: NSRunningApplication?) -> [BarAction] {
        let context = showsSystemControls ? [] : BarActions.context(for: application)
        let pinned = showsSystemControls ? [] : Array((pinnedActions?() ?? []).prefix(2))
        let media = mediaControlsActive || context.contains { $0.id == BarActions.playbackID }
        return BarActions.stripOrder(context: context, pinned: pinned, system: BarActions.system(),
                                     media: media, systemOnly: showsSystemControls)
    }

    func playbackActionInvoked() {
        let delay = actionApplication.map { BrowserMedia.supports($0) } == true ? 0.85 : 0.18
        let pid = displayedApplicationPID
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.displayedApplicationPID == pid else { return }
            self.refreshPlaybackAction()
        }
    }

    private func observeDisplayedPlayback() {
        guard playbackTimer == nil, displayedActions.contains(where: { $0.id == BarActions.playbackID }),
              let app = actionApplication else { return }
        let interval: TimeInterval = BrowserMedia.supports(app) ? 1 : 2.5
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.refreshPlaybackAction()
        }
        timer.tolerance = 0.25
        playbackTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func refreshPlaybackAction() {
        guard sessionActive, !sleeping, retainBoundsUntil == nil,
              let app = actionApplication, !app.isTerminated,
              displayedApplicationPID == app.processIdentifier,
              let index = displayedActions.firstIndex(where: { $0.id == BarActions.playbackID }),
              let action = BarActions.currentPlayback(for: app) else { return }
        replaceDisplayedAction(at: index, with: action)
    }

    private func replaceDisplayedAction(at index: Int, with action: BarAction) {
        let previous = displayedActions[index]
        displayedActions[index] = action
        segments.forEach { $0.updateAction(at: index, to: action) }
        if compactButtonActions.indices.contains(index), hasCompactButtons {
            compactButtonActions[index] = action
            let slot = compactButtonActions.count - 1 - index
            compactButtons[slot].button?.presentStripAction(action, replacing: previous, size: 16, animate: false)
        }
    }

    private func showCompactButtons(_ actions: [BarAction]) {
        let previous = hasCompactButtons ? compactButtonActions : []
        let applicationPID = actionApplication?.processIdentifier
        if previous.isEmpty {
            hideStrip()
        } else if displayedApplicationPID != applicationPID || previous.map(\.id) != actions.map(\.id) {
            clearInteraction()
        }

        displayedApplicationPID = applicationPID
        displayedActions = actions
        timelineEnabled = false
        segments.removeAll(keepingCapacity: true)
        compactButtonActions = actions
        while compactButtons.count < actions.count {
            let item = NSStatusBar.system.statusItem(withLength: 44)
            item.isVisible = false
            compactButtons.append(item)
        }
        for (slot, item) in compactButtons.enumerated() {
            let shouldShow = slot < actions.count
            if !shouldShow {
                if item.isVisible { item.isVisible = false }
                continue
            }
            let wasVisible = item.isVisible
            if !wasVisible { item.isVisible = true }
            guard let button = item.button else { continue }
            let index = actions.count - 1 - slot
            let previousAction = slot < previous.count ? previous[previous.count - 1 - slot] : nil
            button.tag = index
            button.imageScaling = .scaleNone
            button.presentStripAction(actions[index], replacing: previousAction, size: 16, animate: wasVisible)
            button.target = self
            button.action = #selector(performCompactAction(_:))
        }
        refreshSelection()
        observeDisplayedPlayback()
    }

    @objc private func performCompactAction(_ button: NSStatusBarButton) {
        guard compactButtonActions.indices.contains(button.tag) else { return }
        actionInvoked?(compactButtonActions[button.tag])
    }

    func verifyCompactButtonDispatch() -> Bool {
        hideStrip()
        let original = actionInvoked
        let wasOptionDown = optionDown
        var performed: [String] = []
        actionInvoked = { _ = $0.perform() }
        defer {
            actionInvoked = original
            setOptionDown(wasOptionDown)
            refreshNow()
        }
        let controls = [
            BarAction(id: "first", symbol: "1.circle", title: "First") {
                performed.append("first")
                return true
            },
            BarAction(id: "second", symbol: "2.circle", title: "Second") {
                performed.append("second")
                return true
            }
        ]
        showCompactButtons(controls)
        let buttons = compactButtons.prefix(controls.count).compactMap(\.button)
        guard buttons.count == controls.count else { return false }
        for button in buttons.sorted(by: { $0.tag < $1.tag }) {
            button.performClick(nil)
        }
        setOptionDown(true)
        setSelection(1, position: 0.75)
        guard let press = selectedAction() else { return false }
        press()
        let changed = BarAction(id: "third", symbol: "3.circle", title: "Third") {
            performed.append("third")
            return true
        }
        showCompactButtons([controls[0], changed])
        let refreshed = compactButtons.prefix(controls.count)
        guard refreshed.allSatisfy(\.isVisible), zip(refreshed, buttons).allSatisfy({ $0.0.button === $0.1 }),
              let changedButton = refreshed.first?.button else { return false }
        changedButton.performClick(nil)
        return performed == ["first", "second", "second", "third"]
    }

    func verifyFeedbackLifecycle() -> Bool {
        let spans = [CGRect(x: 10, y: 45, width: 90, height: 30),
                     CGRect(x: 120, y: 45, width: 90, height: 30)]
        guard let layout = MenuBarGeometry.buttons(in: spans, count: 2, requireSplit: true) else { return false }
        let original = actionInvoked
        let wasOptionDown = optionDown
        defer {
            actionInvoked = original
            hideStrip()
            setOptionDown(wasOptionDown)
            refreshNow()
        }
        actionInvoked = { [weak self] action in
            self?.showActionFeedback(for: action.id, accepted: action.perform())
        }
        let find = BarAction(id: "find", symbol: "magnifyingglass", title: "Find") { true }
        let back = BarAction(id: "back", symbol: "chevron.left", title: "Back") { false }
        let actions = [find, back]
        show(layout, progress: nil, actions: actions)
        guard let findButton = segments.first?.button(at: 0) as? StripButton,
              let backButton = segments.last?.button(at: 1) as? StripButton
        else { return false }

        findButton.performClick(nil)
        guard findButton.actionFeedback == true, findButton.toolTip == "Find",
              let firstTimer = feedbackTimer else { return false }
        setOptionDown(true)
        setSelection(1, position: 0.75)
        guard let tap = selectedAction() else { return false }
        tap()
        guard !firstTimer.isValid, findButton.actionFeedback == nil, backButton.actionFeedback == false,
              backButton.toolTip == "Back", let currentTimer = feedbackTimer else { return false }
        currentTimer.fire()
        guard feedbackTimer == nil, backButton.actionFeedback == nil else { return false }

        tap()
        setOptionDown(false)
        guard feedbackTimer == nil, backButton.actionFeedback == nil else { return false }

        findButton.performClick(nil)
        environmentChanged(Notification(name: NSWorkspace.activeSpaceDidChangeNotification))
        guard feedbackTimer == nil, findButton.actionFeedback == nil,
              findButton.toolTip == nil, anchor.toolTip == nil else { return false }
        show(layout, progress: nil, actions: actions)
        guard findButton.toolTip == "Find" else { return false }

        if let otherApp = NSWorkspace.shared.runningApplications.first(where: { $0.processIdentifier != getpid() }) {
            findButton.performClick(nil)
            environmentChanged(Notification(name: NSWorkspace.didActivateApplicationNotification, userInfo: [
                NSWorkspace.applicationUserInfoKey: otherApp
            ]))
            guard feedbackTimer == nil, findButton.actionFeedback == nil, findButton.toolTip == nil else { return false }
            show(layout, progress: nil, actions: actions)
        }

        backButton.performClick(nil)
        environmentChanged(Notification(name: NSWindow.willEnterFullScreenNotification))
        guard feedbackTimer == nil, backButton.actionFeedback == nil, backButton.toolTip == nil else { return false }

        // Reuse the slot with a different action and then hide it.
        let next = BarAction(id: "next", symbol: "chevron.right", title: "Next") { true }
        show(layout, progress: nil, actions: [find, next])
        guard backButton.toolTip == "Next" else { return false }
        backButton.performClick(nil)
        hideStrip()
        guard backButton.actionFeedback == nil, backButton.toolTip == nil,
              panels.allSatisfy({ !$0.isVisible }), feedbackTimer == nil else { return false }

        showCompactButtons(actions)
        guard let compact = compactButtons.first(where: { $0.isVisible && $0.button?.tag == 0 })?.button,
              compact.toolTip == "Find" else { return false }
        compact.performClick(nil)
        guard feedbackButton === compact, feedbackTimer != nil, compact.toolTip == "Find" else { return false }
        hideStrip()
        return compact.toolTip == nil && compact.contentTintColor == nil && feedbackTimer == nil
    }

    func verifyPlaybackUpdatesInPlace() -> Bool {
        let spans = [CGRect(x: 10, y: 45, width: 90, height: 30),
                     CGRect(x: 120, y: 45, width: 90, height: 30)]
        guard let layout = MenuBarGeometry.buttons(in: spans, count: 2, requireSplit: true) else { return false }
        let original = actionInvoked
        let wasOptionDown = optionDown
        defer {
            actionInvoked = original
            hideStrip()
            setOptionDown(wasOptionDown)
            refreshNow()
        }
        var executed: [String] = []
        actionInvoked = { action in
            if action.perform() { executed.append(action.title) }
        }
        let utility = BarAction(id: "sample", symbol: "circle", title: "Sample") { true }
        let pause = BarActions.playbackAction(paused: false) { true }
        let play = BarActions.playbackAction(paused: true) { true }
        show(layout, progress: nil, actions: [utility, pause])
        let version = layoutVersion
        guard let button = segments.last?.subviews.first as? NSButton else { return false }
        button.performClick(nil)
        setOptionDown(true)
        setSelection(1, position: 0.75)
        guard let tap = selectedAction() else { return false }
        replaceDisplayedAction(at: 1, with: play)
        tap()
        return version == layoutVersion && segments.last?.subviews.first === button
            && button.toolTip == "Play" && executed == ["Pause", "Play"]
    }

    func verifySplitPreservesControlsDuringRefresh() -> Bool {
        let spans = [CGRect(x: 10, y: 45, width: 90, height: 30),
                     CGRect(x: 120, y: 45, width: 90, height: 30)]
        guard let layout = MenuBarGeometry.buttons(in: spans, count: 2, requireSplit: true),
              let expanded = MenuBarGeometry.buttons(in: spans, count: 3, requireSplit: true)
        else { return false }
        let original = actionInvoked
        defer {
            actionInvoked = original
            hideStrip()
            refreshNow()
        }
        var executed: [String] = []
        actionInvoked = { _ = $0.perform() }
        let left = BarAction(id: "left", symbol: "1.circle", title: "Left") { true }
        let right = BarAction(id: "right", symbol: "2.circle", title: "Right") { true }
        show(layout, progress: nil, actions: [left, right])
        let originalViews = segments
        let version = layoutVersion
        guard let button = segments.last?.subviews.first as? NSButton else { return false }
        let sameRight = BarAction(id: right.id, symbol: right.symbol, title: right.title) {
            executed.append("updated")
            return true
        }
        show(layout, progress: nil, actions: [left, sameRight])
        guard layoutVersion == version, button.layer?.animation(forKey: "strip-icon") == nil else { return false }
        button.performClick(nil)

        let switchedRight = BarAction(id: "switched", symbol: "3.circle", title: "Switched") {
            executed.append("switched")
            return true
        }
        show(expanded, progress: nil, actions: [left, right, switchedRight])
        guard layoutVersion != version, originalViews.count == 2, segments.count == 2,
              zip(originalViews, segments).allSatisfy({ $0.0 === $0.1 }),
              segments.last?.subviews.first === button,
              panels.prefix(2).allSatisfy(\.isVisible),
              let screen = NSScreen.screens.first else { return false }
        button.performClick(nil)

        displayedScreenFrame = screen.frame
        guard retryTransientBounds(on: screen), panels.prefix(2).allSatisfy({
            $0.isVisible && $0.ignoresMouseEvents
        }) else { return false }
        show(expanded, progress: nil, actions: [left, right, switchedRight])
        return executed == ["updated", "switched"] && panels.prefix(2).allSatisfy {
            $0.isVisible && !$0.ignoresMouseEvents
        }
    }

    func verifyVideoTimelineContinuity() -> Bool {
        let spans = [CGRect(x: 20, y: 45, width: 80, height: 30),
                     CGRect(x: 160, y: 45, width: 80, height: 30)]
        guard let layout = MenuBarGeometry.timeline(in: spans, requireSplit: true) else { return false }
        let originalCallback = sliderActionFinished
        sliderActionFinished = nil
        defer {
            previewTimeline = false
            sliderActionFinished = originalCallback
            hideStrip()
            refreshNow()
        }
        previewTimeline = true
        show(layout, progress: 0.1)
        movePointer(in: layout, x: spans[0].maxX, commit: false)
        guard pointerProgress == 0.5 else { return false }
        movePointer(in: layout, x: 130, commit: false)
        guard pointerProgress == 0.5 else { return false }
        movePointer(in: layout, x: spans[1].minX, commit: false)
        guard pointerProgress == 0.5 else { return false }
        movePointer(in: layout, x: spans[1].midX, commit: true)
        return segments.count == 2 && committedProgress == 0.75 && pointerProgress == nil
            && MediaTimeline.isPlaybackLabel("Seek slider") && MediaTimeline.isPlaybackLabel("Playback position")
            && MediaTimeline.isPlaybackLabel("Audio progress")
            && MediaTimeline.isPlaybackLabel("Position", audioPlayer: true)
            && !MediaTimeline.isPlaybackLabel("Position")
            && !MediaTimeline.isPlaybackLabel("Volume progress", audioPlayer: true)
            && !MediaTimeline.isPlaybackLabel("Brightness")
            && MediaTimeline.parsePlayerTime("1:34") == 94
            && MediaTimeline.parsePlayerTime("1:03:24") == 3804
            && MediaTimeline.parsePlayerTime("1:99") == nil
    }

    private func showCompact(_ layout: StripLayout, progress: CGFloat?) {
        guard let slice = layout.slices.first else { return }
        if timelineEnabled, compactItem?.isVisible == true, let progress {
            compactView?.timelineHelp = systemSlider?.title ?? "Playback position"
            committedProgress = progress
            refreshProgress()
            return
        }
        let player = timeline
        hideStrip()
        timeline = player
        let item: NSStatusItem
        if let compactItem {
            item = compactItem
        } else {
            item = NSStatusBar.system.statusItem(withLength: layout.logicalWidth)
            compactItem = item
        }
        item.length = layout.logicalWidth
        item.isVisible = true
        guard let button = item.button else { return }
        timelineEnabled = progress != nil
        if let progress { committedProgress = progress }

        compactView?.removeFromSuperview()
        let view = StripSegmentView(slice: slice, logicalWidth: layout.logicalWidth,
                                    firstControl: 0, controls: progress == nil ? displayedActions : [],
                                    progress: progress)
        view.isDecorative = true
        button.target = self
        button.action = #selector(clickCompactSlider(_:))
        button.setAccessibilityLabel(systemSlider?.title ?? "Playback Position")
        if let systemSlider, progress != nil { view.timelineHelp = systemSlider.title }
        view.frame = CGRect(origin: .zero, size: CGSize(width: layout.logicalWidth, height: slice.frame.height))
        view.autoresizingMask = [.height]
        button.addSubview(view)
        compactView = view
        segments = [view]
        refreshSelection()
    }

    @objc private func clickCompactSlider(_ sender: NSStatusBarButton) {
        guard timelineEnabled, let window = sender.window, sender.bounds.width > 0 else { return }
        let point = sender.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        commitProgress(min(1, max(0, point.x / sender.bounds.width)), report: true)
        refreshProgress()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary]
        panel.level = .statusBar
        return panel
    }

    private func show(_ layout: StripLayout, progress: CGFloat?, actions: [BarAction] = []) {
        let availableViews = progress == nil && !timelineEnabled && displayedInlineLayout != nil ? segments : []
        let applicationPID = actionApplication?.processIdentifier
        let sameInteraction = !availableViews.isEmpty && displayedInlineLayout == layout
            && displayedApplicationPID == applicationPID && displayedActions.map(\.id) == actions.map(\.id)
        if !sameInteraction { hideStrip(keepingPanels: true) }
        displayedInlineLayout = layout
        displayedApplicationPID = applicationPID
        displayedActions = actions
        panels.dropFirst(layout.slices.count).forEach { $0.orderOut(nil) }
        timelineEnabled = progress != nil
        if let progress { committedProgress = progress }
        let version = layoutVersion
        segments.removeAll(keepingCapacity: true)
        for (index, slice) in layout.slices.enumerated() {
            if index == panels.count { panels.append(makePanel()) }
            let firstControl: Int
            let controls: [BarAction]
            if progress == nil {
                let unit = layout.logicalWidth / CGFloat(displayedActions.count)
                firstControl = Int((slice.logicalStart / unit).rounded())
                let count = Int((slice.frame.width / unit).rounded())
                controls = Array(displayedActions[firstControl..<(firstControl + count)])
            } else {
                firstControl = 0
                controls = []
            }
            let panel = panels[index]
            let view: StripSegmentView
            if index < availableViews.count {
                view = availableViews[index]
                view.updateControls(slice: slice, logicalWidth: layout.logicalWidth, firstControl: firstControl,
                                    controls: controls, animate: panel.isVisible)
            } else {
                view = StripSegmentView(slice: slice, logicalWidth: layout.logicalWidth,
                                        firstControl: firstControl, controls: controls, progress: progress)
            }
            if let systemSlider, progress != nil { view.timelineHelp = systemSlider.title }
            view.actionInvoked = { [weak self] action in
                guard let self, self.layoutVersion == version else { return }
                self.actionInvoked?(action)
            }
            view.pointerMoved = { [weak self] x, commit in
                guard let self, self.layoutVersion == version, self.timelineEnabled else { return }
                self.movePointer(in: layout, x: x, commit: commit)
            }
            segments.append(view)
            if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
            if panel.frame != slice.frame { panel.setFrame(slice.frame, display: false) }
            if panel.contentView !== view { panel.contentView = view }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
        refreshSelection()
        observeDisplayedPlayback()
    }

    private func movePointer(in layout: StripLayout, x: CGFloat, commit: Bool) {
        if let fraction = layout.fraction(atScreenX: x) {
            pointerProgress = fraction
        } else if x < (layout.slices.first?.frame.minX ?? x) {
            pointerProgress = 0
        } else if x > (layout.slices.last?.frame.maxX ?? x) {
            pointerProgress = 1
        }

        if commit {
            if let fraction = pointerProgress { commitProgress(fraction, report: true) }
            pointerProgress = nil
        }
        refreshProgress()
    }

    @discardableResult
    private func commitProgress(_ fraction: CGFloat, report: Bool = false) -> Bool {
        let title: String
        let accepted: Bool
        if let systemSlider {
            title = systemSlider.title
            accepted = systemSlider.set(fraction)
        } else if previewTimeline {
            title = "Timeline Preview"
            previewProgress = fraction
            accepted = true
        } else {
            title = "Playback Position"
            accepted = timeline?.seek(to: fraction) == true
        }
        if accepted { committedProgress = fraction }
        if report { sliderActionFinished?(title, accepted) }
        return accepted
    }
}
