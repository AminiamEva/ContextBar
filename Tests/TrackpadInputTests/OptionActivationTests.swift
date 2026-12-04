import TrackpadInput
import XCTest

final class OptionActivationTests: XCTestCase {
    func testOnlyAggregateFlagChangesActivation() {
        var option = OptionActivation()
        XCTAssertNil(option.observe(optionHeld: false))
        XCTAssertEqual(option.observe(optionHeld: true), true)
        // Holding both Option keys and releasing one leaves the flag set.
        XCTAssertNil(option.observe(optionHeld: true))
        XCTAssertEqual(option.observe(optionHeld: false), false)
    }

    func testFocusLossRequiresReleaseWhenOptionWasHeld() {
        var option = OptionActivation()
        XCTAssertEqual(option.observe(optionHeld: true), true)
        XCTAssertEqual(option.reset(optionHeld: true), false)
        XCTAssertNil(option.observe(optionHeld: true))
        XCTAssertNil(option.observe(optionHeld: false))
        XCTAssertEqual(option.observe(optionHeld: true), true)
    }

    func testListenerStartedWhileOptionHeldWaitsForNextPress() {
        var option = OptionActivation()
        XCTAssertNil(option.reset(optionHeld: true))
        XCTAssertNil(option.observe(optionHeld: true))
        XCTAssertNil(option.observe(optionHeld: false))
        XCTAssertEqual(option.observe(optionHeld: true), true)
    }
}
