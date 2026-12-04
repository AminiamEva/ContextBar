import CoreGraphics

public enum MenuBarGeometry {
    public static func overlayFrame(
        in menuBar: CGRect,
        after applicationMenus: [CGRect],
        before statusItems: [CGRect],
        excluding cutout: CGRect?,
        preferredWidth: CGFloat,
        minimumWidth: CGFloat,
        padding: CGFloat = 6
    ) -> CGRect? {
        guard !menuBar.isEmpty, minimumWidth > 0, preferredWidth >= minimumWidth,
              let menuEnd = applicationMenus.filter({ $0.intersects(menuBar) }).map(\.maxX).max(),
              let statusStart = statusItems.filter({ $0.intersects(menuBar) }).map(\.minX).min()
        else { return nil }

        let start = max(menuBar.minX, menuEnd) + padding
        var end = min(menuBar.maxX, statusStart) - padding
        if let cutout, cutout.intersects(menuBar) {
            guard start < cutout.minX else { return nil }
            end = min(end, cutout.minX - padding)
        }

        let width = min(preferredWidth, end - start)
        guard width >= minimumWidth else { return nil }
        return CGRect(x: start, y: menuBar.minY, width: width, height: menuBar.height)
    }
}
