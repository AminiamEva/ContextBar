@testable import TrackpadInput
import XCTest

final class TrackpadTrackingTests: XCTestCase {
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
