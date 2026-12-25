import XCTest
@testable import Biscuit

@MainActor
final class BiscuitMomentTests: XCTestCase {
    private final class Clock { var now = Date(timeIntervalSinceReferenceDate: 1000) }

    private func biscuit(_ clock: Clock, mood: BiscuitMood = .neutral) -> BiscuitController {
        BiscuitController(mood: mood, appearsOnStart: false, frugal: true, framing: .head, behaviorSeed: 4, clock: { clock.now })
    }

    private func value(_ objects: [VectorObject], _ node: String, _ key: String) throws -> Double {
        let id = try XCTUnwrap(try BiscuitScene.result.get().bindings.nameToObject["Noop Aura"]?[node])
        return objects[id].values[key] ?? (key.hasPrefix("scale") ? 1 : 0)
    }

    /// One that does not hold gives the app's own Biscuit back by itself.
    func testAMomentEndsByItself() {
        let clock = Clock(), b = biscuit(clock)
        b.perform(.drink)
        _ = b.pose(at: clock.now, reducedMotion: false)
        XCTAssertNotNil(b.props)
        XCTAssertTrue(b.isMoving(at: clock.now))
        clock.now += BiscuitMoment.drink.seconds + 0.1
        _ = b.pose(at: clock.now, reducedMotion: false)
        XCTAssertNil(b.props)
        XCTAssertNil(b.moment)
    }

    /// The blanket stays, without costing frames, until something ends it.
    func testAHeldMomentRestsUntilItIsEnded() {
        let clock = Clock(), b = biscuit(clock, mood: .asleep)
        b.perform(.tucked)
        for _ in 0..<60 { clock.now += 0.1; _ = b.pose(at: clock.now, reducedMotion: false) }
        XCTAssertEqual(b.moment, .tucked)
        XCTAssertFalse(b.isMovingQuickly(at: clock.now))
        b.endMoment()
        clock.now += 0.5
        _ = b.pose(at: clock.now, reducedMotion: false)
        XCTAssertNil(b.moment)
    }

    /// Reduce Motion shows one frame of it, the same however long it has run.
    func testReduceMotionHoldsOneFrame() throws {
        let clock = Clock(), b = biscuit(clock)
        b.perform(.rain)
        let first = b.pose(at: clock.now, reducedMotion: true)
        clock.now += 2
        let later = b.pose(at: clock.now, reducedMotion: true)
        XCTAssertEqual(try value(first, "Reaction", "scaleY"), try value(later, "Reaction", "scaleY"))
        XCTAssertEqual(b.props?.t, BiscuitMoment.rain.still)
    }

    /// Every moment that ends by itself starts and ends at rest, so nothing jumps.
    func testMomentsStartAndEndAtRest() {
        for moment in BiscuitMoment.allCases where !moment.holds && moment != .purr {
            for t in [0, moment.seconds] {
                let m = BiscuitMotion(moment, at: t)
                XCTAssertEqual(m.scaleX, 1, accuracy: 0.03, "\(moment) \(t)")
                XCTAssertEqual(m.scaleY, 1, accuracy: 0.03, "\(moment) \(t)")
                XCTAssertEqual(m.x, 0, accuracy: 0.5, "\(moment) \(t)")
                XCTAssertEqual(m.y, 0, accuracy: 0.5, "\(moment) \(t)")
                XCTAssertEqual(m.tilt, 0, accuracy: 0.02, "\(moment) \(t)")
                XCTAssertEqual(m.wet, 0, accuracy: 0.01, "\(moment) \(t)")
            }
        }
    }

    /// Back and forth is a stroke; a straight pull and a tap are not.
    func testStroking() {
        let clock = Clock(), b = biscuit(clock)
        var said: [BiscuitReaction] = []
        b.onReaction = { said.append($0) }
        let size = CGSize(width: 66, height: 66)
        func drag(_ xs: [Double]) {
            b.touchBegan(at: CGPoint(x: xs[0], y: 33), in: size)
            for x in xs { clock.now += 0.03; b.touchMoved(to: CGPoint(x: x, y: 33), in: size); _ = b.pose(at: clock.now, reducedMotion: false) }
            b.touchEnded()
        }
        drag([10, 20, 30, 40, 50, 60])
        XCTAssertFalse(said.contains { if case .purr = $0 { true } else { false } })
        clock.now += 3
        drag([15, 30, 45, 30, 15, 30, 45, 30, 15])
        XCTAssertTrue(said.contains { if case .purr = $0 { true } else { false } })
        XCTAssertEqual(b.moment, .purr)
        clock.now += 1.5
        _ = b.pose(at: clock.now, reducedMotion: false)
        XCTAssertNil(b.moment)
    }

    /// What it keeps on afterwards costs no frames, stays put, and gives way to the next thing it does.
    func testALookIsKeptStill() {
        let clock = Clock(), b = biscuit(clock)
        b.perform(.pant)
        b.look = .sweatband
        clock.now += BiscuitMoment.pant.seconds + 0.1
        _ = b.pose(at: clock.now, reducedMotion: false)
        XCTAssertNil(b.moment)
        XCTAssertEqual(b.props?.look, .sweatband)
        b.play(.nod)
        XCTAssertNil(b.moment)
        b.perform(.umbrella)
        _ = b.pose(at: clock.now, reducedMotion: false)
        XCTAssertEqual(b.moment, .umbrella)
        b.look = nil
        clock.now += BiscuitMoment.umbrella.seconds + 0.1
        _ = b.pose(at: clock.now, reducedMotion: false)
        XCTAssertNil(b.props)
    }

    /// Behind on water the coat is paler, never lighter to the eyes than its own colour by much.
    func testADryCoatKeepsItsDepth() throws {
        let clock = Clock(), b = biscuit(clock)
        func coat() throws -> [Double] {
            _ = b.pose(at: clock.now, reducedMotion: false)
            let bits = UInt32(try XCTUnwrap(b.props).coat)
            return [16, 8, 0].map { Double((bits >> UInt32($0)) & 255) }
        }
        func depth(_ c: [Double]) -> Double { 0.3 * c[0] + 0.59 * c[1] + 0.11 * c[2] }
        clock.now += 3
        b.look = .glass
        let own = try coat()
        b.parched = true
        let dry = try coat()
        XCTAssertEqual(depth(own), depth(dry), accuracy: 3)
        XCTAssertLessThan(dry.max()! - dry.min()!, own.max()! - own.min()!)
    }
}
