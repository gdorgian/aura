import XCTest
@testable import Biscuit

@MainActor
final class BiscuitEyesTests: XCTestCase {
    /// How far apart the two eyes are in height, size and turn, in artboard points and factors.
    private func difference(_ objects: [VectorObject]) throws -> Double {
        let names = try XCTUnwrap(try BiscuitScene.result.get().bindings.nameToObject["Noop Aura"])
        func value(_ node: String, _ key: String) -> Double { objects[names[node]!].values[key] ?? 0 }
        var worst = 0.0
        for key in ["y", "scaleX", "scaleY"] { worst = max(worst, abs(value("Aura eye left", key) - value("Aura eye right", key))) }
        worst = max(worst, abs(value("Aura eye left", "rotation") + value("Aura eye right", "rotation")), abs(value("Mood pose", "rotation")))
        for (l, r) in [(0, 0), (1, 3), (2, 2), (3, 1)] {
            let left = "Aura pupil path left_v\(l)", right = "Aura pupil path right_v\(r)"
            worst = max(worst, abs(value(left, "x") + value(right, "x")), abs(value(left, "y") - value(right, "y")))
            worst = max(worst, abs(value(left, "inDistance") - value(right, "outDistance")))
        }
        return worst
    }

    func testEveryStillHasMatchingEyes() throws {
        let scene = try BiscuitScene.result.get()
        for mood in BiscuitMood.allCases {
            for eyes in BiscuitEyeStyle.allCases {
                for framing in [BiscuitFraming.head, .body] {
                    let still = scene.still(mood: mood, outfits: [.glasses], color: .resting, framing: framing, eyes: eyes)
                    XCTAssertLessThan(try difference(still), 0.001, "\(mood) \(eyes)")
                }
            }
        }
    }

    func testTheyStayMatchedWhileItLivesAndIsScrolled() throws {
        for mood in [BiscuitMood.neutral, .curious, .playful, .skeptical, .proud] {
            var time = Date(timeIntervalSinceReferenceDate: 0)
            let biscuit = BiscuitController(mood: mood, frugal: true, framing: .head, behaviorSeed: 7, clock: { time })
            for step in 0..<1200 {
                time = Date(timeIntervalSinceReferenceDate: Double(step) * 0.1)
                if step % 60 == 30 { biscuit.reactToScroll(delta: step % 120 == 30 ? 40 : -40) }
                if step % 97 == 0 { biscuit.play(.lookAround) }
                XCTAssertLessThan(try difference(biscuit.pose(at: time, reducedMotion: false)), 0.02, "\(mood) at \(step)")
            }
        }
    }

    func testTheyStayMatchedThroughEveryMoment() throws {
        for moment in BiscuitMoment.allCases {
            var time = Date(timeIntervalSinceReferenceDate: 0)
            let biscuit = BiscuitController(mood: .neutral, frugal: true, framing: .head, behaviorSeed: 7, clock: { time })
            time = time.addingTimeInterval(3)
            biscuit.perform(moment)
            for _ in 0..<Int(moment.seconds * 20) {
                time = time.addingTimeInterval(0.05)
                XCTAssertLessThan(try difference(biscuit.pose(at: time, reducedMotion: false)), 0.02, "\(moment)")
            }
        }
    }

    func testAWinkStillTellsThemApart() throws {
        var time = Date(timeIntervalSinceReferenceDate: 0)
        let biscuit = BiscuitController(mood: .happy, behaviorSeed: 7, clock: { time })
        time = time.addingTimeInterval(3)
        biscuit.play(.wink)
        time = time.addingTimeInterval(0.35)
        XCTAssertGreaterThan(try difference(biscuit.pose(at: time, reducedMotion: false)), 0.3)
    }
}
