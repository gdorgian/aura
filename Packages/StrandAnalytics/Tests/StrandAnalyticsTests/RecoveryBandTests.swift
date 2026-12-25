import XCTest
@testable import StrandAnalytics

final class RecoveryBandTests: XCTestCase {
    /// Resting 60, max 190: a reserve of 130.
    private func band(_ recovery: Double?) -> RecoveryBand { RecoveryBand(recovery: recovery, restingHR: 60, maxHR: 190)! }

    // MARK: The band

    func testTheBandRisesWithRecovery() {
        XCTAssertEqual([band(0).low, band(0).high], [119, 138])      // 45 and 60 % of the reserve
        XCTAssertEqual([band(100).low, band(100).high], [147, 167])  // 67 and 82 %
        XCTAssertFalse(band(0).isNeutral)
    }

    func testNoRecoveryGivesTheMiddleBandAndSaysSo() {
        XCTAssertTrue(band(nil).isNeutral)
        XCTAssertFalse(band(50).isNeutral)
        XCTAssertEqual([band(nil).low, band(nil).high], [band(50).low, band(50).high])
    }

    func testOutOfRangeInputs() {
        XCTAssertEqual(band(140), band(100))
        XCTAssertTrue(band(.nan).isNeutral)
        XCTAssertNil(RecoveryBand(recovery: 60, restingHR: 150, maxHR: 170))
        XCTAssertNil(RecoveryBand(recovery: 60, restingHR: 0, maxHR: 190))
    }

    // MARK: The buzz

    private struct Run {
        var coach = RecoveryBandCoach()
        var now = 1_000
        let band: RecoveryBand
        var cues: [(at: Int, cue: RecoveryBandCoach.Cue)] = []
        /// `seconds` of one reading a second.
        mutating func hold(_ bpm: Int?, _ seconds: Int, active: Bool = true) {
            for _ in 0..<seconds {
                if let cue = coach.update(now: now, bpm: bpm, band: band, active: active) { cues.append((now, cue)) }
                now += 1
            }
        }
        var kinds: [RecoveryBandCoach.Cue] { cues.map(\.cue) }
    }

    private var inside: Int { (band(50).low + band(50).high) / 2 }
    private var over: Int { band(50).high + 5 }
    private var under: Int { band(50).low - 5 }

    func testAWarmUpUnderTheBandIsSilent() {
        var run = Run(band: band(50))
        run.hold(90, 900)
        run.hold(inside, 300)
        XCTAssertTrue(run.cues.isEmpty)
    }

    func testLeavingBuzzesOnceHoweverLongItLasts() {
        var run = Run(band: band(50))
        run.hold(inside, 60)
        run.hold(over, 1_200)
        XCTAssertEqual(run.kinds, [.easeOff])
        run.hold(inside, 60)
        run.hold(under, 1_200)
        XCTAssertEqual(run.kinds, [.easeOff, .push])
    }

    func testAShortSpikeIsSilent() {
        var run = Run(band: band(50))
        run.hold(inside, 60)
        run.hold(over, RecoveryBandCoach.dwellSec - 1)
        run.hold(inside, 60)
        XCTAssertTrue(run.cues.isEmpty)
    }

    func testTwoBuzzesAreNeverCloserThanTheMinimumGap() {
        var run = Run(band: band(50))
        for _ in 0..<60 { run.hold(inside, 15); run.hold(over, 25); run.hold(inside, 15); run.hold(under, 25) }
        XCTAssertGreaterThan(run.cues.count, 5)
        for (a, b) in zip(run.cues, run.cues.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b.at - a.at, RecoveryBandCoach.minimumGapSec)
        }
    }

    func testLeavingInsideTheGapBuzzesWhenTheGapEndsIfStillOut() {
        var run = Run(band: band(50))
        run.hold(over, 21)
        XCTAssertEqual(run.cues.count, 1)
        run.hold(inside, 15)
        run.hold(under, 400)
        XCTAssertEqual(run.kinds, [.easeOff, .push])
        XCTAssertEqual(run.cues[1].at - run.cues[0].at, RecoveryBandCoach.minimumGapSec)
    }

    func testAPulseOnTheEdgeDoesNotRearm() {
        var run = Run(band: band(50))
        run.hold(over, 30)
        for _ in 0..<60 { run.hold(band(50).high, 5); run.hold(over, 25) }
        XCTAssertEqual(run.kinds, [.easeOff])
    }

    func testAPauseIsSilentAndTheBandIsReachedAgainAfterIt() {
        var run = Run(band: band(50))
        run.hold(inside, 60)
        run.hold(under, 300, active: false)
        run.hold(under, 300)
        XCTAssertTrue(run.cues.isEmpty)
        run.hold(inside, 30)
        run.hold(under, 30)
        XCTAssertEqual(run.kinds, [.push])
    }

    func testMissingReadingsStartTheCountOver() {
        var run = Run(band: band(50))
        run.hold(inside, 60)
        run.hold(over, 15)
        run.now += 60
        run.hold(over, 15)
        run.hold(nil, 5)
        run.hold(over, 15)
        XCTAssertTrue(run.cues.isEmpty)
    }

    func testNoBandNoBuzz() {
        var coach = RecoveryBandCoach()
        for t in 0..<100 { XCTAssertNil(coach.update(now: t, bpm: 190, band: nil, active: true)) }
    }
}
