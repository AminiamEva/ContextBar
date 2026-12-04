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
    private var timeline: MediaTimeline?
    private var focusObserver: FocusObserver?
    private var timelineEnabled = false
    private var previewTimeline = false
    private(set) var systemSlider: SystemSlider?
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
    private var sessionActive = true
    private var sleeping = false
    private var optionDown = false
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

    var trackpadControlCount: Int {
        if compactItem?.isVisible == true,
           compactView?.window?.occlusionState.contains(.visible) != true { return 0 }
        if hasCompactButtons, !compactButtons.contains(where: {
            $0.isVisible && $0.button?.window?.occlusionState.contains(.visible) == true
        }) { return 0 }
        return timelineEnabled ? 1 : displayedActions.count
    }

    private var hasCompactButtons: Bool { compactButtons.contains { $0.isVisible } }

    var hasCompactControls: Bool {
        hasCompactButtons || (compactItem?.isVisible == true && compactView != nil)
    }
    var layoutDidInvalidate: (() -> Void)?
    var actionInvoked: ((BarAction) -> Void)?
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
        if let window = anchor.window {
            notifications.addObserver(self, selector: #selector(environmentChanged(_:)), name: NSWindow.didMoveNotification, object: window)
            notifications.addObserver(self, selector: #selector(environmentChanged(_:)), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        invalidate()
    }

    func invalidate() {
        hideStrip()
        refreshTimer?.invalidate()
        refreshTimer = nil
        guard sessionActive, !sleeping else {
            statusMessage = "Menu bar display paused."
            return
        }
        refreshTimer = Timer.scheduledTimer(timeInterval: 0.15, target: self,
                                            selector: #selector(update(_:)), userInfo: nil, repeats: false)
    }

    func refreshNow() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        hideStrip()
        updateLayout()
    }

    func setPreviewTimeline(_ enabled: Bool) {
        previewTimeline = enabled
        if enabled {
            previewProgress = 0.42
            systemSlider = nil
        }
        refreshNow()
    }

    func setSystemSlider(_ slider: SystemSlider?) {
        systemSlider = slider
        previewTimeline = false
        refreshNow()
    }

    func setOptionDown(_ down: Bool) {
        optionDown = down
        if !down {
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
        guard optionDown else { return nil }
        let version = layoutVersion
        if timelineEnabled, let fraction = touchProgress {
            return { [weak self] in
                guard let self, self.layoutVersion == version else { return }
                self.commitProgress(fraction)
                if self.systemSlider != nil {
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
            guard let self, self.layoutVersion == version else { return }
            self.actionInvoked?(action)
        }
    }

    func finishTrackpadDrag() {
        guard draggingSystemSlider else { return }
        draggingSystemSlider = false
        if let pendingSystemAdjustment { commitProgress(pendingSystemAdjustment) }
        pendingSystemAdjustment = nil
        refreshProgress()
    }

    private func refreshSelection() {
        segments.forEach { $0.setSelection(selection, optionDown: optionDown) }
        for item in compactButtons where item.isVisible {
            guard let button = item.button else { continue }
            button.contentTintColor = button.tag == selection ? .controlAccentColor : nil
        }
    }

    private func refreshProgress() {
        guard timelineEnabled else { return }
        let value = pointerProgress ?? touchProgress ?? committedProgress
        segments.forEach { $0.setProgress(value) }
    }

    private func hideStrip() {
        layoutDidInvalidate?()
        panels.forEach { $0.orderOut(nil) }
        compactItem?.isVisible = false
        compactButtons.forEach { $0.isVisible = false }
        draggingSystemSlider = false
        pendingSystemAdjustment = nil
        selection = nil
        timeline = nil
        displayedActions.removeAll(keepingCapacity: true)
        timelineEnabled = false
        touchProgress = nil
        pointerProgress = nil
        layoutVersion += 1
    }

    @objc private func environmentChanged(_ notification: Notification) {
        if notification.name == NSWorkspace.didActivateApplicationNotification,
           NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() { return }
        if hasCompactControls,
           notification.name == NSWindow.didMoveNotification
             || notification.name == NSWindow.didChangeOcclusionStateNotification { return }
        invalidate()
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

    private func updateLayout() {
        guard sessionActive, !sleeping else {
            statusMessage = "Menu bar display paused."
            return
        }
        guard enabled else {
            focusObserver = nil
            statusMessage = "Inline controls are hidden. Actions are available in the ContextBar menu."
            return
        }
        let frontmost = NSWorkspace.shared.frontmostApplication
        statusMessage = "Accessibility is required to locate the app menus."
        var usingInline = false
        defer {
            if !usingInline { showCompact(for: frontmost) }
        }
        guard AXIsProcessTrusted() else {
            focusObserver = nil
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
            observer.changed = { [weak self] in self?.invalidate() }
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
        } else if screen.safeAreaInsets.top > 0 {
            statusMessage = "The display reports an obstruction but its exact edges are unavailable."
            return
        }

        guard let menus = MenuBarBounds.applicationRects(pid: frontmost.processIdentifier, desktopTop: desktopTop,
                                                        bar: bar, rightLimit: cutout?.minX ?? anchorFrame.minX),
              menus.contains(where: { $0.intersects(bar) })
        else {
            statusMessage = "Could not read the front app's menu bounds."
            return
        }
        let items = MenuBarBounds.statusRects(anchorWindow: anchorWindow.windowNumber, anchorFrame: anchorFrame,
                                             menuBar: bar, desktopTop: desktopTop)
        guard !items.isEmpty else {
            statusMessage = "Could not read the system status item bounds."
            return
        }

        let spans = MenuBarGeometry.availableSpans(in: bar, after: menus, before: items, excluding: cutout)
        if let layout = MenuBarGeometry.timeline(in: spans) {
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
            if let player = MediaTimeline.find(in: frontmost), let progress = player.progress {
                observeTimeline(player)
                show(layout, progress: progress)
                usingInline = true
                statusMessage = "Playback timeline. Drag it to seek."
                return
            }
        }

        let context = BarActions.context(for: frontmost)
        let pinned = Array((pinnedActions?() ?? []).prefix(2))
        let available = Array(context.prefix(2)) + pinned + BarActions.system() + Array(context.dropFirst(2))
        for count in stride(from: min(7, available.count), through: 1, by: -1) {
            if let layout = MenuBarGeometry.buttons(in: spans, count: count) {
                displayedActions = Array(available.prefix(count))
                show(layout, progress: nil)
                usingInline = true
                statusMessage = previewTimeline ? "There is not enough room for a timeline."
                    : layout.slices.count == 2 ? "Controls are displayed on both sides of the cutout."
                    : "Controls are displayed in one available menu bar area."
                return
            }
        }
        statusMessage = "There is not enough room for inline controls. Open the ContextBar menu for actions."
    }

    private func observeTimeline(_ player: MediaTimeline) {
        timeline = player
        player.didChange = { [weak self, weak player] in
            guard let self, let player, self.timeline === player, let progress = player.progress
            else { return }
            self.committedProgress = progress
            self.refreshProgress()
        }
    }

    private func showCompact(for app: NSRunningApplication?) {
        let height = NSStatusBar.system.thickness
        let rect = CGRect(x: 0, y: 0, width: 146, height: height)
        if let layout = MenuBarGeometry.timeline(in: [rect]) {
            if let systemSlider, let value = systemSlider.value {
                showCompact(layout, progress: value)
                statusMessage = "\(systemSlider.title) is in the compact menu bar strip."
                return
            }
            if previewTimeline {
                showCompact(layout, progress: previewProgress)
                statusMessage = "Timeline preview is in the compact menu bar strip."
                return
            }
            if AXIsProcessTrusted(), let app, let player = MediaTimeline.find(in: app), let progress = player.progress {
                observeTimeline(player)
                showCompact(layout, progress: progress)
                statusMessage = "Playback timeline is in the compact menu bar strip."
                return
            }
        }

        let pinned = Array((pinnedActions?() ?? []).prefix(1))
        let actions = Array((BarActions.context(for: app).prefix(2) + pinned + BarActions.system()).prefix(3))
        let reason = statusMessage
        showCompactButtons(actions)
        statusMessage = "Compact controls. Split layout: " + reason
    }

    private func showCompactButtons(_ actions: [BarAction]) {
        displayedActions = actions
        timelineEnabled = false
        segments.removeAll(keepingCapacity: true)
        compactButtonActions = actions
        while compactButtons.count < actions.count {
            compactButtons.append(NSStatusBar.system.statusItem(withLength: 44))
        }
        for (slot, item) in compactButtons.enumerated() {
            item.isVisible = slot < actions.count
            guard item.isVisible, let button = item.button else { continue }
            let index = actions.count - 1 - slot
            let action = actions[index]
            button.tag = index
            button.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: action.title)?
                .withSymbolConfiguration(.init(pointSize: 20, weight: .semibold))
            button.imageScaling = .scaleNone
            button.toolTip = action.title
            button.setAccessibilityLabel(action.title)
            button.target = self
            button.action = #selector(performCompactAction(_:))
        }
        refreshSelection()
    }

    @objc private func performCompactAction(_ button: NSStatusBarButton) {
        guard compactButtonActions.indices.contains(button.tag) else { return }
        actionInvoked?(compactButtonActions[button.tag])
    }

    func verifyCompactButtonDispatch() -> Bool {
        hideStrip()
        let original = actionInvoked
        var invoked: String?
        actionInvoked = { invoked = $0.id }
        defer {
            actionInvoked = original
            refreshNow()
        }
        showCompactButtons([BarAction(id: "compact-test", symbol: "speaker.wave.2", title: "Test") { true }])
        compactButtons.first?.button?.performClick(nil)
        return invoked == "compact-test"
    }

    private func showCompact(_ layout: StripLayout, progress: CGFloat?) {
        guard let slice = layout.slices.first else { return }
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
        if let systemSlider, progress != nil { view.toolTip = systemSlider.title }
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
        commitProgress(min(1, max(0, point.x / sender.bounds.width)))
        refreshProgress()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary]
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) - 1)
        return panel
    }

    private func show(_ layout: StripLayout, progress: CGFloat?) {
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
            let view = StripSegmentView(slice: slice, logicalWidth: layout.logicalWidth,
                                        firstControl: firstControl, controls: controls, progress: progress)
            if let systemSlider, progress != nil { view.toolTip = systemSlider.title }
            view.actionInvoked = { [weak self] action in
                guard let self, self.layoutVersion == version else { return }
                self.actionInvoked?(action)
            }
            view.pointerMoved = { [weak self] x, commit in
                guard let self, self.layoutVersion == version, self.timelineEnabled else { return }
                self.movePointer(in: layout, x: x, commit: commit)
            }
            segments.append(view)
            let panel = panels[index]
            panel.ignoresMouseEvents = false
            panel.setFrame(slice.frame, display: false)
            panel.contentView = view
            panel.orderFrontRegardless()
        }
        refreshSelection()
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
            if let fraction = pointerProgress { commitProgress(fraction) }
            pointerProgress = nil
        }
        refreshProgress()
    }

    private func commitProgress(_ fraction: CGFloat) {
        if let systemSlider, systemSlider.set(fraction) {
            committedProgress = fraction
        } else if previewTimeline {
            previewProgress = fraction
            committedProgress = fraction
        } else if timeline?.seek(to: fraction) == true {
            committedProgress = fraction
        }
    }
}
