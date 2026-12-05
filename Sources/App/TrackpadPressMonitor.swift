import AppKit
import ApplicationServices
import CoreGraphics
import TrackpadInput

final class TrackpadPressMonitor {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var buttons = TrackpadPressPair()
    private var armed = false
    private var drainTimer: Timer?
    var acceptsUnmarkedPress = false
    var claimTaggedTapEvent: (() -> Bool)?
    var unverifiedPress: (() -> Void)?
    var pressEnded: (() -> Void)?
    var prepareAction: (() -> (() -> Void)?)?

    deinit { removeTap() }

    func arm() -> Bool {
        if let tap, CGEvent.tapIsEnabled(tap: tap) {
            armed = true
            return true
        }
        guard AXIsProcessTrusted() else { return false }
        removeTap()
        let mask = [CGEventType.leftMouseDown, .leftMouseUp, .leftMouseDragged]
            .reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: trackpadPressCallback, userInfo: context),
              let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        else { return false }

        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        armed = CGEvent.tapIsEnabled(tap: tap)
        return armed
    }

    func disarm() {
        armed = false
        if !buttons.isPaired { removeTap() }
    }

    private func removeTap() {
        drainTimer?.invalidate()
        drainTimer = nil
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
        buttons = TrackpadPressPair()
    }

    fileprivate func consume(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            armed = false
            if buttons.isPaired, let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            } else {
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.armed, !self.buttons.isPaired else { return }
                    self.removeTap()
                }
            }
            return false
        case .leftMouseDown:
            guard armed, !buttons.isPaired,
                  event.flags.contains(.maskAlternate),
                  event.flags.intersection([.maskCommand, .maskControl, .maskShift]).isEmpty else { return false }
            let appKitEvent = NSEvent(cgEvent: event)
            let touch = event.getIntegerValueField(.mouseEventSubtype) == Int64(NSEvent.EventSubtype.touch.rawValue)
                || appKitEvent?.subtype == .touch
            guard touch || acceptsUnmarkedPress else {
                DispatchQueue.main.async { [weak self] in self?.unverifiedPress?() }
                return false
            }
            let number = eventNumber(event, appKitEvent: appKitEvent)
            guard number >= 0 else { return false }
            if touch, claimTaggedTapEvent?() == true, buttons.begin(number: number) {
                watchForLostRelease()
                return true
            }
            guard let action = prepareAction?(), buttons.begin(number: number) else { return false }

            watchForLostRelease()
            DispatchQueue.main.async { action() }
            return true
        case .leftMouseUp, .leftMouseDragged:
            let number = eventNumber(event)
            if type == .leftMouseDragged { return buttons.matches(number: number) }
            guard buttons.end(number: number) else { return false }
            drainTimer?.invalidate()
            drainTimer = nil
            DispatchQueue.main.async { [weak self] in self?.pressEnded?() }
            if !armed {
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.armed, !self.buttons.isPaired else { return }
                    self.removeTap()
                }
            }
            return true
        default:
            return false
        }
    }

    static func verifyPressDispatch() -> Bool {
        let monitor = TrackpadPressMonitor()
        guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                                 mouseCursorPosition: .zero, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
                               mouseCursorPosition: .zero, mouseButton: .left) else { return false }
        down.flags = .maskAlternate
        down.setIntegerValueField(.mouseEventNumber, value: 41)
        up.setIntegerValueField(.mouseEventNumber, value: 41)
        var preparations = 0
        monitor.prepareAction = {
            preparations += 1
            return {}
        }
        monitor.armed = true
        guard !monitor.consume(type: .leftMouseDown, event: down), preparations == 0 else { return false }
        monitor.acceptsUnmarkedPress = true
        return monitor.consume(type: .leftMouseDown, event: down)
            && monitor.consume(type: .leftMouseUp, event: up)
            && preparations == 1
    }

    private func eventNumber(_ event: CGEvent, appKitEvent: NSEvent? = nil) -> Int64 {
        let quartzNumber = event.getIntegerValueField(.mouseEventNumber)
        if quartzNumber > 0 { return quartzNumber }
        return appKitEvent.map { Int64($0.eventNumber) }
            ?? NSEvent(cgEvent: event).map { Int64($0.eventNumber) } ?? quartzNumber
    }

    private func watchForLostRelease() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, !CGEventSource.buttonState(.hidSystemState, button: .left) else { return }
            self.buttons = TrackpadPressPair()
            self.pressEnded?()
            if self.armed {
                self.drainTimer?.invalidate()
                self.drainTimer = nil
            } else {
                self.removeTap()
            }
        }
        drainTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}

private let trackpadPressCallback: CGEventTapCallBack = { _, type, event, context in
    if let context,
       Unmanaged<TrackpadPressMonitor>.fromOpaque(context).takeUnretainedValue().consume(type: type, event: event) {
        return nil
    }
    return Unmanaged.passUnretained(event)
}
