import CoreGraphics
import Darwin

enum StatusWindowInventory {
    private typealias Connection = @convention(c) () -> Int32
    private typealias List = @convention(c) (Int32, Int32, Int32, UnsafeMutablePointer<CGWindowID>,
                                             UnsafeMutablePointer<Int32>) -> Int32

    private static let functions: (connection: Connection, list: List)? = {
        let path = "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"
        guard let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { return nil }
        guard let connection = dlsym(handle, "CGSMainConnectionID"),
              let list = dlsym(handle, "CGSGetProcessMenuBarWindowList") else {
            dlclose(handle)
            return nil
        }
        return (unsafeBitCast(connection, to: Connection.self), unsafeBitCast(list, to: List.self))
    }()

    static func windowIDs() -> Set<CGWindowID>? {
        guard let functions else { return nil }
        var windows = [CGWindowID](repeating: 0, count: 512)
        var count: Int32 = 0
        let capacity = Int32(windows.count)
        guard functions.list(functions.connection(), 0, capacity, &windows, &count) == 0,
              count > 0, count < capacity else { return nil }
        return Set(windows.prefix(Int(count)))
    }
}
