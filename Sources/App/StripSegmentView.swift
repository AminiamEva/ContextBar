import AppKit
import CoreGraphics
import Geometry
import QuartzCore

final class StripSegmentView: NSView {
    private var slice: StripSlice
    private var logicalWidth: CGFloat
    private var firstControl: Int
    private var buttons: [StripButton] = []
    private var actions: [BarAction] = []
    private var currentProgress: CGFloat?
    private var activeControl: Int?
    private var pointerTracking = false
    private var pointerInside = false
    private var tracking: NSTrackingArea?
    var actionInvoked: ((BarAction) -> Void)?
    var isDecorative = false
    var pointerMoved: ((CGFloat, Bool) -> Void)?

    init(slice: StripSlice, logicalWidth: CGFloat, firstControl: Int,
         controls: [BarAction], progress: CGFloat?) {
        self.slice = slice
        self.logicalWidth = logicalWidth
        self.firstControl = firstControl
        self.currentProgress = progress
        super.init(frame: CGRect(origin: .zero, size: slice.frame.size))
        updateControls(slice: slice, logicalWidth: logicalWidth, firstControl: firstControl,
                       controls: controls, animate: false)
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
            let tint: NSColor = index == firstControl + offset ? .controlAccentColor
                : optionDown ? .labelColor : .secondaryLabelColor
            if icon.contentTintColor != tint { icon.contentTintColor = tint }
        }
    }

    func updateControls(slice: StripSlice, logicalWidth: CGFloat, firstControl: Int,
                        controls: [BarAction], animate: Bool) {
        let geometryChanged = self.slice.frame.size != slice.frame.size || controls.count != buttons.count
        let oldPointSize = iconPointSize(height: self.slice.frame.height)
        let pointSize = iconPointSize(height: slice.frame.height)
        self.slice = slice
        self.logicalWidth = logicalWidth
        self.firstControl = firstControl

        while buttons.count > controls.count {
            buttons.removeLast().removeFromSuperview()
        }

        for (index, action) in controls.enumerated() {
            if index < buttons.count {
                buttons[index].presentStripAction(action, replacing: actions[index], size: pointSize,
                                                  sizeChanged: pointSize != oldPointSize, animate: animate)
            } else {
                let button = StripButton()
                button.tag = index
                button.target = self
                button.action = #selector(invoke(_:))
                button.isBordered = false
                button.imageScaling = .scaleNone
                button.wantsLayer = true
                button.presentStripAction(action, replacing: nil, size: pointSize, animate: false)
                buttons.append(button)
                addSubview(button)
            }
        }

        actions = controls
        if geometryChanged {
            needsLayout = true
            needsDisplay = true
        }
    }

    private func iconPointSize(height: CGFloat) -> CGFloat { min(18, max(13, height * 0.53)) }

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
            icon.frame = CGRect(x: CGFloat(index) * width, y: bounds.minY, width: width, height: bounds.height)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let currentProgress {
            drawTimeline(currentProgress)
        } else {
            let width = bounds.width / CGFloat(max(1, buttons.count))
            for index in buttons.indices {
                let tint = activeControl == index ? NSColor.controlAccentColor.withAlphaComponent(0.22)
                    : NSColor.labelColor.withAlphaComponent(0.085)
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
        let radius: CGFloat = pointerTracking ? 5.5 : pointerInside ? 4.5 : 3
        let thumbX = min(track.maxX - radius, max(track.minX + radius, position))
        NSBezierPath(ovalIn: CGRect(x: thumbX - radius, y: bounds.midY - radius,
                                    width: radius * 2, height: radius * 2)).fill()
    }

    @objc private func invoke(_ sender: NSButton) {
        guard actions.indices.contains(sender.tag) else { return }
        actionInvoked?(actions[sender.tag])
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isDecorative ? nil : super.hitTest(point)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { currentProgress != nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking {
            removeTrackingArea(tracking)
            self.tracking = nil
        }
        guard currentProgress != nil, !isDecorative else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        pointerInside = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        pointerInside = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        pointerTracking = currentProgress != nil && pointerMoved != nil
        needsDisplay = true
        forward(event, commit: false)
    }

    override func mouseDragged(with event: NSEvent) {
        forward(event, commit: false)
    }

    override func mouseUp(with event: NSEvent) {
        forward(event, commit: true)
        pointerTracking = false
        needsDisplay = true
    }

    private func forward(_ event: NSEvent, commit: Bool) {
        guard pointerTracking, let window else { return }
        pointerMoved?(window.convertPoint(toScreen: event.locationInWindow).x, commit)
    }
}


private final class StripButton: NSButton {
    private var tracking: NSTrackingArea?
    private var hovering = false
    private var pressing = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        pressing = true
        needsDisplay = true
        displayIfNeeded()
        super.mouseDown(with: event)
        pressing = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovering || pressing {
            let color = pressing ? NSColor.controlAccentColor.withAlphaComponent(0.31)
                : NSColor.labelColor.withAlphaComponent(0.12)
            color.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6).fill()
        }
        super.draw(dirtyRect)
    }
}


extension NSButton {
    func presentStripAction(_ action: BarAction, replacing previous: BarAction?, size: CGFloat,
                            sizeChanged: Bool = false, animate: Bool) {
        if previous?.title != action.title {
            toolTip = action.title
            setAccessibilityLabel(action.title)
        }
        let iconChanged = previous?.symbol != action.symbol
        guard iconChanged || sizeChanged || (image == nil && previous?.title != action.title) else { return }

        if iconChanged, previous != nil, animate, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            if !wantsLayer { wantsLayer = true }
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.13
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer?.add(fade, forKey: "strip-icon")
        } else {
            layer?.removeAnimation(forKey: "strip-icon")
        }

        image = action.icon(size: size, weight: .medium)
        title = image == nil ? String(action.title.prefix(2)) : ""
    }
}
