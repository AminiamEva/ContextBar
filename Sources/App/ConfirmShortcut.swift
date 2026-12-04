import Carbon

final class ConfirmShortcut {
    private static let signature: OSType = 0x43425442
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var perform: (() -> Void)?

    deinit {
        disarm()
        if let handler { RemoveEventHandler(handler) }
    }

    func arm() -> Bool {
        if registration != nil { return true }
        let target = GetApplicationEventTarget()
        if handler == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let context = Unmanaged.passUnretained(self).toOpaque()
            guard InstallEventHandler(target, confirmShortcutHandler, 1, &type, context, &handler) == noErr
            else { return false }
        }

        let id = EventHotKeyID(signature: Self.signature, id: 1)
        return RegisterEventHotKey(UInt32(kVK_Return), UInt32(optionKey), id, target, 0, &registration) == noErr
    }

    func disarm() {
        if let registration {
            UnregisterEventHotKey(registration)
            self.registration = nil
        }
    }

    fileprivate func handle(_ event: EventRef) -> OSStatus {
        var id = EventHotKeyID(signature: 0, id: 0)
        let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                       EventParamType(typeEventHotKeyID), nil,
                                       MemoryLayout<EventHotKeyID>.size, nil, &id)
        guard result == noErr, id.signature == Self.signature, id.id == 1, registration != nil
        else { return OSStatus(eventNotHandledErr) }
        perform?()
        return noErr
    }
}

private let confirmShortcutHandler: EventHandlerUPP = { _, event, context in
    guard let event, let context else { return OSStatus(eventNotHandledErr) }
    return Unmanaged<ConfirmShortcut>.fromOpaque(context).takeUnretainedValue().handle(event)
}
