import Carbon
import CoreGraphics
import Foundation

enum ScreenshotShortcut {
    static let actionID = "screenshot"
    private static var sending = false

    static func open() -> Bool {
        guard !sending, CGPreflightPostEventAccess(), let events = makeEvents() else { return false }
        sending = true
        for (index, event) in events.enumerated() {
            // The system shortcut handler needs to see the modifier transitions before the key press.
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 0.06) {
                event.post(tap: .cghidEventTap)
                if index == events.count - 1 { sending = false }
            }
        }
        return true
    }

    private static func makeEvents() -> [CGEvent]? {
        guard let source = CGEventSource(stateID: .privateState) else { return nil }
        let shortcut: CGEventFlags = [.maskCommand, .maskShift]
        let strokes: [(key: CGKeyCode, down: Bool, flags: CGEventFlags)] = [
            (CGKeyCode(kVK_Command), true, .maskCommand),
            (CGKeyCode(kVK_Shift), true, shortcut),
            (CGKeyCode(kVK_ANSI_5), true, shortcut),
            (CGKeyCode(kVK_ANSI_5), false, shortcut),
            (CGKeyCode(kVK_Shift), false, .maskCommand),
            (CGKeyCode(kVK_Command), false, [])
        ]
        var events: [CGEvent] = []
        for stroke in strokes {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: stroke.key, keyDown: stroke.down)
            else { return nil }
            // Do not inherit Option from a trackpad-triggered action.
            event.flags = stroke.flags
            events.append(event)
        }
        return events
    }

    static func eventTestFailure() -> String? {
        guard let events = makeEvents() else { return "Could not create Quartz keyboard events." }
        let keys = events.map { $0.getIntegerValueField(.keyboardEventKeycode) }
        let expectedKeys = [kVK_Command, kVK_Shift, kVK_ANSI_5, kVK_ANSI_5, kVK_Shift, kVK_Command]
        guard keys == expectedKeys.map({ Int64($0) }) else { return "Unexpected key codes: \(keys)." }
        let types = events.map(\.type)
        let expected: [CGEventType] = [.keyDown, .keyDown, .keyDown, .keyUp, .keyUp, .keyUp]
        for index in types.indices where types[index] != expected[index] {
            // Quartz can use flagsChanged for modifier keys.
            guard keys[index] != Int64(kVK_ANSI_5), types[index] == .flagsChanged
            else { return "Unexpected event types: \(types.map(\.rawValue))." }
        }
        let shortcut: CGEventFlags = [.maskCommand, .maskShift]
        let flags: [CGEventFlags] = [.maskCommand, shortcut, shortcut, shortcut, .maskCommand, []]
        let relevant: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
        guard events.map({ $0.flags.intersection(relevant) }) == flags else {
            return "Unexpected modifiers: \(events.map { $0.flags.rawValue })."
        }
        return nil
    }
}
