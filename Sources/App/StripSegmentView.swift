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

    func setSelection(_ index: Int?) {
        for (offset, button) in buttons.enumerated() {
            button.isTrackpadSelected = index == firstControl + offset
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
                button.contentTintColor = StripPalette.ink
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
        if let currentProgress { drawTimeline(currentProgress) }
    }

    private func drawTimeline(_ fraction: CGFloat) {
        let tray = CGRect(x: bounds.minX, y: bounds.midY - 7, width: bounds.width, height: 14)
        StripPalette.surface.setFill()
        NSBezierPath(roundedRect: tray, xRadius: 5, yRadius: 5).fill()
        let track = CGRect(x: -slice.logicalStart, y: bounds.midY - 2, width: logicalWidth, height: 4)
        let path = NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        StripPalette.rail.setFill()
        track.fill()
        let position = track.minX + fraction * track.width
        StripPalette.ink.setFill()
        CGRect(x: track.minX, y: track.minY, width: position - track.minX, height: track.height).fill()
        NSGraphicsContext.restoreGraphicsState()

        StripPalette.ink.setFill()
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


// The overlay sits over the desktop, where the wallpaper can be lighter than the app’s appearance.
enum StripPalette {
    static let ink = NSColor(srgbRed: 0.09, green: 0.10, blue: 0.11, alpha: 1)
    static let surface = NSColor(srgbRed: 0.92, green: 0.91, blue: 0.93, alpha: 1)
    static let outline = NSColor(srgbRed: 0.69, green: 0.68, blue: 0.73, alpha: 1)
    static let hover = NSColor(srgbRed: 0.86, green: 0.85, blue: 0.89, alpha: 1)
    static let selected = NSColor(srgbRed: 0.80, green: 0.85, blue: 0.94, alpha: 1)
    static let pressed = NSColor(srgbRed: 0.73, green: 0.78, blue: 0.89, alpha: 1)
    static let rail = NSColor(srgbRed: 0.45, green: 0.45, blue: 0.51, alpha: 1)
}

private final class StripButton: NSButton {
    var isTrackpadSelected = false {
        didSet { if oldValue != isTrackpadSelected { needsDisplay = true } }
    }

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
        let fill = pressing ? StripPalette.pressed
            : isTrackpadSelected ? StripPalette.selected
            : hovering ? StripPalette.hover : StripPalette.surface
        let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6)
        fill.setFill()
        background.fill()
        StripPalette.outline.setStroke()
        background.lineWidth = 0.7
        background.stroke()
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
        if self is StripButton {
            if let image {
                image.isTemplate = true
            } else {
                attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: StripPalette.ink])
            }
        }
    }
}
