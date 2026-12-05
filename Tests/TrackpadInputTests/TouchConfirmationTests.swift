import TrackpadInput
import XCTest

final class TouchConfirmationTests: XCTestCase {
    func testRequiresContactAndConfirmsOnlyOnce() {
        var state = TouchConfirmation()
        XCTAssertFalse(state.confirm())
        state.updateContact(present: true)
        XCTAssertTrue(state.isReady)
        XCTAssertTrue(state.confirm())
        state.updateContact(present: true)
        XCTAssertFalse(state.confirm())
    }

    func testPressReleaseMustHaveTheSameEventNumber() {
        var pair = TrackpadPressPair()
        XCTAssertFalse(pair.begin(number: -1))
        XCTAssertTrue(pair.begin(number: 41))
        XCTAssertFalse(pair.begin(number: 42))
        XCTAssertFalse(pair.matches(number: 42))
        XCTAssertFalse(pair.end(number: 42))
        XCTAssertTrue(pair.matches(number: 41))
        XCTAssertTrue(pair.end(number: 41))
        XCTAssertFalse(pair.isPaired)
    }

    func testZeroNumberCanPairWithZeroRelease() {
        var pair = TrackpadPressPair()
        XCTAssertTrue(pair.begin(number: 0))
        XCTAssertFalse(pair.end(number: 1))
        XCTAssertTrue(pair.end(number: 0))
        XCTAssertFalse(pair.isPaired)
    }

    func testLiftCancelsAndNewContactAllowsAnotherAction() {
        var state = TouchConfirmation()
        state.updateContact(present: true)
        state.updateContact(present: false)
        XCTAssertFalse(state.confirm())
        state.updateContact(present: true)
        XCTAssertTrue(state.confirm())
        state.updateContact(present: false)
        state.updateContact(present: true)
        XCTAssertTrue(state.confirm())
    }
}
