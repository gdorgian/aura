import XCTest
@testable import Biscuit

final class BiscuitActsTests: XCTestCase {
    /// Samples at 30 fps for `seconds` and returns each act with its time.
    private func acts(_ scheduler: inout BiscuitBehaviorScheduler, mood: BiscuitMood,
                      from start: Double = 0, seconds: Double) -> [(Double, BiscuitAnimation)] {
        var found: [(Double, BiscuitAnimation)] = []
        var t = start
        while t < start + seconds {
            if let act = scheduler.sample(at: t, mood: mood).act {
                found.append((t, act))
                // What the controller does when it plays one: the eyes rest for the clip.
                scheduler.noteAct(at: t, until: t + 2.5)
            }
            t += 1.0 / 30
        }
        return found
    }

    func testOffByDefault() {
        var s = BiscuitBehaviorScheduler(seed: 7)
        XCTAssertTrue(acts(&s, mood: .happy, seconds: 600).isEmpty)
    }

    func testActsSuitTheMood() {
        var s = BiscuitBehaviorScheduler(seed: 7); s.acts = true
        let sleepy = acts(&s, mood: .sleepy, seconds: 600)
        XCTAssertFalse(sleepy.isEmpty)
        XCTAssertTrue(sleepy.allSatisfy { [.yawn, .stretch].contains($0.1) })
        var h = BiscuitBehaviorScheduler(seed: 7); h.acts = true
        let happy = acts(&h, mood: .happy, seconds: 600)
        XCTAssertTrue(happy.allSatisfy { [.wink, .bounce, .wave, .stretch, .shrug].contains($0.1) })
    }

    func testNoneWhileAsleepAngryOrListening() {
        for mood in [BiscuitMood.asleep, .angry, .listening, .focused, .overwhelmed] {
            var s = BiscuitBehaviorScheduler(seed: 3); s.acts = true
            XCTAssertTrue(acts(&s, mood: mood, seconds: 900).isEmpty, "\(mood)")
        }
    }

    /// Never sooner than the mood's shortest gap, and an ignored Biscuit slows down.
    func testSpacingAndSlowingDown() {
        var s = BiscuitBehaviorScheduler(seed: 11); s.acts = true
        let times = acts(&s, mood: .happy, seconds: 1800).map(\.0)
        XCTAssertGreaterThan(times.count, 4)
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        XCTAssertGreaterThanOrEqual(gaps.min() ?? 0, 45)
        XCTAssertGreaterThan(gaps.suffix(3).reduce(0, +), gaps.prefix(3).reduce(0, +))
        // Capped: never more than three times the longest gap plus the clip.
        XCTAssertLessThanOrEqual(gaps.max() ?? 0, 90 * 3 + 3)
    }

    /// A touch resets the count, so the next act comes at the ordinary pace.
    func testTouchResetsRestlessness() {
        var s = BiscuitBehaviorScheduler(seed: 5); s.acts = true
        _ = acts(&s, mood: .happy, seconds: 900)
        s.noteInteraction(at: 900, until: 901)
        let next = acts(&s, mood: .happy, from: 900, seconds: 300).first?.0 ?? .infinity
        XCTAssertLessThanOrEqual(next - 901, 90 + 1)
    }

    /// A frugal view sleeps until nextEvent; the act must be one of those wake-ups.
    func testFrugalWakesForTheAct() {
        var s = BiscuitBehaviorScheduler(seed: 9); s.acts = true; s.breathsOnly = true
        var t = 0.0, woke: [Double] = []
        while t < 600 {
            if s.sample(at: t, mood: .sleepy).act != nil { woke.append(t); s.noteAct(at: t, until: t + 2.5) }
            // Jump straight to the next beat, the way the frugal view does when nothing moves.
            let next = s.isMoving(at: t) ? t + 1.0 / 30 : s.nextEvent(after: t)
            t = max(t + 1.0 / 30, next)
        }
        XCTAssertFalse(woke.isEmpty)
    }
}
