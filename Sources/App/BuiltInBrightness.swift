import CoreGraphics
import Darwin

enum BuiltInBrightness {
    private typealias Read = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Write = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let functions: (read: Read, write: Write)? = {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { return nil }
        guard let read = dlsym(handle, "DisplayServicesGetBrightness"),
              let write = dlsym(handle, "DisplayServicesSetBrightness")
        else {
            dlclose(handle)
            return nil
        }
        return (unsafeBitCast(read, to: Read.self), unsafeBitCast(write, to: Write.self))
    }()

    private static var display: CGDirectDisplayID? {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success
        else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    static var level: Float? { display.flatMap { level(of: $0) } }

    private static func level(of display: CGDirectDisplayID) -> Float? {
        guard let functions else { return nil }
        var value: Float = 0
        return functions.read(display, &value) == 0 && (0...1).contains(value) ? value : nil
    }

    static func set(_ value: Float) -> Bool {
        guard value.isFinite, let display, let functions, level(of: display) != nil else { return false }
        return functions.write(display, min(1, max(0, value))) == 0
    }

    static func adjust(by amount: Float) -> Bool {
        guard let level else { return false }
        return set(level + amount)
    }
}
