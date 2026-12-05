import CoreGraphics
import Geometry
import XCTest

final class MenuBarGeometryTests: XCTestCase {
    private let bar = CGRect(x: -800, y: 700, width: 800, height: 24)
    private let notch = CGRect(x: -420, y: 700, width: 48, height: 24)
    private let menus = [CGRect(x: -780, y: 700, width: 220, height: 24)]
    private let status = [CGRect(x: -240, y: 700, width: 30, height: 24),
                          CGRect(x: -90, y: 700, width: 30, height: 24)]

    func testNotchedStripNeverFallsBackToOneSide() throws {
        let narrowLeft = CGRect(x: 500, y: 0, width: 34, height: 32)
        let wideRight = CGRect(x: 700, y: 0, width: 300, height: 32)
        XCTAssertNil(MenuBarGeometry.buttons(in: [narrowLeft, wideRight], count: 4, requireSplit: true))
        XCTAssertNil(MenuBarGeometry.buttons(in: [wideRight], count: 4, requireSplit: true))
        XCTAssertNil(MenuBarGeometry.timeline(in: [narrowLeft, wideRight], requireSplit: true))
        XCTAssertNil(MenuBarGeometry.timeline(in: [wideRight], requireSplit: true))

        let left = CGRect(x: 460, y: 0, width: 74, height: 32)
        let layout = try XCTUnwrap(MenuBarGeometry.buttons(in: [left, wideRight], count: 4, requireSplit: true))
        XCTAssertEqual(layout.slices.count, 2)
        XCTAssertEqual(layout.slices[0].frame.maxX, left.maxX)
        XCTAssertEqual(layout.slices[1].frame.minX, wideRight.minX)
    }

    func testUsesGlobalCoordinatesWithoutNotch() throws {
        let layout = try XCTUnwrap(MenuBarGeometry.buttons(in: spans(), count: 5))
        XCTAssertEqual(layout.slices.map(\.frame), [CGRect(x: -554, y: 700, width: 250, height: 24)])
    }

    func testKeepsWholeButtonsOnEachSide() throws {
        let layout = try XCTUnwrap(MenuBarGeometry.buttons(in: spans(notch: notch), count: 5))
        XCTAssertEqual(layout.slices.count, 2)
        XCTAssertEqual(layout.slices[0].frame.width, 126)
        XCTAssertEqual(layout.slices[1].frame.width, 84)
        XCTAssertEqual(layout.slices[1].logicalStart, 126)
        XCTAssertLessThan(layout.slices[0].frame.maxX, notch.minX)
        XCTAssertGreaterThan(layout.slices[1].frame.minX, notch.maxX)
    }

    func testCompressesButtonsToUseNarrowerSide() throws {
        let rightStatus = CGRect(x: -320, y: 700, width: 32, height: 24)
        let layout = try XCTUnwrap(MenuBarGeometry.buttons(in: spans(notch: notch, status: [rightStatus]), count: 4))
        XCTAssertEqual(layout.slices.map(\.frame.width), [120, 40])
    }

    func testWideMenuLayoutKeepsLargeControlsOnBothSides() throws {
        let screen = CGRect(x: 0, y: 870, width: 1710, height: 34)
        let cutout = CGRect(x: 785, y: 870, width: 140, height: 34)
        let commands = [CGRect(x: 0, y: 870, width: 610, height: 34)]
        let extras = [CGRect(x: 1230, y: 870, width: 29, height: 34)]
        let spans = MenuBarGeometry.availableSpans(in: screen, after: commands, before: extras, excluding: cutout)
        let layout = try XCTUnwrap(MenuBarGeometry.buttons(in: spans, count: 7))
        XCTAssertEqual(layout.slices.map(\.frame.width), [150, 200])
        XCTAssertEqual(layout.slices[0].frame.maxX, cutout.minX - 6)
        XCTAssertEqual(layout.slices[1].frame.minX, cutout.maxX + 6)
        XCTAssertLessThan(layout.slices[1].frame.maxX, 1230)
    }

    func testSplitFillsAvailableSlotsWithoutGrowingIntoNotchOrSystemControls() throws {
        let screen = CGRect(x: 0, y: 0, width: 1710, height: 34)
        let cutout = CGRect(x: 755, y: 0, width: 200, height: 34)
        let commands = [CGRect(x: 0, y: 0, width: 590, height: 34)]
        let extras = [CGRect(x: 1215, y: 0, width: 33, height: 34)]
        let spans = MenuBarGeometry.availableSpans(in: screen, after: commands, before: extras,
                                                   excluding: cutout, cutoutPadding: 2)
        let layout = try XCTUnwrap(MenuBarGeometry.buttons(in: spans, count: 9, requireSplit: true))
        let left = layout.slices[0].frame
        let right = layout.slices[1].frame
        XCTAssertGreaterThanOrEqual(left.minX, commands[0].maxX + 6)
        XCTAssertEqual(left.maxX, cutout.minX - 2)
        XCTAssertEqual(right.minX, cutout.maxX + 2)
        XCTAssertLessThanOrEqual(right.maxX, extras[0].minX - 6)
        XCTAssertEqual(layout.logicalWidth, 9 * 42)
    }

    func testRightSideReservesRoomForOneExtraSystemIcon() throws {
        let screen = CGRect(x: 0, y: 0, width: 1710, height: 34)
        let cutout = CGRect(x: 755, y: 0, width: 200, height: 34)
        let menus = [CGRect(x: 0, y: 0, width: 590, height: 34)]
        let anchor = CGRect(x: 1228, y: 0, width: 24, height: 34)
        let spans = MenuBarGeometry.availableSpans(in: screen, after: menus, before: [anchor],
                                                   excluding: cutout, cutoutPadding: 2, statusPadding: 28)
        let layout = try XCTUnwrap(MenuBarGeometry.buttons(in: spans, count: 8, requireSplit: true))
        XCTAssertEqual(layout.slices[1].frame.minX, cutout.maxX + 2)
        XCTAssertLessThanOrEqual(layout.slices[1].frame.maxX, anchor.minX - 28)
    }

    func testCrowdedFinderLayoutDoesNotPackExtraButtonsAgainstSystemItems() throws {
        let left = CGRect(x: 620, y: 0, width: 105, height: 34)
        let right = CGRect(x: 930, y: 0, width: 360, height: 34)
        XCTAssertNil(MenuBarGeometry.buttons(in: [left, right], count: 7, requireSplit: true, maximumPerSide: 4))
        let layout = try XCTUnwrap(MenuBarGeometry.buttons(in: [left, right], count: 6,
                                                          requireSplit: true, maximumPerSide: 4))
        XCTAssertEqual(layout.slices[0].frame.width, 100)
        XCTAssertEqual(layout.slices[1].frame.width, 200)
        XCTAssertLessThan(layout.slices[1].frame.maxX, right.maxX - 44)
    }

    func testTimelineJoinsAtSameLogicalPositionAndSkipsNotch() throws {
        let layout = try XCTUnwrap(MenuBarGeometry.timeline(in: spans(notch: notch)))
        let left = layout.slices[0].frame
        let right = layout.slices[1].frame
        let endOfLeft = try XCTUnwrap(layout.fraction(atScreenX: left.maxX))
        let startOfRight = try XCTUnwrap(layout.fraction(atScreenX: right.minX))
        XCTAssertEqual(endOfLeft, startOfRight, accuracy: 0.000001)
        XCTAssertEqual(layout.fraction(atScreenX: left.minX), 0)
        XCTAssertEqual(layout.fraction(atScreenX: right.maxX), 1)
        XCTAssertNil(layout.fraction(atScreenX: notch.midX))
        XCTAssertEqual(left.maxX, notch.minX - 6)
        XCTAssertEqual(right.minX, notch.maxX + 6)
    }

    func testStatusOnLeftSideDoesNotConsumeRightSide() {
        let leftStatus = CGRect(x: -466, y: 700, width: 20, height: 24)
        let result = spans(notch: notch, status: status + [leftStatus])
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0].maxX, leftStatus.minX - 6)
        XCTAssertEqual(result[1].minX, notch.maxX + 6)
    }

    func testTimelineUsesSingleSideWhenOtherSideIsCrowded() throws {
        let narrowRight = CGRect(x: -348, y: 700, width: 20, height: 24)
        let layout = try XCTUnwrap(MenuBarGeometry.timeline(in: spans(notch: notch, status: [narrowRight])))
        XCTAssertEqual(layout.slices.count, 1)
        XCTAssertLessThan(layout.slices[0].frame.maxX, notch.minX)
    }

    func testHidesControlsWhenBoundsUnknownOrSpaceInsufficient() {
        XCTAssertTrue(spans(status: []).isEmpty)
        XCTAssertTrue(spans(status: [CGRect(x: -240, y: 400, width: 30, height: 24)]).isEmpty)
        let crowded = spans(status: [CGRect(x: -460, y: 700, width: 30, height: 24)])
        XCTAssertNil(MenuBarGeometry.buttons(in: crowded, count: 5))
        XCTAssertNil(MenuBarGeometry.timeline(in: [CGRect(x: 0, y: 0, width: 71, height: 24)]))
    }

    private func spans(notch: CGRect? = nil, status items: [CGRect]? = nil) -> [CGRect] {
        MenuBarGeometry.availableSpans(in: bar, after: menus, before: items ?? status, excluding: notch)
    }
}
