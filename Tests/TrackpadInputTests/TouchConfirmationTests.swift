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
