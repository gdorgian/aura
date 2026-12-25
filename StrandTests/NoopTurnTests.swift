import CoreGraphics
import simd
import XCTest
@testable import NOOP_Staging

/// Who a touch belongs to, and how a medal, a chip and the Sober dial turn, run on and come to rest.
final class NoopTurnTests: XCTestCase {
    private let size = CGSize(width: 240, height: 240)
    private let middle = CGPoint(x: 120, y: 120)

    private func winner(_ hold: NoopTurnHold, from: CGPoint, _ dx: CGFloat, _ dy: CGFloat) -> NoopTurnHold.Winner? {
        hold.winner(from: from, to: CGPoint(x: from.x + dx, y: from.y + dy), in: size)
    }

    private func facing(_ c: NoopCoinTurn) -> Double { c.attitude.act([0, 0, 1]).z }
    private func upright(_ c: NoopCoinTurn) -> Double { c.attitude.act([0, 1, 0]).y }

    /// Runs it to rest; the frames it took.
    @discardableResult
    private func rest<T: NoopTurning>(_ t: inout T, frame: Double = 1.0 / 60) -> Int {
        var n = 0
        while t.moving, n < 1000 { t.advance(by: frame); n += 1 }
        XCTAssertFalse(t.moving)
        return n
    }

    // MARK: Who the touch belongs to

    func testEveryDragOnACoinTurnsIt() {
        for (dx, dy) in [(0, 6), (0, -6), (6, 0), (-6, 0), (4, 4)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(winner(.whole, from: middle, dx, dy), .turns)
            XCTAssertEqual(winner(.still, from: middle, dx, dy), .page)
        }
        XCTAssertNil(winner(.whole, from: middle, 1, 2))
    }

    func testOnlyTheRoundObjectIsHeld() {
        XCTAssertTrue(NoopTurnHold.whole.holds(middle, in: size))
        XCTAssertFalse(NoopTurnHold.whole.holds(CGPoint(x: 5, y: 5), in: size))
        XCTAssertFalse(NoopTurnHold.rim.holds(middle, in: size))
        XCTAssertTrue(NoopTurnHold.rim.holds(CGPoint(x: 120, y: 15), in: size))
        XCTAssertFalse(NoopTurnHold.rim.holds(CGPoint(x: 120, y: -4), in: size))
    }

    func testAlongTheRingTurnsItAndAnyOtherDragScrolls() {
        let top = CGPoint(x: 120, y: 25), right = CGPoint(x: 215, y: 120), corner = CGPoint(x: 187, y: 53)
        XCTAssertNil(winner(.rim, from: top, 5, 0))
        XCTAssertEqual(winner(.rim, from: top, 10, 2), .turns)
        XCTAssertEqual(winner(.rim, from: top, -10, 4), .turns)
        XCTAssertEqual(winner(.rim, from: corner, 7, 7), .turns)
        // Straight out from the middle: with more counters it brings the next one.
        XCTAssertEqual(winner(.rim, from: right, -12, 0), .page)
    }

    /// The owner's fault: a thumb that scrolls passes the sides of the ring. Within 30 degrees of straight up or down a resting
    /// dial never has it, wherever on the ring it starts; a running one, or one on a page that does not scroll, has it at its sides.
    func testASwipeUpOrDownIsThePagesWhileTheDialRests() {
        for degrees in stride(from: 0.0, through: 355, by: 5) {
            let a = degrees * .pi / 180, start = CGPoint(x: 120 + 95 * cos(a), y: 120 + 95 * sin(a))
            for lean in stride(from: -29.0, through: 29, by: 2) {
                for down in [-1.0, 1] {
                    let l = lean * .pi / 180, p = CGPoint(x: start.x + 20 * sin(l), y: start.y + 20 * cos(l) * down)
                    XCTAssertEqual(NoopTurnHold.rim.winner(from: start, to: p, in: size), .page, "\(degrees) \(lean)")
                }
            }
            let up = CGPoint(x: start.x, y: start.y - 20)
            XCTAssertEqual(NoopTurnHold.rim.winner(from: start, to: up, in: size, free: true), abs(cos(a)) >= 0.82 ? .turns : .page, "\(degrees)")
        }
    }

    func testSpeedIsOfTheLastMomentAndARestedFingerHasNone() {
        let path = (0...10).map { (at: CGPoint(x: CGFloat($0) * 10, y: 0), time: Double($0) * 0.01) }
        XCTAssertEqual(NoopTurnHold.speed(path, lifted: 0.105).dx, 1000, accuracy: 1)
        XCTAssertEqual(NoopTurnHold.speed(path, lifted: 0.3), .zero)
        XCTAssertEqual(NoopTurnHold.speed([], lifted: 1), .zero)
        // A flick so short it left two points is not lost.
        XCTAssertGreaterThan(NoopTurnHold.speed([(.zero, 0), (CGPoint(x: 30, y: 0), 0.016)], lifted: 0.02).dx, 1500)
    }

    #if os(iOS)
    /// The page's scroll, a paging row and a sheet's pull-down wait for the grip and stay out once it turns; a tap does not wait.
    @MainActor func testEveryOtherDragWaitsForTheGrip() {
        let turner = NoopTurner(NoopCoinTurn()), grip = NoopTurnGrip(turner), page = UIScrollView()
        XCTAssertTrue(grip.gestureRecognizer(grip, shouldBeRequiredToFailBy: page.panGestureRecognizer))
        XCTAssertFalse(grip.gestureRecognizer(grip, shouldRecognizeSimultaneouslyWith: page.panGestureRecognizer))
        XCTAssertFalse(grip.gestureRecognizer(grip, shouldBeRequiredToFailBy: UITapGestureRecognizer()))
    }

    private final class Finger: UITouch {
        var at = CGPoint.zero, time: TimeInterval = 0
        override func location(in view: UIView?) -> CGPoint { at }
        override var timestamp: TimeInterval { time }
    }

    /// A swipe up the right side of the dial, through the gesture itself; what the dial did, and the gesture's end.
    @MainActor private func swipeUpTheSide(page height: CGFloat, running: Bool) -> (turned: Bool, state: UIGestureRecognizer.State) {
        let page = UIScrollView(frame: CGRect(x: 0, y: 0, width: 240, height: 600)), view = UIView(frame: CGRect(origin: .zero, size: size))
        page.contentSize = CGSize(width: 240, height: height)
        page.addSubview(view)
        let turner = NoopTurner(NoopWheelTurn()), grip = NoopTurnGrip(turner)
        grip.hold = .rim
        view.addGestureRecognizer(grip)
        if running { turner.change { flick(&$0, 20) } }
        let finger = Finger(), event = UIEvent()
        finger.at = CGPoint(x: 215, y: 120)
        grip.touchesBegan([finger], with: event)
        let was = turner.turn.angle
        for i in 1...6 {
            finger.at.y -= 9
            finger.time = Double(i) / 60
            grip.touchesMoved([finger], with: event)
        }
        defer { turner.stop() }
        return (turner.turn.angle != was, grip.state)
    }

    @MainActor func testAScrollUpTheSideLeavesTheDialAtZero() {
        let onPage = swipeUpTheSide(page: 2000, running: false)
        XCTAssertFalse(onPage.turned)
        // iOS may already have put a failed gesture back to `possible`.
        XCTAssertTrue([.failed, .possible].contains(onPage.state))
        XCTAssertTrue(swipeUpTheSide(page: 2000, running: true).turned)
        XCTAssertTrue(swipeUpTheSide(page: 600, running: false).turned)
    }
    #endif

    // MARK: The coin

    func testPickingUpMovesNothingAndTheFrontFollowsTheFinger() {
        var coin = NoopCoinTurn()
        let before = coin.attitude
        coin.grab()
        XCTAssertEqual(coin.attitude, before)
        for back in [false, true] {
            // Down brings the top toward the eye on both faces; right carries the near side right.
            var a = NoopCoinTurn(backUp: back)
            let near = a.attitude.inverse.act([0, 0, 1])
            a.grab()
            a.drag(from: middle, to: CGPoint(x: 120, y: 150), in: size, over: 1.0 / 60)
            XCTAssertLessThan(a.attitude.act(near).y, -0.3)
            var b = NoopCoinTurn(backUp: back)
            b.grab()
            b.drag(from: middle, to: CGPoint(x: 150, y: 120), in: size, over: 1.0 / 60)
            XCTAssertGreaterThan(b.attitude.act(near).x, 0.3)
        }
    }

    func testItAlwaysRestsUprightOnAFace() {
        for i in 0..<24 {
            for speed in [0, 300, 900, 2500, 9000] as [CGFloat] {
                let a = CGFloat(i) / 24 * 2 * .pi
                var coin = NoopCoinTurn(backUp: i % 2 == 0)
                coin.grab()
                coin.drag(from: middle, to: CGPoint(x: 120 + 70 * cos(a), y: 120 + 70 * sin(a)), in: size, over: 1.0 / 60)
                coin.letGo(at: middle, speed: CGVector(dx: speed * cos(a), dy: speed * sin(a)), in: size)
                XCTAssertLessThan(rest(&coin), 60 * 3)
                XCTAssertGreaterThan(upright(coin), 0.99)
                XCTAssertEqual(facing(coin) < 0, coin.backUp)
                XCTAssertGreaterThan(abs(facing(coin)), 0.95)
            }
        }
    }

    func testAFlickCarriesOnAtTheFingersSpeedWithoutAJump() {
        var coin = NoopCoinTurn()
        coin.grab()
        coin.letGo(at: middle, speed: CGVector(dx: 1200, dy: 0), in: size)
        XCTAssertEqual(coin.spin.y, 5 * .pi, accuracy: 0.001)
        var turned = 0.0, last = coin.attitude, speed = coin.spin
        while coin.moving {
            coin.advance(by: 1.0 / 240)
            turned += (coin.attitude * last.inverse).angle
            XCTAssertLessThan(length(coin.spin - speed), 1.8)
            last = coin.attitude; speed = coin.spin
        }
        XCTAssertGreaterThan(turned, 2 * .pi)
    }

    func testASmallTurnComesBackAndPastTheEdgeItGoesOver() {
        for (way, back) in [(80, false), (160, true)] as [(CGFloat, Bool)] {
            var coin = NoopCoinTurn()
            coin.grab()
            coin.drag(from: .zero, to: CGPoint(x: way, y: 0), in: size, over: 1.0 / 60)
            coin.letGo(at: middle, speed: .zero, in: size)
            rest(&coin)
            XCTAssertEqual(coin.backUp, back)
        }
    }

    /// Tumbled over its top it lands on the face it left, never upside down and never with a swivel.
    func testATumbleUpOrDownLandsOnTheSameFace() {
        for speed in stride(from: -3000, through: 3000, by: 250) {
            var coin = NoopCoinTurn()
            coin.grab()
            coin.letGo(at: middle, speed: CGVector(dx: 0, dy: CGFloat(speed)), in: size)
            rest(&coin)
            XCTAssertFalse(coin.backUp, "\(speed)")
        }
    }

    func testATapTurnsItOverAndATapOnASpinOnlyStopsIt() {
        var coin = NoopCoinTurn()
        for back in [true, false, true] {
            coin.grab()
            coin.tap(at: CGPoint(x: back ? 200 : 40, y: 120), in: size)
            rest(&coin)
            XCTAssertEqual(coin.backUp, back)
        }
        coin.grab()
        coin.letGo(at: middle, speed: CGVector(dx: 2000, dy: 0), in: size)
        coin.advance(by: 0.05)
        let was = coin.attitude
        coin.grab()
        XCTAssertFalse(coin.moving)
        XCTAssertEqual(coin.attitude, was)
        let up = facing(coin) < 0
        coin.tap(at: middle, in: size)
        rest(&coin)
        XCTAssertEqual(coin.backUp, up)
    }

    func testAHalfTurnClicksOnItsEdgeAndOnItsFace() {
        var coin = NoopCoinTurn(), clicks: [NoopTurnClick] = []
        XCTAssertNil(coin.click())
        coin.grab()
        coin.tap(at: middle, in: size)
        while coin.moving { coin.advance(by: 1.0 / 60); if let c = coin.click() { clicks.append(c) } }
        XCTAssertEqual(clicks, [.edge, .face])
    }

    func testTheSameMotionAtSixtyAndAHundredAndTwenty() {
        func end(_ rate: Double) -> simd_quatd {
            var coin = NoopCoinTurn()
            coin.grab()
            coin.letGo(at: middle, speed: CGVector(dx: 900, dy: 200), in: size)
            for _ in 0..<Int(rate / 5) { coin.advance(by: 1 / rate) }
            return coin.attitude
        }
        XCTAssertLessThan((end(60) * end(120).inverse).angle.magnitude.truncatingRemainder(dividingBy: 2 * .pi), 0.02)
    }

    // MARK: The dial

    private func flicked(_ speed: CGFloat, notches: Int = 60) -> NoopWheelTurn {
        var wheel = NoopWheelTurn()
        wheel.notches = notches
        flick(&wheel, speed)
        return wheel
    }

    /// Along the top of the ring, `speed` in radians a second.
    private func flick(_ wheel: inout NoopWheelTurn, _ speed: CGFloat) {
        let top = CGPoint(x: 120, y: 20)
        wheel.grab()
        wheel.drag(from: top, to: CGPoint(x: 121, y: 20), in: size, over: 1.0 / 60)
        wheel.letGo(at: top, speed: CGVector(dx: speed * 100, dy: 0), in: size)
    }

    func testTheWheelGoesOneToOneWithTheFinger() {
        var wheel = NoopWheelTurn(), last = CGPoint(x: 120, y: 20)
        wheel.grab()
        for i in 1...180 {
            let a = Double(i) / 90 * .pi / 2, p = CGPoint(x: 120 + 100 * sin(a), y: 120 - 100 * cos(a))
            wheel.drag(from: last, to: p, in: size, over: 1.0 / 60)
            last = p
        }
        XCTAssertEqual(wheel.angle, .pi, accuracy: 0.02)
        wheel.letGo(at: last, speed: .zero, in: size)
        rest(&wheel)
        XCTAssertEqual(wheel.angle, 0)
    }

    /// The owner's fault: a scroll that begins on the ring leaves it exactly where it stood, without a click.
    func testAScrollThatBeginsOnTheRingTurnsNothing() {
        var wheel = NoopWheelTurn()
        wheel.grab()
        wheel.letGo(at: .zero, speed: .zero, in: size)
        for _ in 0..<60 {
            wheel.advance(by: 1.0 / 60)
            XCTAssertEqual(wheel.angle, 0)
            XCTAssertNil(wheel.click())
            XCTAssertNil(wheel.hum)
        }
        XCTAssertFalse(wheel.moving)
    }

    func testAFlickTooQuickToBeSeenMovingIsNotLost() {
        var wheel = NoopWheelTurn()
        for least in [12.0, 20] {
            wheel.grab()
            wheel.letGo(at: CGPoint(x: 120, y: 20), speed: CGVector(dx: 1200, dy: 0), in: size)
            XCTAssertGreaterThan(wheel.spin, least - 0.1)
        }
    }

    func testAStrongFlickRunsManyTurnsAndTheBearingOnlySlowsIt() {
        for way in [1.0, -1] as [CGFloat] {
            var wheel = flicked(25 * way), last = abs(wheel.spin), turned = 0.0, was = wheel.angle, time = 0.0
            while wheel.moving {
                wheel.advance(by: 1.0 / 120)
                time += 1.0 / 120
                guard wheel.moving else { break }
                XCTAssertLessThanOrEqual(abs(wheel.spin), last + 0.001)
                // No snap at the end either.
                XCTAssertLessThan(last - abs(wheel.spin), 0.1)
                last = abs(wheel.spin)
                turned += wheel.angle - was
                was = wheel.angle
            }
            XCTAssertGreaterThan(turned * way, 12 * 2 * .pi)
            XCTAssertGreaterThan(time, 8)
            XCTAssertLessThan(time, 16)
        }
    }

    func testItAlwaysStopsWithTheLinesInTheirPlace() {
        for speed in stride(from: -44.0, through: 44, by: 0.7) {
            var wheel = flicked(speed), angle = wheel.angle
            for _ in 0..<3000 where wheel.moving {
                wheel.advance(by: 1.0 / 60)
                if wheel.moving { angle = wheel.angle }
            }
            XCTAssertFalse(wheel.moving, "\(speed)")
            XCTAssertEqual(wheel.angle, 0)
            let off = angle.remainder(dividingBy: 2 * .pi)
            XCTAssertLessThan(abs(off), 0.02, "a snap of \(off) after a flick of \(speed)")
        }
    }

    func testAnotherFlickAddsSpeedAndAFingerStopsIt() {
        var wheel = flicked(15)
        flick(&wheel, 15)
        XCTAssertGreaterThan(wheel.spin, 25)
        for _ in 0..<5 { flick(&wheel, 30) }
        XCTAssertLessThanOrEqual(wheel.spin, NoopWheelTurn.fastest)
        // Against the way it runs nothing is added.
        flick(&wheel, -10)
        XCTAssertEqual(wheel.spin, -10, accuracy: 0.1)
        wheel.grab()
        for _ in 0..<12 { wheel.advance(by: 1.0 / 60) }
        XCTAssertLessThan(abs(wheel.spin), 0.5)
    }

    func testItRunsUntilItsLastSlowWayHome() {
        var wheel = NoopWheelTurn()
        XCTAssertFalse(wheel.runs)
        flick(&wheel, 10)
        XCTAssertTrue(wheel.runs)
        while wheel.moving {
            wheel.advance(by: 1.0 / 60)
            XCTAssertEqual(wheel.runs, abs(wheel.spin) > 1)
        }
        // A small turn let go: it swims home, and nobody flicked it.
        wheel.grab()
        wheel.drag(from: CGPoint(x: 120, y: 20), to: CGPoint(x: 180, y: 40), in: size, over: 0.5)
        wheel.letGo(at: CGPoint(x: 180, y: 40), speed: .zero, in: size)
        XCTAssertFalse(wheel.runs)
    }

    /// What `PlayTests` does on the phone: a flick at the top of the dial, two seconds apart, then a swipe up its left side. At its
    /// first numbers (750 points a second, shares of the 302 points with the glow) no finger was on the ring and nothing ran.
    func testThePhoneTestsFlicksAreOnTheRingAndStillRunAtTheNextTouch() {
        let dial = CGSize(width: 236, height: 236)
        func at(_ x: Double, _ y: Double, of side: Double = 236) -> CGPoint { CGPoint(x: 118 + (x - 0.5) * side, y: 118 + (y - 0.5) * side) }
        XCTAssertFalse(NoopTurnHold.rim.holds(at(0.25, 0.10, of: 302), in: dial))
        XCTAssertFalse(NoopTurnHold.rim.holds(at(0.05, 0.5, of: 302), in: dial))
        let start = at(0.25, 0.10), end = at(0.90, 0.02), side = at(0.05, 0.5), long = hypot(end.x - start.x, end.y - start.y)
        XCTAssertTrue(NoopTurnHold.rim.holds(start, in: dial))
        XCTAssertTrue(NoopTurnHold.rim.holds(side, in: dial))
        XCTAssertEqual(NoopTurnHold.rim.winner(from: start, to: end, in: dial), .turns)
        for (speed, runs) in [(750.0, false), (2500, true)] {
            var wheel = NoopWheelTurn()
            for wait in [2.0, 2, 4] {
                wheel.grab()
                wheel.letGo(at: end, speed: CGVector(dx: (end.x - start.x) / long * speed, dy: (end.y - start.y) / long * speed), in: dial)
                for _ in 0..<Int(wait * 60) { wheel.advance(by: 1.0 / 60) }
            }
            XCTAssertEqual(wheel.runs, runs, "\(speed)")
            XCTAssertEqual(NoopTurnHold.rim.winner(from: side, to: at(0.05, 0.4), in: dial, free: wheel.runs), runs ? .turns : .page)
        }
    }

    func testTicksMeltIntoAHumAndComeApartAgain() {
        XCTAssertEqual(NoopWheelTurn.melt(14), 0)
        XCTAssertEqual(NoopWheelTurn.melt(22), 0.5)
        XCTAssertEqual(NoopWheelTurn.melt(30), 1)
        var wheel = flicked(25), last = 0.0, ticksInHum = 0, ticks = 0, home = 0, strongest = 0.0
        while wheel.moving {
            wheel.advance(by: 1.0 / 120)
            let hum = wheel.hum?.strength ?? 0
            XCTAssertLessThan(abs(hum - last), last == 0 && hum > 0.3 ? 1 : 0.03)
            last = hum
            strongest = max(strongest, hum)
            switch wheel.click() {
            case .notch(let strength, _)?:
                if wheel.melt >= 0.95 { ticksInHum += 1 }
                ticks += 1
                XCTAssertLessThanOrEqual(strength, 0.45)
            case .home?: home += 1
            default: break
            }
        }
        if wheel.click() == .home { home += 1 }
        XCTAssertEqual(ticksInHum, 0)
        XCTAssertGreaterThan(ticks, 40)
        XCTAssertEqual(home, 1)
        XCTAssertNil(wheel.hum)
        XCTAssertGreaterThan(strongest, 0.3)
        XCTAssertLessThan(strongest, 0.45)
    }

    /// More than three flashes a second can hurt: by then no bright part goes round any more.
    func testNothingFlickersAtSpeed() {
        for notches in [30, 60, 73, 90] {
            var wheel = flicked(40, notches: notches)
            while wheel.moving {
                wheel.advance(by: 1.0 / 60)
                if abs(wheel.spin) >= 2.5 * 2 * .pi { XCTAssertEqual(wheel.melt * wheel.even, 1, accuracy: 0.001) }
            }
        }
    }

    func testReduceMotionTurnsWithTheFingerButDoesNotRunOn() {
        var wheel = NoopWheelTurn()
        wheel.calm = true
        flick(&wheel, 30)
        XCTAssertEqual(wheel.spin, 0)
        XCTAssertNil(wheel.hum)
        XCTAssertEqual(wheel.light, 0)
        XCTAssertLessThan(rest(&wheel), 180)
        XCTAssertTrue(wheel.calm)
    }

    func testAFingerAcrossTheMiddleDoesNotMakeTheWheelLeap() {
        var wheel = NoopWheelTurn()
        wheel.grab()
        for x in stride(from: 20.0, to: 220, by: 4) {
            let was = wheel.angle
            wheel.drag(from: CGPoint(x: x, y: 118), to: CGPoint(x: x + 4, y: 119), in: size, over: 1.0 / 60)
            XCTAssertLessThan(abs(wheel.angle - was), 0.05)
        }
    }
}
