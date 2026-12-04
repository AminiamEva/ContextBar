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

    public var hasRecentContact: Bool {
        activeDevice != nil && frameReceiver.hasRecentContact
    }

    deinit { stop() }

    public func start(topFraction: Float, controlCount: Int, continuous: Bool,
                      onPosition: @escaping (Int?, Float?) -> Void) -> StartResult {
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
                                        continuous: continuous, onPosition: onPosition)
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
    private var layout: ContactLayout?
    private var onPosition: ((Int?, Float?) -> Void)?
    private var continuous = false
    private var deliveryPending = false
    private var lastContactFrame: TimeInterval?

    var hasRecentContact: Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let lastContactFrame, onPosition != nil else { return false }
        return ProcessInfo.processInfo.systemUptime - lastContactFrame < 0.45
    }

    func begin(topFraction: Float, controlCount: Int, continuous: Bool,
               onPosition: @escaping (Int?, Float?) -> Void) -> UInt {
        lock.lock()
        defer { lock.unlock() }
        token += 1
        tracking = TrackpadTracking(topFraction: topFraction, controlCount: controlCount)
        layout = nil
        deliveryPending = false
        lastContactFrame = nil
        self.continuous = continuous
        self.onPosition = onPosition
        return token
    }

    func end() {
        lock.lock()
        onPosition = nil
        lastContactFrame = nil
        lock.unlock()
    }

    func receive(_ data: UnsafeRawPointer?, count: Int, token: UInt) {
        lock.lock()
        defer { lock.unlock() }
        guard token == self.token, onPosition != nil else { return }

        let previousSelection = tracking.selection
        let previousPosition = tracking.position
        tracking.receive(decode(data, count: count))
        lastContactFrame = tracking.position == nil ? nil : ProcessInfo.processInfo.systemUptime
        guard !deliveryPending,
              previousSelection != tracking.selection || (continuous && previousPosition != tracking.position)
        else { return }

        deliveryPending = true
        DispatchQueue.main.async { [self] in deliver(token: token) }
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
        lock.unlock()
        action?(selection, position)
    }

    private func decode(_ data: UnsafeRawPointer?, count: Int) -> ContactFrame {
        if count == 0 { return .lifted }
        guard count == 1, let data else { return .ambiguous }

        if layout == nil {
            let aligned = ContactLayout.aligned.isPlausibleStart(data)
            let packed = ContactLayout.packed.isPlausibleStart(data)
            if aligned != packed {
                layout = aligned ? .aligned : .packed
            }
        }
        guard let layout else { return .ambiguous }
        let state = layout.state(data)
        switch state {
        case 0, 1, 2, 5, 6, 7:
            return .lifted
        case 3, 4:
            let identifier = data.loadUnaligned(fromByteOffset: layout.stateOffset - 4, as: Int32.self)
            let (x, y) = layout.position(data)
            return .contact(identifier: identifier, x: x, y: y, began: state == 3)
        default:
            return .ambiguous
        }
    }
}

private struct ContactLayout {
    static let aligned = ContactLayout(stateOffset: 20, positionOffset: 32)
    static let packed = ContactLayout(stateOffset: 16, positionOffset: 28)

    let stateOffset: Int
    let positionOffset: Int

    func state(_ data: UnsafeRawPointer) -> Int32 {
        data.loadUnaligned(fromByteOffset: stateOffset, as: Int32.self)
    }

    func position(_ data: UnsafeRawPointer) -> (Float, Float) {
        (data.loadUnaligned(fromByteOffset: positionOffset, as: Float.self),
         data.loadUnaligned(fromByteOffset: positionOffset + 4, as: Float.self))
    }

    func isPlausibleStart(_ data: UnsafeRawPointer) -> Bool {
        guard (3...4).contains(state(data)) else { return false }
        let (x, y) = position(data)
        return (0...1).contains(x) && (0...1).contains(y)
            && (x == 0 || x.isNormal) && (y == 0 || y.isNormal)
    }
}
