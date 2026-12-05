import AppKit
import CoreGraphics
import Geometry

final class StripSegmentView: NSView {
    private let slice: StripSlice
    private let logicalWidth: CGFloat
    private let firstControl: Int
    private let buttons: [NSButton]
    private let actions: [BarAction]
    private var currentProgress: CGFloat?
    private var activeControl: Int?
    private var feedback: (index: Int, accepted: Bool)?
    private var feedbackReset: DispatchWorkItem?
    private var pointerTracking = false
    var actionInvoked: ((BarAction) -> Void)?
    var isDecorative = false
    var pointerMoved: ((CGFloat, Bool) -> Void)?

    init(slice: StripSlice, logicalWidth: CGFloat, firstControl: Int,
         controls: [BarAction], progress: CGFloat?) {
        self.slice = slice
        self.logicalWidth = logicalWidth
        self.firstControl = firstControl
        self.currentProgress = progress
        actions = controls
        buttons = controls.enumerated().map { index, action in
            let button = StripButton()
            button.title = ""
            button.isBordered = false
            button.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: action.title)?
                .withSymbolConfiguration(.init(pointSize: min(18, max(13, slice.frame.height * 0.53)), weight: .medium))
            button.imageScaling = .scaleNone
            button.toolTip = action.title
            button.setAccessibilityLabel(action.title)
            button.tag = index
            return button
        }
        super.init(frame: CGRect(origin: .zero, size: slice.frame.size))
        buttons.forEach { button in
            button.target = self
            button.action = #selector(invoke(_:))
            addSubview(button)
        }
        needsLayout = true
        toolTip = progress == nil ? nil : "Playback position"
    }

    required init?(coder: NSCoder) { nil }

    func setSelection(_ index: Int?, optionDown: Bool) {
        let active = index.map { $0 - firstControl }
        if activeControl != active {
            activeControl = active
            if !buttons.isEmpty { needsDisplay = true }
        }
        for (offset, icon) in buttons.enumerated() {
            icon.contentTintColor = index == firstControl + offset ? .controlAccentColor
                : optionDown ? .labelColor : .secondaryLabelColor
        }
    }

    func flash(actionID: String, accepted: Bool) {
        guard let index = actions.firstIndex(where: { $0.id == actionID }) else { return }
        feedbackReset?.cancel()
        feedback = (index, accepted)
        needsDisplay = true
        let reset = DispatchWorkItem { [weak self] in
            self?.feedback = nil
            self?.needsDisplay = true
        }
        feedbackReset = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: reset)
    }

    func setProgress(_ progress: CGFloat) {
        guard progress != currentProgress else { return }
        currentProgress = progress
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        guard !buttons.isEmpty else { return }
        let width = bounds.width / CGFloat(buttons.count)
        for (index, icon) in buttons.enumerated() {
            icon.frame = CGRect(x: CGFloat(index) * width, y: 0, width: width, height: max(0, bounds.height - 2))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let currentProgress {
            drawTimeline(currentProgress)
        } else {
            let width = bounds.width / CGFloat(max(1, buttons.count))
            for index in buttons.indices {
                let tint: NSColor
                if let feedback, feedback.index == index {
                    tint = (feedback.accepted ? NSColor.controlAccentColor : .systemOrange).withAlphaComponent(0.38)
                } else {
                    tint = activeControl == index ? NSColor.controlAccentColor.withAlphaComponent(0.22)
                        : NSColor.labelColor.withAlphaComponent(0.085)
                }
                tint.setFill()
                let cell = CGRect(x: CGFloat(index) * width, y: 0, width: width, height: bounds.height)
                NSBezierPath(roundedRect: cell.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6).fill()
            }
        }
    }

    private func drawTimeline(_ fraction: CGFloat) {
        let track = CGRect(x: -slice.logicalStart, y: bounds.midY - 2, width: logicalWidth, height: 4)
        let path = NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSColor.labelColor.withAlphaComponent(0.19).setFill()
        track.fill()
        let position = track.minX + fraction * track.width
        NSColor.controlAccentColor.setFill()
        CGRect(x: track.minX, y: track.minY, width: position - track.minX, height: track.height).fill()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.controlAccentColor.setFill()
        let thumbX = min(track.maxX - 3, max(track.minX + 3, position))
        NSBezierPath(ovalIn: CGRect(x: thumbX - 3, y: bounds.midY - 3, width: 6, height: 6)).fill()
    }

    @objc private func invoke(_ sender: NSButton) {
        actionInvoked?(actions[sender.tag])
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isDecorative ? nil : super.hitTest(point)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { currentProgress != nil }

    override func mouseDown(with event: NSEvent) {
        pointerTracking = currentProgress != nil && pointerMoved != nil
        forward(event, commit: false)
    }

    override func mouseDragged(with event: NSEvent) {
        forward(event, commit: false)
    }

    override func mouseUp(with event: NSEvent) {
        forward(event, commit: true)
        pointerTracking = false
    }

    private func forward(_ event: NSEvent, commit: Bool) {
        guard pointerTracking, let window else { return }
        pointerMoved?(window.convertPoint(toScreen: event.locationInWindow).x, commit)
    }
}


private final class StripButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
