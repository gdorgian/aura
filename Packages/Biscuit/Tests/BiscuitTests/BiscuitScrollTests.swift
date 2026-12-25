import XCTest
@testable import Biscuit

@MainActor
final class BiscuitScrollTests: XCTestCase {
    private var time = Date(timeIntervalSinceReferenceDate: 0)

    private func controller() -> BiscuitController {
        BiscuitController(frugal: true, framing: .head, behaviorSeed: 9, clock: { [unowned self] in time })
    }

    func testUnder20PointsDoesNotReact() {
        let c = controller()
        for _ in 0..<9 { c.reactToScroll(delta: 2); time += 1.0 / 60 }
        XCTAssertEqual(c.debugScrollReactions, 0)
    }

    func testLongScrollOneWayReactsOnce() {
        let c = controller()
        var count = 0
        for _ in 0..<300 {
            let before = c.debugScrollReactions
            c.reactToScroll(delta: 2)
            if c.debugScrollReactions != before { count += 1 }
            time += 1.0 / 60
        }
        XCTAssertEqual(count, 1)
        XCTAssertEqual(c.lastAnimation, .scrollDown)
    }

    func testTurningAroundReactsAgain() {
        let c = controller()
        for _ in 0..<20 { c.reactToScroll(delta: 2); time += 1.0 / 60 }
        XCTAssertEqual(c.lastAnimation, .scrollDown)
        for _ in 0..<20 { c.reactToScroll(delta: -2); time += 1.0 / 60 }
        XCTAssertEqual(c.lastAnimation, .scrollUp)
        XCTAssertEqual(c.debugScrollReactions, 2)
    }

    func testSameDirectionAfterARestReactsAgain() {
        let c = controller()
        for _ in 0..<20 { c.reactToScroll(delta: 2); time += 1.0 / 60 }
        time += 3
        for _ in 0..<20 { c.reactToScroll(delta: 2); time += 1.0 / 60 }
        XCTAssertEqual(c.debugScrollReactions, 2)
    }
}
