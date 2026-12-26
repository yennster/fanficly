import XCTest
@testable import Fanficly

/// An app-wide alert with two or more windows open (RM-041): one window shows it.
@MainActor
final class OneWindowClaimTests: XCTestCase {
    func test_theFirstActiveWindowTakesIt() {
        let claim = OneWindowClaim()
        let back = UUID(), front = UUID()
        claim.update(isUp: true, window: back, isActive: false)
        XCTAssertFalse(claim.shows(in: back), "not a window out of sight")
        claim.update(isUp: true, window: front, isActive: true)
        claim.update(isUp: true, window: back, isActive: true)
        XCTAssertTrue(claim.shows(in: front))
        XCTAssertFalse(claim.shows(in: back), "never two at once")
    }

    func test_goneOrClosed_letsAnotherWindowTakeTheNext() {
        let claim = OneWindowClaim()
        let first = UUID(), second = UUID()
        claim.update(isUp: true, window: first, isActive: true)
        claim.leave(first)
        claim.update(isUp: true, window: second, isActive: true)
        XCTAssertTrue(claim.shows(in: second), "the holder closed")

        claim.update(isUp: false, window: second, isActive: true)
        XCTAssertNil(claim.holder)
    }
}
