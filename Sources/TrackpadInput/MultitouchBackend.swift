import CoreFoundation
import Darwin
import Foundation

public final class MultitouchBackend {
    public enum StartResult {
        case listening
        case frameworkUnavailable
        case builtInTrackpadUnavailable
        case couldNotStart
    }

    private lazy var framework = Framework()
    private var deviceList: CFArray?
    private var activeDevice: UnsafeRawPointer?

    public init() {}

    public var receivedTouchFrames: Bool { frameReceiver.receivedTouchFrames }

    public var hasRecentContact: Bool {
        activeDevice != nil && frameReceiver.hasRecentContact
    }

    public var currentSelection: (index: Int, position: Float)? {
        guard activeDevice != nil else { return nil }
        return frameReceiver.currentSelection
    }

    public func claimPhysicalPress() { frameReceiver.claimPhysicalPress() }

    public func claimRecentTapEvent() -> Bool { frameReceiver.claimRecentTapEvent() }

    deinit { stop() }

    public func start(topFraction: Float, controlCount: Int, continuous: Bool,
                      onTap: @escaping (Int, Float) -> Void,
                      onPosition: @escaping (Int?, Float?, Bool) -> Void) -> StartResult {
        stop()
        guard let framework else { return .frameworkUnavailable }
        guard let list = framework.createList()?.takeRetainedValue(),
              let device = (0..<CFArrayGetCount(list))
                .compactMap({ CFArrayGetValueAtIndex(list, $0) })
                .first(where: { framework.isBuiltIn($0) })
        else { return .builtInTrackpadUnavailable }

        deviceList = list
        activeDevice = device
        let token = frameReceiver.begin(topFraction: topFraction, controlCount: controlCount,
                                        continuous: continuous, onTap: onTap, onPosition: onPosition)
        framework.register(device, contactCallback, UnsafeMutableRawPointer(bitPattern: token))
        guard framework.start(device, 0) == 0 else {
            stop()
            return .couldNotStart
        }
        return .listening
    }

    public func stop() {
        guard let device = activeDevice, let framework else { return }
        frameReceiver.end()
        framework.unregister(device, contactCallback)
        _ = framework.stop(device)
        activeDevice = nil
        deviceList = nil
    }
}

private typealias FrameCallback = @convention(c) (
    UnsafeRawPointer?, UnsafeRawPointer?, Int, Double, Int, UnsafeMutableRawPointer?
) -> Void

private final class Framework {
    typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    typealias IsBuiltIn = @convention(c) (UnsafeRawPointer) -> Bool
    typealias Register = @convention(c) (UnsafeRawPointer, FrameCallback, UnsafeMutableRawPointer?) -> Void
    typealias Unregister = @convention(c) (UnsafeRawPointer, FrameCallback) -> Void
    typealias Start = @convention(c) (UnsafeRawPointer, Int32) -> Int32
    typealias Stop = @convention(c) (UnsafeRawPointer) -> Int32

    let createList: CreateList
    let isBuiltIn: IsBuiltIn
    let register: Register
    let unregister: Unregister
    let start: Start
    let stop: Stop

    init?() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else { return nil }

        func symbol<Function>(_ name: String) -> Function? {
            dlsym(handle, name).map { unsafeBitCast($0, to: Function.self) }
        }

        guard let create: CreateList = symbol("MTDeviceCreateList"),
              let builtIn: IsBuiltIn = symbol("MTDeviceIsBuiltIn"),
              let attach: Register = symbol("MTRegisterContactFrameCallbackWithRefcon"),
              let detach: Unregister = symbol("MTUnregisterContactFrameCallback"),
              let run: Start = symbol("MTDeviceStart"),
              let halt: Stop = symbol("MTDeviceStop")
        else {
            dlclose(handle)
            return nil
        }

        // Keep a successfully loaded framework resident until process exit.
        createList = create
        isBuiltIn = builtIn
        register = attach
        unregister = detach
        start = run
        stop = halt
    }
}

private let frameReceiver = FrameReceiver()

private let contactCallback: FrameCallback = { _, data, count, _, _, context in
    guard let context else { return }
    frameReceiver.receive(data, count: count, token: UInt(bitPattern: context))
}

private final class FrameReceiver {
    private let lock = NSLock()
    private var token: UInt = 0
    private var tracking = TrackpadTracking(topFraction: 0.12, controlCount: 0)
    private var onPosition: ((Int?, Float?, Bool) -> Void)?
    private var onTap: ((Int, Float) -> Void)?
    private var tap = TrackpadTap()
    private var recentTapTime: TimeInterval?
    private var sawTouchFrame = false
    private var hasContact = false
    private var continuous = false
    private var deliveryPending = false
    private var lastContactFrame: TimeInterval?

    var receivedTouchFrames: Bool {
        lock.lock()
        defer { lock.unlock() }
        return sawTouchFrame
    }

    var hasRecentContact: Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let lastContactFrame, onPosition != nil else { return false }
        return ProcessInfo.processInfo.systemUptime - lastContactFrame < 0.45
    }

    var currentSelection: (index: Int, position: Float)? {
        lock.lock()
        defer { lock.unlock() }
        guard onPosition != nil, let lastContactFrame,
              ProcessInfo.processInfo.systemUptime - lastContactFrame < 0.45,
              let index = tracking.selection, let position = tracking.position else { return nil }
        return (index, position)
    }

    func claimPhysicalPress() {
        lock.lock()
        defer { lock.unlock() }
        tap.cancel()
    }

    func claimRecentTapEvent() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard tracking.position == nil, let recentTapTime,
              ProcessInfo.processInfo.systemUptime - recentTapTime < 0.18 else { return false }
        self.recentTapTime = nil
        return true
    }

    func begin(topFraction: Float, controlCount: Int, continuous: Bool,
               onTap: @escaping (Int, Float) -> Void, onPosition: @escaping (Int?, Float?, Bool) -> Void) -> UInt {
        lock.lock()
        defer { lock.unlock() }
        token += 1
        tracking = TrackpadTracking(topFraction: topFraction, controlCount: controlCount)
        sawTouchFrame = false
        tap = TrackpadTap()
        recentTapTime = nil
        self.onTap = onTap
        hasContact = false
        deliveryPending = false
        lastContactFrame = nil
        self.continuous = continuous
        self.onPosition = onPosition
        return token
    }

    func end() {
        lock.lock()
        onPosition = nil
        onTap = nil
        recentTapTime = nil
        lastContactFrame = nil
        lock.unlock()
    }

    func receive(_ data: UnsafeRawPointer?, count: Int, token: UInt) {
        lock.lock()
        defer { lock.unlock() }
        guard token == self.token, onPosition != nil else { return }

        let previousSelection = tracking.selection
        let previousPosition = tracking.position
        let previouslyHadContact = hasContact
        let frame = ContactFrame.decode(data, count: count)
        let now = ProcessInfo.processInfo.systemUptime
        tracking.receive(frame)
        switch frame {
        case let .contact(_, x, y, _):
            hasContact = true
            tap.contact(x: x, y: y, selected: tracking.position != nil, at: now)
        case .ambiguous:
            hasContact = true
            tap.cancel()
        case .lifted:
            hasContact = false
            if tap.lift(at: now), let previousSelection, let previousPosition {
                recentTapTime = now
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [self] in
                    deliverTap(token: token, index: previousSelection, position: previousPosition)
                }
            }
        }
        if hasContact { sawTouchFrame = true }
        lastContactFrame = tracking.position == nil ? nil : now
        guard !deliveryPending,
              previouslyHadContact != hasContact || previousSelection != tracking.selection
                  || (continuous && previousPosition != tracking.position)
        else { return }

        deliveryPending = true
        DispatchQueue.main.async { [self] in deliver(token: token) }
    }

    private func deliverTap(token: UInt, index: Int, position: Float) {
        lock.lock()
        let action = token == self.token ? onTap : nil
        lock.unlock()
        action?(index, position)
    }

    private func deliver(token: UInt) {
        lock.lock()
        guard token == self.token else {
            lock.unlock()
            return
        }
        deliveryPending = false
        let selection = tracking.selection
        let position = tracking.position
        let action = onPosition
        let touched = hasContact
        lock.unlock()
        action?(selection, position, touched)
    }
}

extension ContactFrame {
    static func decode(_ data: UnsafeRawPointer?, count: Int) -> ContactFrame {
        if count == 0 { return .lifted }
        guard count == 1, let data else { return .ambiguous }

        // The 64-bit frame aligns its timestamp to 8 bytes, followed by the path ID and phase.
        let state = data.loadUnaligned(fromByteOffset: 20, as: Int32.self)
        switch state {
        case 0, 1, 2, 5, 6, 7:
            return .lifted
        case 3, 4:
            let identifier = data.loadUnaligned(fromByteOffset: 16, as: Int32.self)
            let x = data.loadUnaligned(fromByteOffset: 32, as: Float.self)
            let y = data.loadUnaligned(fromByteOffset: 36, as: Float.self)
            guard (0...1).contains(x), (0...1).contains(y) else { return .ambiguous }
            return .contact(identifier: identifier, x: x, y: y, began: state == 3)
        default:
            return .ambiguous
        }
    }
}
