import AppKit
import ApplicationServices

final class FocusObserver {
    private let pid: pid_t
    private var observer: AXObserver?
    var changed: (() -> Void)?

    init(pid: pid_t) {
        self.pid = pid
        let application = AXUIElementCreateApplication(pid)
        var observer: AXObserver?
        guard AXObserverCreate(pid, focusChanged, &observer) == .success, let observer else { return }

        let context = Unmanaged.passUnretained(self).toOpaque()
        let window = AXObserverAddNotification(observer, application, kAXFocusedWindowChangedNotification as CFString, context)
        let element = AXObserverAddNotification(observer, application, kAXFocusedUIElementChangedNotification as CFString, context)
        let page = AXObserverAddNotification(observer, application, "AXLoadComplete" as CFString, context)
        guard window == .success || element == .success || page == .success else { return }
        self.observer = observer
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    deinit {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }

    func isWatching(_ application: NSRunningApplication) -> Bool { pid == application.processIdentifier }
}

private let focusChanged: AXObserverCallback = { _, _, _, context in
    if let context {
        Unmanaged<FocusObserver>.fromOpaque(context).takeUnretainedValue().changed?()
    }
}
