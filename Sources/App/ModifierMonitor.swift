import AppKit
import ApplicationServices

final class ModifierMonitor: NSObject {
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var sessionActive = true
    private var sleeping = false
    private(set) var optionDown = false
    var optionDidChange: ((Bool) -> Void)?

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

    deinit {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
    }

    func refreshPermission() {
        guard sessionActive, !sleeping, AXIsProcessTrusted() else {
            if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
            if let localMonitor { NSEvent.removeMonitor(localMonitor) }
            globalMonitor = nil
            localMonitor = nil
            setOption(false)
            return
        }

        if globalMonitor == nil {
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                self?.receive(event)
            }
        }
        if localMonitor == nil {
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                self?.receive(event)
                return event
            }
        }
    }

    private func receive(_ event: NSEvent) {
        guard sessionActive, !sleeping, AXIsProcessTrusted() else {
            setOption(false)
            return
        }
        if !event.modifierFlags.contains(.option) {
            setOption(false)
        } else if event.keyCode == 58 || event.keyCode == 61 {
            setOption(true)
        }
    }

    private func setOption(_ down: Bool) {
        guard optionDown != down else { return }
        optionDown = down
        optionDidChange?(down)
    }

    @objc private func reset(_ notification: Notification) {
        setOption(false)
        refreshPermission()
    }

    @objc private func sessionResigned(_ notification: Notification) {
        sessionActive = false
        reset(notification)
    }

    @objc private func sessionBecameActive(_ notification: Notification) {
        sessionActive = true
        reset(notification)
    }

    @objc private func willSleep(_ notification: Notification) {
        sleeping = true
        reset(notification)
    }

    @objc private func didWake(_ notification: Notification) {
        sleeping = false
        reset(notification)
    }
}
