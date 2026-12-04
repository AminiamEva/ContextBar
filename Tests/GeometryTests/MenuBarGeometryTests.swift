import CoreGraphics
import Geometry
import XCTest

final class MenuBarGeometryTests: XCTestCase {
    private let bar = CGRect(x: -800, y: 700, width: 800, height: 24)
    private let menus = [CGRect(x: -780, y: 700, width: 220, height: 24)]
    private let statusItems = [
        CGRect(x: -90, y: 700, width: 30, height: 24),
        CGRect(x: -240, y: 700, width: 30, height: 24)
    ]

    func testUsesGlobalCoordinatesAndWidthLimit() {
        XCTAssertEqual(frame(), CGRect(x: -554, y: 700, width: 150, height: 24))
    }

    func testCompressesBeforeNotch() {
        let cutout = CGRect(x: -421, y: 700, width: 42, height: 24)
        XCTAssertEqual(frame(cutout: cutout), CGRect(x: -554, y: 700, width: 127, height: 24))
    }

    func testHidesWhenMenusApproachStatusItems() {
        XCTAssertNil(frame(statusItems: [CGRect(x: -450, y: 700, width: 30, height: 24)]))
    }

    func testHidesWithUnknownOrOffScreenStatusItems() {
        XCTAssertNil(frame(statusItems: []))
        XCTAssertNil(frame(statusItems: [CGRect(x: -240, y: 400, width: 30, height: 24)]))
    }

    func testHidesWhenMenusExtendPastNotchBoundary() {
        XCTAssertNil(frame(cutout: CGRect(x: -590, y: 700, width: 50, height: 24)))
    }

    private func frame(
        statusItems: [CGRect]? = nil,
        cutout: CGRect? = nil
    ) -> CGRect? {
        MenuBarGeometry.overlayFrame(
            in: bar,
            after: menus,
            before: statusItems ?? self.statusItems,
            excluding: cutout,
            preferredWidth: 150,
            minimumWidth: 110
        )
    }
}
