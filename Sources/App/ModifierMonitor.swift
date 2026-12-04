import AppKit
import ApplicationServices
import CoreGraphics
import TrackpadInput

final class ModifierMonitor: NSObject {
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapGeneration = 0
    private var sessionActive = true
    private var sleeping = false
    private var receivedOptionEvent = false
    private var inputMonitoringAtAttachment: Bool?
    private var state = OptionActivation()
    var optionDidChange: ((Bool) -> Void)?
    var statusDidChange: (() -> Void)?

    var optionDown: Bool { state.isActive }
    var optionInputVerified: Bool { receivedOptionEvent && tap != nil }

    var canRequestInputMonitoring: Bool {
        !optionInputVerified && !CGPreflightListenEventAccess()
    }

    var statusMessage: String {
        guard sessionActive, !sleeping else { return "Option listener paused." }
        if optionInputVerified {
            return optionDown ? "Option is held." : "Option listener is receiving input."
        }
        if canRequestInputMonitoring {
            return "If Option does not respond, open Input Monitoring. If ContextBar is missing, click + and choose ContextBar.app in Applications."
        }
        if tap != nil {
            return "Option listener is ready. Press either Option key to test it."
        }
        return "The Option listener could not start. Quit and reopen ContextBar after granting Input Monitoring."
    }

    override init() {
        super.init()
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(reset(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        notifications.addObserver(self, selector: #selector(reset(_:)), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        notifications.addObserver(self, selector: #selector(sessionResigned(_:)), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        notifications.addObserver(self, selector: #selector(sessionBecameActive(_:)), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        notifications.addObserver(self, selector: #selector(willSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(didWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
    }

    deinit { detach() }

    func refreshPermission() {
        let inputMonitoring = CGPreflightListenEventAccess()
        let canListen = sessionActive && !sleeping && (inputMonitoring || AXIsProcessTrusted())
        if canListen, inputMonitoringAtAttachment == inputMonitoring,
           let tap, CGEvent.tapIsEnabled(tap: tap) {
            statusDidChange?()
            return
        }
        resetActivation()
        detach()
        receivedOptionEvent = false
        if canListen {
            attach()
            if tap != nil { inputMonitoringAtAttachment = inputMonitoring }
        }
        statusDidChange?()
    }

    private func attach() {
        let mask = CGEventMask(1) << CGEventType.flagsChanged.rawValue
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
                                          options: .listenOnly, eventsOfInterest: mask,
                                          callback: modifierCallback, userInfo: context),
              let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        else { return }
        self.tap = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func detach() {
        tapGeneration += 1
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        if let tap {
            CFMachPortInvalidate(tap)
        }
        runLoopSource = nil
        tap = nil
        inputMonitoringAtAttachment = nil
    }

    fileprivate func handle(_ type: CGEventType, flags: CGEventFlags) {
        let generation = tapGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.tapGeneration == generation else { return }
            switch type {
            case .tapDisabledByTimeout, .tapDisabledByUserInput:
                self.refreshPermission()
            case .flagsChanged:
                self.receive(optionHeld: flags.contains(.maskAlternate))
            default:
                break
            }
        }
    }

    private func receive(optionHeld: Bool) {
        if optionHeld, !receivedOptionEvent,
           let frontmost = NSWorkspace.shared.frontmostApplication, frontmost.processIdentifier != getpid() {
            receivedOptionEvent = true
            statusDidChange?()
        }
        if let changed = state.observe(optionHeld: optionHeld) {
            optionDidChange?(changed)
        }
    }

    private func resetActivation() {
        let held = CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate)
        if let changed = state.reset(optionHeld: held) {
            optionDidChange?(changed)
        }
    }

    @objc private func reset(_ notification: Notification) {
        resetActivation()
        refreshPermission()
    }

    @objc private func sessionResigned(_ notification: Notification) {
        sessionActive = false
        refreshPermission()
    }

    @objc private func sessionBecameActive(_ notification: Notification) {
        sessionActive = true
        refreshPermission()
    }

    @objc private func willSleep(_ notification: Notification) {
        sleeping = true
        refreshPermission()
    }

    @objc private func didWake(_ notification: Notification) {
        sleeping = false
        refreshPermission()
    }
}

private let modifierCallback: CGEventTapCallBack = { _, type, event, context in
    if let context {
        let monitor = Unmanaged<ModifierMonitor>.fromOpaque(context).takeUnretainedValue()
        monitor.handle(type, flags: type == .flagsChanged ? event.flags : [])
    }
    return Unmanaged.passUnretained(event)
}
