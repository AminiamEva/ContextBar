import AppKit
import ApplicationServices
import CoreGraphics

enum MenuBarBounds {
    static func appKitRect(_ quartzRect: CGRect, desktopTop: CGFloat) -> CGRect {
        CGRect(
            x: quartzRect.minX,
            y: desktopTop - quartzRect.maxY,
            width: quartzRect.width,
            height: quartzRect.height
        )
    }

    static func applicationRects(pid: pid_t, desktopTop: CGFloat) -> [CGRect]? {
        let application = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(application, 0.045)

        var menuValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXMenuBarAttribute as CFString, &menuValue) == .success,
              let menuValue, CFGetTypeID(menuValue) == AXUIElementGetTypeID()
        else { return nil }

        let menu = unsafeDowncast(menuValue, to: AXUIElement.self)
        var childrenValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menu, kAXChildrenAttribute as CFString, &childrenValue) == .success,
              let children = childrenValue as? [AXUIElement], !children.isEmpty, children.count <= 40
        else { return nil }

        let deadline = ProcessInfo.processInfo.systemUptime + 0.07
        var rectangles: [CGRect] = []
        for child in children {
            guard ProcessInfo.processInfo.systemUptime < deadline, let rectangle = frame(of: child) else { return nil }
            if !rectangle.isEmpty {
                rectangles.append(appKitRect(rectangle, desktopTop: desktopTop))
            }
        }
        return rectangles
    }

    static func statusRects(
        anchorWindow: Int,
        menuBar: CGRect,
        desktopTop: CGFloat
    ) -> [CGRect]? {
        guard let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]],
              let anchor = windows.first(where: { ($0[kCGWindowNumber as String] as? Int) == anchorWindow }),
              (anchor[kCGWindowOwnerPID as String] as? Int) == Int(getpid()),
              let layer = anchor[kCGWindowLayer as String] as? Int
        else { return nil }

        let matchingWindows: [[String: Any]]
        if let id = CGWindowID(exactly: anchorWindow),
           let inventory = StatusWindowInventory.windowIDs(), inventory.contains(id) {
            matchingWindows = windows.filter { window in
                let windowID = window[kCGWindowNumber as String] as? NSNumber
                return windowID.map { inventory.contains($0.uint32Value) } ?? false
            }
        } else {
            guard layer == Int(CGWindowLevelForKey(.statusWindow)) else { return nil }
            matchingWindows = windows.filter { ($0[kCGWindowLayer as String] as? Int) == layer }
        }
        var rectangles: [CGRect] = []
        var includesAnchor = false
        for window in matchingWindows {
            guard let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let quartzRect = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { return nil }

            let rectangle = appKitRect(quartzRect, desktopTop: desktopTop)
            guard rectangle.intersects(menuBar) else { continue }
            if (window[kCGWindowNumber as String] as? Int) == anchorWindow {
                includesAnchor = true
            }
            rectangles.append(rectangle)
        }

        guard includesAnchor, rectangles.count > 1 else { return nil }
        return rectangles
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        var position = CGPoint.zero
        var size = CGSize.zero
        guard let positionValue = value(of: element, attribute: kAXPositionAttribute, type: .cgPoint),
              let sizeValue = value(of: element, attribute: kAXSizeAttribute, type: .cgSize),
              AXValueGetValue(positionValue, .cgPoint, &position),
              AXValueGetValue(sizeValue, .cgSize, &size),
              position.x.isFinite, position.y.isFinite,
              size.width.isFinite, size.height.isFinite,
              size.width >= 0, size.height >= 0
        else { return nil }
        return CGRect(origin: position, size: size)
    }

    private static func value(of element: AXUIElement, attribute: String, type: AXValueType) -> AXValue? {
        var rawValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &rawValue) == .success,
              let rawValue, CFGetTypeID(rawValue) == AXValueGetTypeID()
        else { return nil }
        let value = unsafeDowncast(rawValue, to: AXValue.self)
        return AXValueGetType(value) == type ? value : nil
    }
}
