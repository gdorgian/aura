import XCTest
@testable import Biscuit

@MainActor
final class BiscuitControllerActsTests: XCTestCase {
    private var time = Date(timeIntervalSinceReferenceDate: 0)

    private func controller(_ mood: BiscuitMood, acts: Bool) -> BiscuitController {
        let c = BiscuitController(mood: mood, frugal: true, framing: .head, behaviorSeed: 9, clock: { [unowned self] in time })
        c.actsOnItsOwn = acts
        return c
    }

    /// Drives a frugal controller the way the view does: frames while it moves, asleep until the next beat.
    /// Returns how many seconds it spent drawing.
    private func run(_ c: BiscuitController, seconds: Double) -> Double {
        let end = time.addingTimeInterval(seconds)
        var drawing = 0.0
        while time < end {
            _ = c.pose(at: time, reducedMotion: false)
            if c.isMoving(at: time) { time += 1.0 / 30; drawing += 1.0 / 30 }
            else { time = max(time.addingTimeInterval(1.0 / 30), c.nextBeat(after: time)) }
        }
        return drawing
    }

    func testSleepyTabBiscuitYawnsOnItsOwn() {
        let c = controller(.sleepy, acts: true)
        _ = run(c, seconds: 3)
        var sawClip = false
        let end = time.addingTimeInterval(300)
        while time < end, !sawClip {
            _ = c.pose(at: time, reducedMotion: false)
            sawClip = c.isMovingQuickly(at: time) && c.debugClip != nil
            time += 1.0 / 30
        }
        XCTAssertTrue(sawClip)
    }

    /// The cost of acting: over ten minutes the frugal Biscuit draws only a few seconds more.
    func testActsCostLittleDrawing() {
        let quiet = controller(.happy, acts: false)
        let lively = controller(.happy, acts: true)
        let start = time
        let a = run(quiet, seconds: 600)
        time = start
        let b = run(lively, seconds: 600)
        XCTAssertLessThan(b - a, 40, "drew \(a) s without acts, \(b) s with")
    }

    func testNewMoodGreetedWithItsClip() {
        let c = controller(.neutral, acts: true)
        _ = run(c, seconds: 3)
        c.mood = .proud
        XCTAssertEqual(c.debugClip, BiscuitAnimation.nod.rawValue)
        let off = controller(.neutral, acts: false)
        _ = run(off, seconds: 3)
        off.mood = .proud
        XCTAssertNil(off.debugClip)
    }
}
