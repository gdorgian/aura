import XCTest
@testable import Biscuit

final class BiscuitRoamTests: XCTestCase {
    func testSameSeedSameChoices() {
        var a = BiscuitRoamPlanner(seed: 7), b = BiscuitRoamPlanner(seed: 7)
        for _ in 0..<20 {
            XCTAssertEqual(a.wait(liveliness: .usual), b.wait(liveliness: .usual))
            XCTAssertEqual(a.next(mood: .happy, lying: false), b.next(mood: .happy, lying: false))
            a.answered(); b.answered()
        }
    }

    func testIgnoredBiscuitWaitsLongerThenLiesDownThenDozes() {
        var planner = BiscuitRoamPlanner(seed: 1)
        let first = planner.wait(liveliness: .usual)
        XCTAssert((40...100).contains(first))
        for _ in 0..<BiscuitRoamPlanner.boredAfter {
            XCTAssertNotEqual(planner.next(mood: .neutral, lying: false), .lieDown)
        }
        XCTAssertGreaterThanOrEqual(planner.wait(liveliness: .usual), 40 * 2.5)
        XCTAssertEqual(planner.next(mood: .neutral, lying: false), .lieDown)
        XCTAssertEqual(planner.next(mood: .neutral, lying: true), .doze)
    }

    func testAnsweringStartsBoredomOver() {
        var planner = BiscuitRoamPlanner(seed: 3)
        for _ in 0..<5 { _ = planner.next(mood: .happy, lying: false) }
        planner.answered()
        XCTAssertEqual(planner.unanswered, 0)
        XCTAssertNotEqual(planner.next(mood: .happy, lying: false), .lieDown)
    }

    func testMoodsPickTheirActions() {
        var planner = BiscuitRoamPlanner(seed: 9)
        XCTAssertEqual(planner.next(mood: .sleepy, lying: false), .lieDown)
        planner.answered()
        XCTAssertEqual(planner.next(mood: .worried, lying: false), .pace)
        for still in [BiscuitMood.asleep, .angry, .focused, .scared, .listening] {
            planner.answered()
            XCTAssertNil(planner.next(mood: still, lying: false), still.rawValue)
        }
    }

    func testLivelinessScalesTheWait() {
        var calm = BiscuitRoamPlanner(seed: 5), lively = BiscuitRoamPlanner(seed: 5)
        XCTAssertGreaterThan(calm.wait(liveliness: .calm), lively.wait(liveliness: .lively))
    }
}
