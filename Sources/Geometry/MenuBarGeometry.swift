import CoreGraphics

public struct StripSlice: Equatable {
    public let frame: CGRect
    public let logicalStart: CGFloat
}

public struct StripLayout: Equatable {
    public let slices: [StripSlice]

    public var logicalWidth: CGFloat {
        slices.last.map { $0.logicalStart + $0.frame.width } ?? 0
    }

    public func fraction(atScreenX screenX: CGFloat) -> CGFloat? {
        guard let slice = slices.first(where: { screenX >= $0.frame.minX && screenX <= $0.frame.maxX })
        else { return nil }
        return (slice.logicalStart + screenX - slice.frame.minX) / logicalWidth
    }
}

public enum MenuBarGeometry {
    public static func availableSpans(
        in menuBar: CGRect,
        after applicationMenus: [CGRect],
        before statusItems: [CGRect],
        excluding cutout: CGRect?,
        padding: CGFloat = 6,
        cutoutPadding: CGFloat? = nil,
        statusPadding: CGFloat? = nil
    ) -> [CGRect] {
        let menus = applicationMenus.filter { $0.intersects(menuBar) }
        let status = statusItems.filter { $0.intersects(menuBar) }
        guard !menuBar.isEmpty, !menus.isEmpty, !status.isEmpty else { return [] }

        let sides: [(CGFloat, CGFloat, CGFloat, CGFloat)]
        if let cutout, cutout.intersects(menuBar) {
            let inset = cutoutPadding ?? padding
            sides = [(menuBar.minX, cutout.minX, padding, inset), (cutout.maxX, menuBar.maxX, inset, padding)]
        } else {
            sides = [(menuBar.minX, menuBar.maxX, padding, padding)]
        }
        return sides.compactMap { left, right, leftInset, rightInset in
            let region = CGRect(x: left, y: menuBar.minY, width: right - left, height: menuBar.height)
            let menuEnd = menus.filter { $0.intersects(region) }.map(\.maxX).max()
            let statusStart = status.filter { $0.intersects(region) }.map(\.minX).min()
            let start = max(left + leftInset, menuEnd.map { $0 + padding } ?? left)
            let end = min(right - rightInset, statusStart.map { $0 - (statusPadding ?? padding) } ?? right)
            guard end > start else { return nil }
            return CGRect(x: start, y: region.minY, width: end - start, height: region.height)
        }
    }

    public static func buttons(in spans: [CGRect], count: Int, preferredWidth: Int = 50, minimumWidth: Int = 36, requireSplit: Bool = false, maximumPerSide: Int = .max) -> StripLayout? {
        guard count > 0, minimumWidth > 0, preferredWidth >= minimumWidth else { return nil }
        guard maximumPerSide > 0 else { return nil }
        let widths = stride(from: preferredWidth, through: minimumWidth, by: -1).filter { width in
            spans.reduce(0) { total, span in total + min(maximumPerSide, Int(span.width) / width) } >= count
        }
        let splitWidth = spans.count == 2 && count > 1
            ? widths.first(where: { width in spans.allSatisfy { $0.width >= CGFloat(width) } })
            : nil
        guard let width = requireSplit ? splitWidth : (splitWidth ?? widths.first) else { return nil }

        if spans.count == 2, count > 1 {
            let left = spans[0], right = spans[1]
            let leftCapacity = min(maximumPerSide, Int(left.width) / width)
            let rightCapacity = min(maximumPerSide, Int(right.width) / width)
            if leftCapacity > 0, rightCapacity > 0 {
                let leftCount = min(count - 1, leftCapacity, max(count - rightCapacity, (count + 1) / 2))
                let leftWidth = CGFloat(leftCount * width)
                let rightWidth = CGFloat((count - leftCount) * width)
                let leftFrame = CGRect(x: left.maxX - leftWidth, y: left.minY, width: leftWidth, height: left.height)
                let rightFrame = CGRect(x: right.minX, y: right.minY, width: rightWidth, height: right.height)
                return StripLayout(slices: [StripSlice(frame: leftFrame, logicalStart: 0),
                                           StripSlice(frame: rightFrame, logicalStart: leftWidth)])
            }
        }

        var remaining = count
        var offset: CGFloat = 0
        let slices = spans.compactMap { span -> StripSlice? in
            let slots = min(remaining, maximumPerSide, Int(span.width) / width)
            guard slots > 0 else { return nil }
            remaining -= slots
            let frame = CGRect(x: span.minX, y: span.minY, width: CGFloat(slots * width), height: span.height)
            let slice = StripSlice(frame: frame, logicalStart: offset)
            offset += frame.width
            return slice
        }
        return StripLayout(slices: slices)
    }

    public static func timeline(in spans: [CGRect], requireSplit: Bool = false) -> StripLayout? {
        let minimumTotal: CGFloat = 72
        let preferredTotal: CGFloat = 304
        let minimumSlice: CGFloat = 36
        if spans.count == 2 {
            let left = spans[0]
            let right = spans[1]
            let total = min(preferredTotal, left.width + right.width)
            if left.width >= minimumSlice, right.width >= minimumSlice, total >= minimumTotal {
                let leftWidth = min(left.width, max(total / 2, total - right.width))
                let rightWidth = total - leftWidth
                let first = CGRect(x: left.maxX - leftWidth, y: left.minY, width: leftWidth, height: left.height)
                let second = CGRect(x: right.minX, y: right.minY, width: rightWidth, height: right.height)
                return StripLayout(slices: [StripSlice(frame: first, logicalStart: 0),
                                           StripSlice(frame: second, logicalStart: leftWidth)])
            }
        }

        guard !requireSplit, let span = spans.first(where: { $0.width >= minimumTotal }) else { return nil }
        let frame = CGRect(x: span.minX, y: span.minY, width: min(span.width, preferredTotal), height: span.height)
        return StripLayout(slices: [StripSlice(frame: frame, logicalStart: 0)])
    }
}
