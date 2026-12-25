import XCTest
@testable import NOOP_Staging

/// The pulses a session sends to a Fitbit: when the tracker channel opens, waits and goes back to Google Health.
final class FitbitCuesTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_000_000)
    private func at(_ s: Double) -> Date { start.addingTimeInterval(s) }

    func testAKnownPulseOpensTheChannelAheadAndIsDroppedOnceLate() {
        var cues = FitbitCues()
        cues.plan(.lift, at: [at(90)])
        XCTAssertEqual(cues.next(at: at(0)), at(90))
        XCTAssertEqual(FitbitCues.opensIn(for: at(90), now: at(0)), 74)
        XCTAssertEqual(FitbitCues.opensIn(for: at(90), now: at(85)), 0, "a rest shorter than the lead opens at once")
        XCTAssertEqual(cues.next(at: at(91)), at(90))
        XCTAssertNil(cues.next(at: at(92)), "a cue after its moment says the wrong thing")
        cues.plan(.lift, at: [])
        XCTAssertNil(cues.next(at: at(0)), "a rest cut short")
    }

    /// Tabata stays on one channel; rounds of a minute hand it back between two changes.
    func testTheChannelWaitsOnlyForAClosePulse() {
        XCTAssertTrue(FitbitCues.waits(for: at(20), now: at(0)))
        XCTAssertFalse(FitbitCues.waits(for: at(60), now: at(0)))
        XCTAssertFalse(FitbitCues.waits(for: nil, now: at(0)))
    }

    func testOnePulseStandsForAllThatAreDueAndIsNeverSentTwice() {
        var cues = FitbitCues()
        cues.plan(.timer, at: [at(10), at(12), at(14)])
        cues.plan(.breathing, at: [at(9.5), at(20)])
        cues.taken(at: at(10))
        XCTAssertEqual(cues.next(at: at(10)), at(12))
        // The timer plans anew as it ends: the pulse already sent stays sent.
        cues.plan(.timer, at: [at(10), at(12), at(14)])
        XCTAssertEqual(cues.next(at: at(10.1)), at(12))
    }

    func testQuickCuesAreOnePulseAndAnOldOneIsForgotten() {
        var cues = FitbitCues()
        XCTAssertTrue(cues.ask(at: at(0)))
        XCTAssertFalse(cues.ask(at: at(1)), "the second buzz of one zone cue")
        XCTAssertEqual(cues.next(at: at(16)), at(0), "it took the channel 16 s to open")
        XCTAssertNil(cues.next(at: at(31)))
        cues.taken(at: at(16))
        XCTAssertNil(cues.next(at: at(16)))
        XCTAssertTrue(cues.ask(at: at(25)))
    }

    /// A timer's rounds: a pulse at each change, three at the end.
    @MainActor
    func testATimersPulses() {
        let rounds = AuraTimer.State(label: "", total: 110, endsAt: at(110), intervals: .init(work: 30, rest: 10, rounds: 3))
        XCTAssertEqual(AuraTimer.pulses(of: rounds), [30, 40, 70, 80, 110, 112, 114])
        XCTAssertEqual(AuraTimer.pulses(of: AuraTimer.State(label: "", total: 60, endsAt: at(60))), [60, 62, 64])
    }
}
