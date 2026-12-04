import AppKit
import ApplicationServices
import CoreGraphics
import Geometry

final class MenuBarOverlay: NSObject {
    private let anchor: NSStatusBarButton
    private var panels: [NSPanel] = []
    private var segments: [StripSegmentView] = []
    private var timeline: MediaTimeline?
    private var focusObserver: FocusObserver?
    private var timelineEnabled = false
    private var previewTimeline = false
    private var previewProgress: CGFloat = 0.42
    private var touchProgress: CGFloat?
    private var pointerProgress: CGFloat?
    private var committedProgress: CGFloat = 0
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

    var trackpadControlCount: Int { timelineEnabled ? 1 : displayedActions.count }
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
        if enabled { previewProgress = 0.42 }
        refreshNow()
    }

    func setOptionDown(_ down: Bool) {
        optionDown = down
        if !down {
            selection = nil
            touchProgress = nil
            refreshProgress()
        }
        refreshSelection()
    }

    func setSelection(_ index: Int?, position: Float?) {
        if timelineEnabled {
            touchProgress = position.map { CGFloat($0) }
            refreshProgress()
        } else if index != selection {
            selection = index
            refreshSelection()
        }
    }

    private func refreshSelection() {
        segments.forEach { $0.setSelection(selection, optionDown: optionDown) }
    }

    private func refreshProgress() {
        guard timelineEnabled else { return }
        let value = pointerProgress ?? touchProgress ?? committedProgress
        segments.forEach { $0.setProgress(value) }
    }

    private func hideStrip() {
        panels.forEach { $0.orderOut(nil) }
        timeline = nil
        displayedActions.removeAll(keepingCapacity: true)
        timelineEnabled = false
        touchProgress = nil
        pointerProgress = nil
        layoutVersion += 1
    }

    @objc private func environmentChanged(_ notification: Notification) {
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
        guard AXIsProcessTrusted() else {
            focusObserver = nil
            statusMessage = "Open Accessibility Settings and enable ContextBar so it can find space in the menu bar."
            return
        }
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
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

        let barHeight = screen.frame.maxY - screen.visibleFrame.maxY
        let nominalHeight = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
        guard barHeight >= NSStatusBar.system.thickness - 2, barHeight <= nominalHeight + 2,
              barHeight > 0
        else {
            statusMessage = "The system menu bar is hidden or its bounds could not be confirmed."
            return
        }

        let bar = CGRect(x: screen.frame.minX, y: screen.frame.maxY - barHeight,
                         width: screen.frame.width, height: barHeight)
        guard let menus = MenuBarBounds.applicationRects(pid: frontmost.processIdentifier, desktopTop: desktopTop),
              menus.contains(where: { $0.intersects(bar) })
        else {
            statusMessage = "The active app menu bounds could not be read. Switch to Finder and click Refresh."
            return
        }
        guard let items = MenuBarBounds.statusRects(anchorWindow: anchorWindow.windowNumber,
                                                    menuBar: bar, desktopTop: desktopTop)
        else {
            statusMessage = "The system status item bounds could not be confirmed."
            return
        }

        var cutout: CGRect?
        if screen.safeAreaInsets.top > 0 {
            guard let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
                  right.minX > left.maxX
            else {
                statusMessage = "The display cutout bounds could not be confirmed."
                return
            }
            cutout = CGRect(x: left.maxX, y: bar.minY,
                            width: right.minX - left.maxX, height: bar.height)
        }

        let spans = MenuBarGeometry.availableSpans(in: bar, after: menus, before: items, excluding: cutout)
        if let layout = MenuBarGeometry.timeline(in: spans) {
            if previewTimeline {
                show(layout, progress: previewProgress)
                statusMessage = "Timeline preview. Drag it or hold Option and slide along the top of the trackpad."
                return
            }
            if let player = MediaTimeline.find(in: frontmost), let progress = player.progress {
                timeline = player
                player.didChange = { [weak self, weak player] in
                    guard let self, let player, self.timeline === player, let progress = player.progress
                    else { return }
                    self.committedProgress = progress
                    self.refreshProgress()
                }
                show(layout, progress: progress)
                statusMessage = "Playback timeline. Drag it to seek."
                return
            }
        }

        let context = BarActions.context(for: frontmost)
        let pinned = Array((pinnedActions?() ?? []).prefix(2))
        let available = Array(context.prefix(3)) + pinned + BarActions.system() + Array(context.dropFirst(3))
        for count in stride(from: min(5, available.count), through: 1, by: -1) {
            if let layout = MenuBarGeometry.buttons(in: spans, count: count) {
                displayedActions = Array(available.prefix(count))
                show(layout, progress: nil)
                statusMessage = previewTimeline ? "There is not enough room for a timeline."
                    : "Click a menu bar control, or open the ContextBar menu for more actions."
                return
            }
        }
        statusMessage = "There is not enough room for inline controls. Open the ContextBar menu for actions."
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
            if let fraction = pointerProgress {
                if previewTimeline {
                    previewProgress = fraction
                    committedProgress = fraction
                } else if timeline?.seek(to: fraction) == true {
                    committedProgress = fraction
                }
            }
            pointerProgress = nil
        }
        refreshProgress()
    }
}
