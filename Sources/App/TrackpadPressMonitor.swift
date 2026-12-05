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
            let touch = event.getIntegerValueField(.mouseEventSubtype) == Int64(NSEvent.EventSubtype.touch.rawValue)
            let number = event.getIntegerValueField(.mouseEventNumber)
            guard armed, !buttons.isPaired,
                  event.flags.contains(.maskAlternate),
                  event.flags.intersection([.maskCommand, .maskControl, .maskShift]).isEmpty else { return false }
            guard touch, number > 0 else {
                DispatchQueue.main.async { [weak self] in self?.unverifiedPress?() }
                return false
            }
            guard let action = prepareAction?(), buttons.begin(number: number)
            else { return false }

            armed = false
            watchForLostRelease()
            DispatchQueue.main.async { action() }
            return true
        case .leftMouseUp, .leftMouseDragged:
            let number = event.getIntegerValueField(.mouseEventNumber)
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
