import AppKit
import CoreGraphics
import Geometry

final class StripSegmentView: NSView {
    private let slice: StripSlice
    private let logicalWidth: CGFloat
    private let firstControl: Int
    private let images: [NSImageView]
    private var currentProgress: CGFloat?
    private var pointerTracking = false
    var pointerMoved: ((CGFloat, Bool) -> Void)?

    init(slice: StripSlice, logicalWidth: CGFloat, firstControl: Int,
         controls: [(String, String)], progress: CGFloat?) {
        self.slice = slice
        self.logicalWidth = logicalWidth
        self.firstControl = firstControl
        self.currentProgress = progress
        images = controls.map { symbol, label in
            let view = NSImageView()
            view.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
            view.imageScaling = .scaleNone
            view.toolTip = label
            return view
        }
        super.init(frame: CGRect(origin: .zero, size: slice.frame.size))
        images.forEach { addSubview($0) }
        toolTip = progress == nil ? nil : "Playback position"
    }

    required init?(coder: NSCoder) { nil }

    func setSelection(_ index: Int?, optionDown: Bool) {
        for (offset, icon) in images.enumerated() {
            icon.contentTintColor = index == firstControl + offset ? .controlAccentColor
                : optionDown ? .labelColor : .secondaryLabelColor
        }
    }

    func setProgress(_ progress: CGFloat) {
        guard progress != currentProgress else { return }
        currentProgress = progress
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        guard !images.isEmpty else { return }
        let width = bounds.width / CGFloat(images.count)
        for (index, icon) in images.enumerated() {
            icon.frame = CGRect(x: CGFloat(index) * width, y: 0, width: width, height: bounds.height)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let currentProgress {
            drawTimeline(currentProgress)
        } else {
            let width = bounds.width / CGFloat(max(1, images.count))
            NSColor.labelColor.withAlphaComponent(0.055).setFill()
            for index in images.indices {
                let cell = CGRect(x: CGFloat(index) * width, y: 0, width: width, height: bounds.height)
                NSBezierPath(roundedRect: cell.insetBy(dx: 1.5, dy: 3), xRadius: 5, yRadius: 5).fill()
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
