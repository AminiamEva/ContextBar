import AppKit

final class LevelFeedback {
    private let panel: NSPanel
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let meter = NSProgressIndicator()
    private var dismissTimer: Timer?
    private var refreshTimer: Timer?

    init() {
        let frame = NSRect(x: 0, y: 0, width: 240, height: 66)
        panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let background = NSVisualEffectView(frame: frame)
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 14
        background.layer?.masksToBounds = true

        icon.frame = NSRect(x: 13, y: 21, width: 24, height: 24)
        icon.imageScaling = .scaleNone
        title.frame = NSRect(x: 46, y: 37, width: 81, height: 17)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        detail.frame = NSRect(x: 127, y: 37, width: 99, height: 17)
        detail.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        detail.alignment = .right
        detail.textColor = .secondaryLabelColor

        meter.frame = NSRect(x: 46, y: 14, width: 180, height: 12)
        meter.style = .bar
        meter.isIndeterminate = false
        meter.minValue = 0
        meter.maxValue = 1
        meter.controlSize = .small
        [icon, title, detail, meter].forEach { background.addSubview($0) }
        panel.contentView = background
    }

    func show(_ control: SystemSlider, accepted: Bool, attachedTo anchor: NSStatusBarButton) {
        guard let screen = anchor.window?.screen ?? NSScreen.main else { return }
        let bounds = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: bounds.maxX - panel.frame.width - 12,
                                    y: bounds.maxY - panel.frame.height - 10))
        let readLevel = { () -> CGFloat? in
            if control == .volume, AudioControls.isMuted == true { return 0 }
            return control.value
        }
        update(control, level: readLevel(), accepted: accepted)
        if !panel.isVisible { panel.orderFrontRegardless() }

        cancelTimers()
        if accepted {
            // Some displays and audio devices report the new level after the write returns.
            let timer = Timer(timeInterval: 0.15, repeats: false) { [weak self] timer in
                guard let self, self.refreshTimer === timer else { return }
                self.refreshTimer = nil
                self.update(control, level: readLevel(), accepted: true)
            }
            refreshTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        let timer = Timer(timeInterval: 1.25, repeats: false) { [weak self] timer in
            guard let self, self.dismissTimer === timer else { return }
            self.hide()
        }
        timer.tolerance = 0.12
        dismissTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func hide() {
        cancelTimers()
        panel.orderOut(nil)
    }

    private func cancelTimers() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        dismissTimer?.invalidate()
        dismissTimer = nil
    }

    private func update(_ control: SystemSlider, level: CGFloat?, accepted: Bool) {
        let label = control == .volume ? "Volume" : "Brightness"
        let symbol = control == .brightness ? "sun.max" : (level == 0 ? "speaker.slash" : "speaker.wave.2")
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.image = image?.withSymbolConfiguration(.init(pointSize: 17, weight: .medium)) ?? image
        title.stringValue = label
        detail.stringValue = accepted ? level.map { "\(Int(($0 * 100).rounded()))%" } ?? "Unavailable"
            : "Couldn’t adjust"
        meter.isHidden = level == nil
        meter.doubleValue = Double(level ?? 0)
        meter.setAccessibilityLabel(label)
    }

    static func verifyPresentation(attachedTo anchor: NSStatusBarButton) -> Bool {
        let feedback = LevelFeedback()
        feedback.update(.volume, level: 0.625, accepted: true)
        guard feedback.title.stringValue == "Volume", feedback.detail.stringValue == "63%",
              feedback.meter.doubleValue == 0.625, !feedback.meter.isHidden,
              feedback.panel.ignoresMouseEvents, !feedback.panel.canBecomeKey else { return false }
        feedback.update(.brightness, level: nil, accepted: false)
        guard feedback.title.stringValue == "Brightness", feedback.detail.stringValue == "Couldn’t adjust",
              feedback.meter.isHidden else { return false }

        guard anchor.window?.screen != nil || NSScreen.main != nil else { return true }
        defer { feedback.hide() }
        feedback.show(.volume, accepted: true, attachedTo: anchor)
        guard feedback.panel.isVisible, let refresh = feedback.refreshTimer,
              let dismiss = feedback.dismissTimer else { return false }
        feedback.show(.brightness, accepted: true, attachedTo: anchor)
        guard !refresh.isValid, !dismiss.isValid, let current = feedback.dismissTimer else { return false }
        feedback.hide()
        return !current.isValid && feedback.refreshTimer == nil
            && feedback.dismissTimer == nil && !feedback.panel.isVisible
    }
}
