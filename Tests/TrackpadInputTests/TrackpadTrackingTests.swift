@testable import TrackpadInput
import XCTest

final class TrackpadTrackingTests: XCTestCase {
    func testOnlyShortStationaryTopContactConfirmsOnLift() {
        var tap = TrackpadTap()
        tap.contact(x: 0.3, y: 0.94, selected: true, at: 1)
        tap.contact(x: 0.31, y: 0.94, selected: true, at: 1.05)
        XCTAssertTrue(tap.lift(at: 1.08))
        XCTAssertFalse(tap.lift(at: 1.09))

        tap.contact(x: 0.3, y: 0.94, selected: true, at: 2)
        tap.contact(x: 0.6, y: 0.94, selected: true, at: 2.05)
        XCTAssertFalse(tap.lift(at: 2.08))

        tap.contact(x: 0.3, y: 0.5, selected: false, at: 3)
        XCTAssertFalse(tap.lift(at: 3.08))
    }

    func testPhysicalPressPreventsSecondActionFromTheSameTap() {
        var tap = TrackpadTap()
        tap.contact(x: 0.3, y: 0.94, selected: true, at: 1)
        tap.cancel()
        tap.contact(x: 0.3, y: 0.94, selected: true, at: 1.04)
        XCTAssertFalse(tap.lift(at: 1.07))
        tap.contact(x: 0.3, y: 0.94, selected: true, at: 2)
        XCTAssertTrue(tap.lift(at: 2.1))
    }

    func testAlignedTouchDecodesAfterHoverEvenWhenPathIDLooksLikeTouchState() {
        var record = [UInt8](repeating: 0, count: 40)
        var tracker = TrackpadTracking(topFraction: 0.12, controlCount: 4)
        record.withUnsafeMutableBytes { bytes in
            bytes.storeBytes(of: Int32(3), toByteOffset: 16, as: Int32.self)
            bytes.storeBytes(of: Int32(2), toByteOffset: 20, as: Int32.self)
            bytes.storeBytes(of: Float(0.72), toByteOffset: 32, as: Float.self)
            bytes.storeBytes(of: Float(0.93), toByteOffset: 36, as: Float.self)
            tracker.receive(ContactFrame.decode(bytes.baseAddress, count: 1))
            XCTAssertNil(tracker.selection)

            bytes.storeBytes(of: Int32(3), toByteOffset: 20, as: Int32.self)
            tracker.receive(ContactFrame.decode(bytes.baseAddress, count: 1))
            XCTAssertEqual(tracker.selection, 2)
            XCTAssertEqual(tracker.position, 0.72)
        }
    }

    func testMapsFullWidthAndTracksAcrossStrip() {
        var tracker = TrackpadTracking(topFraction: 0.12, controlCount: 5)
        tracker.receive(.contact(identifier: 1, x: 0, y: 0.89, began: true))
        XCTAssertEqual(tracker.selection, 0)
        tracker.receive(.contact(identifier: 1, x: 1, y: 0.70, began: false))
        XCTAssertEqual(tracker.selection, 4)
        tracker.receive(.lifted)
        XCTAssertNil(tracker.selection)
    }

    func testPreservesContinuousPositionWithinSameControl() {
        var tracker = TrackpadTracking(topFraction: 0.12, controlCount: 5)
        tracker.receive(.contact(identifier: 1, x: 0.41, y: 0.92, began: true))
        XCTAssertEqual(tracker.selection, 2)
        tracker.receive(.contact(identifier: 1, x: 0.46, y: 0.92, began: false))
        XCTAssertEqual(tracker.selection, 2)
        XCTAssertEqual(tracker.position, 0.46)
        tracker.receive(.lifted)
        XCTAssertNil(tracker.position)
    }

    func testCannotStartBelowStripOrFromAnExistingTouch() {
        var tracker = TrackpadTracking(topFraction: 0.12, controlCount: 5)
        tracker.receive(.contact(identifier: 1, x: 0.5, y: 0.87, began: true))
        tracker.receive(.contact(identifier: 1, x: 0.5, y: 0.98, began: false))
        XCTAssertNil(tracker.selection)
        var existingTouch = TrackpadTracking(topFraction: 0.12, controlCount: 5)
        existingTouch.receive(.contact(identifier: 2, x: 0.5, y: 0.98, began: false))
        XCTAssertNil(existingTouch.selection)
        existingTouch.receive(.lifted)
        existingTouch.receive(.contact(identifier: 3, x: 0.5, y: 0.98, began: false))
        XCTAssertEqual(existingTouch.selection, 2)
    }

    func testMultipleContactsCancelUntilLift() {
        var tracker = TrackpadTracking(topFraction: 0.12, controlCount: 5)
        tracker.receive(.contact(identifier: 1, x: 0.5, y: 0.98, began: true))
        XCTAssertEqual(tracker.selection, 2)
        tracker.receive(.ambiguous)
        tracker.receive(.contact(identifier: 1, x: 0.6, y: 0.98, began: false))
        XCTAssertNil(tracker.selection)
        tracker.receive(.lifted)
        tracker.receive(.contact(identifier: 2, x: 0.99, y: 0.98, began: true))
        XCTAssertEqual(tracker.selection, 4)
    }
}
