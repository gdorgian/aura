import XCTest
@testable import StrandFitness

final class TallyTapGuardTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_800_000_000)

    func testASecondPressOfTheSameDrawnButtonIsOneTap() {
        var g = TallyTapGuard()
        XCTAssertTrue(g.accepts("pushups", revision: 4, at: t))
        XCTAssertFalse(g.accepts("pushups", revision: 4, at: t.addingTimeInterval(2)))
        // Redrawn with the new count: a new set, however soon.
        XCTAssertTrue(g.accepts("pushups", revision: 5, at: t.addingTimeInterval(2.5)))
    }

    func testAButtonThatWasNeverRedrawnWorksAgain() {
        var g = TallyTapGuard()
        XCTAssertTrue(g.accepts("pushups", revision: 4, at: t))
        XCTAssertTrue(g.accepts("pushups", revision: 4, at: t.addingTimeInterval(11)))
    }

    func testAButtonWithNoRevisionDropsOnlyADoublePress() {
        var g = TallyTapGuard()
        XCTAssertTrue(g.accepts("pushups", revision: nil, at: t))
        XCTAssertFalse(g.accepts("pushups", revision: nil, at: t.addingTimeInterval(0.6)))
        XCTAssertTrue(g.accepts("pushups", revision: nil, at: t.addingTimeInterval(3)))
    }

    func testMovesDoNotBlockEachOtherAndAFailedTapCanBeRepeated() {
        var g = TallyTapGuard()
        XCTAssertTrue(g.accepts("pushups", revision: 4, at: t))
        XCTAssertTrue(g.accepts("squats", revision: 4, at: t))
        g.forget("pushups")
        XCTAssertTrue(g.accepts("pushups", revision: 4, at: t.addingTimeInterval(1)))
    }
}
