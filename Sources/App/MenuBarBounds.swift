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

    static func applicationRects(pid: pid_t, desktopTop: CGFloat, bar: CGRect, rightLimit: CGFloat) -> [CGRect]? {
        let application = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(application, 0.075)
        var menuValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXMenuBarAttribute as CFString, &menuValue) == .success,
              let menuValue, CFGetTypeID(menuValue) == AXUIElementGetTypeID() else { return nil }

        let menu = unsafeDowncast(menuValue, to: AXUIElement.self)
        let whole = frame(of: menu).map { appKitRect($0, desktopTop: desktopTop) }
        let boundedMenu = whole.flatMap { rect in
            rect.intersects(bar) && abs(rect.minX - bar.minX) < 35 && rect.maxX < rightLimit ? rect : nil
        }

        var childrenValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menu, kAXChildrenAttribute as CFString, &childrenValue) == .success,
              let children = childrenValue as? [AXUIElement], !children.isEmpty, children.count <= 40
        else { return boundedMenu.map { [$0] } }

        let deadline = ProcessInfo.processInfo.systemUptime + 0.23
        var rectangles: [CGRect] = []
        for child in children {
            guard ProcessInfo.processInfo.systemUptime < deadline, let rectangle = frame(of: child) else {
                return boundedMenu.map { [$0] }
            }
            if !rectangle.isEmpty {
                rectangles.append(appKitRect(rectangle, desktopTop: desktopTop))
            }
        }
        return rectangles.isEmpty ? boundedMenu.map { [$0] } : rectangles
    }

    static func statusRects(anchorWindow: Int, anchorFrame: CGRect, menuBar: CGRect, desktopTop: CGFloat,
                            excludingWindows: Set<Int>) -> [CGRect] {
        guard anchorFrame.intersects(menuBar),
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        else { return [] }

        let statusLevel = Int(CGWindowLevelForKey(.statusWindow))
        let menuLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        let anchorLayer = windows.first {
            ($0[kCGWindowNumber as String] as? Int) == anchorWindow
                && ($0[kCGWindowOwnerPID as String] as? Int) == Int(getpid())
        }?[kCGWindowLayer as String] as? Int
        let inventory = StatusWindowInventory.windowIDs()
        var rectangles = [anchorFrame]
        for window in windows {
            guard let number = window[kCGWindowNumber as String] as? NSNumber,
                  number.intValue != anchorWindow, !excludingWindows.contains(number.intValue),
                  let layer = window[kCGWindowLayer as String] as? Int,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let quartzRect = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { continue }
            let rectangle = appKitRect(quartzRect, desktopTop: desktopTop)
            guard rectangle.intersects(menuBar), rectangle.width > 0, rectangle.width < menuBar.width * 0.7,
                  rectangle.height > 0, rectangle.height <= menuBar.height + 14,
                  abs(rectangle.midY - menuBar.midY) <= menuBar.height * 0.75
            else { continue }
            let knownItem = inventory?.contains(number.uint32Value) == true
            let statusWindow = layer >= statusLevel
                || (rectangle.minX >= menuBar.midX && (layer >= menuLevel || anchorLayer == layer))
            if knownItem || statusWindow { rectangles.append(rectangle) }
        }
        rectangles.append(contentsOf: systemExtras(in: menuBar, desktopTop: desktopTop))
        return rectangles
    }

    private static func systemExtras(in bar: CGRect, desktopTop: CGFloat) -> [CGRect] {
        let bundles = ["com.apple.controlcenter", "com.apple.systemuiserver"]
        return bundles.flatMap { bundle -> [CGRect] in
            guard let process = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return [] }
            let root = AXUIElementCreateApplication(process.processIdentifier)
            _ = AXUIElementSetMessagingTimeout(root, 0.025)
            let deadline = ProcessInfo.processInfo.systemUptime + 0.05
            var elements: [AXUIElement] = []
            for attribute in ["AXExtrasMenuBar", kAXMenuBarAttribute] {
                var raw: CFTypeRef?
                guard AXUIElementCopyAttributeValue(root, attribute as CFString, &raw) == .success,
                      let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { continue }
                let menu = unsafeDowncast(raw, to: AXUIElement.self)
                _ = AXUIElementSetMessagingTimeout(menu, 0.02)
                var children: CFArray?
                if AXUIElementCopyAttributeValues(menu, kAXChildrenAttribute as CFString, 0, 40, &children) == .success,
                   let children = children as? [AXUIElement] {
                    elements.append(contentsOf: children)
                }
            }
            return elements.compactMap { item in
                guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
                _ = AXUIElementSetMessagingTimeout(item, 0.015)
                guard let rectangle = frame(of: item).map({ appKitRect($0, desktopTop: desktopTop) }),
                      rectangle.intersects(bar), rectangle.width > 0, rectangle.width <= 160,
                      rectangle.height <= bar.height + 14 else { return nil }
                return rectangle
            }
        }
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        let attributes = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributes, [], &values) == .success,
              let values = values as? [CFTypeRef], values.count == 2,
              CFGetTypeID(values[0]) == AXValueGetTypeID(), CFGetTypeID(values[1]) == AXValueGetTypeID()
        else { return nil }
        let positionValue = unsafeDowncast(values[0], to: AXValue.self)
        let sizeValue = unsafeDowncast(values[1], to: AXValue.self)
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &position),
              AXValueGetValue(sizeValue, .cgSize, &size),
              position.x.isFinite, position.y.isFinite,
              size.width.isFinite, size.height.isFinite, size.width >= 0, size.height >= 0
        else { return nil }
        return CGRect(origin: position, size: size)
    }
}
