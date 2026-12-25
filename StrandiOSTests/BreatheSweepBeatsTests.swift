import XCTest
@testable import NOOP_Staging

/// A Fitbit sends heart rate but no time between beats, so the pace sweep scores
/// nothing. The saved sweep keeps each pace's beat count, and the result says why no pace was found.
final class BreatheSweepBeatsTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_797_000_000)

    func testNoBeatsAtAnyPaceIsHeardNoBeats() {
        let sweep = NoopBreatheSweep(points: [.init(bpm: 6.5, amplitude: nil, beats: 0),
                                              .init(bpm: 6.0, amplitude: nil, beats: 0)],
                                     lockedBpm: nil, date: date)
        XCTAssertTrue(sweep.heardNoBeats)
    }

    func testOnePaceWithBeatsIsNot() {
        let sweep = NoopBreatheSweep(points: [.init(bpm: 6.5, amplitude: nil, beats: 0),
                                              .init(bpm: 6.0, amplitude: 4.2, beats: 140)],
                                     lockedBpm: nil, date: date)
        XCTAssertFalse(sweep.heardNoBeats)
        XCTAssertFalse(NoopBreatheSweep(points: [], lockedBpm: nil, date: date).heardNoBeats)
    }

    /// A sweep saved before the count was kept still decodes, and is not read as a beat-less one.
    func testASweepSavedBeforeTheCountDecodes() throws {
        let old = #"{"points":[{"bpm":6.5},{"bpm":6,"amplitude":3.1}],"date":0}"#
        let sweep = try JSONDecoder().decode(NoopBreatheSweep.self, from: Data(old.utf8))
        XCTAssertEqual(sweep.points.map(\.beats), [nil, nil])
        XCTAssertFalse(sweep.heardNoBeats)
    }

    /// A4 (16 Dec 2026): with only the Fitbit live, the test is blocked before the start, with a reason.
    func testFitbitOnlyIsBlockedBeforeTheStart() {
        let reason = NoopBreatheSweep.blockedReason(strapConnected: false, fitbitStreaming: true)
        XCTAssertNotNil(reason)
        XCTAssertTrue(reason?.contains("Aura") == true)
    }

    /// A connected strap sends beat timing, so the test runs, Fitbit or not. With nothing live it is not blocked here.
    func testAConnectedStrapIsAllowed() {
        XCTAssertNil(NoopBreatheSweep.blockedReason(strapConnected: true, fitbitStreaming: true))
        XCTAssertNil(NoopBreatheSweep.blockedReason(strapConnected: true, fitbitStreaming: false))
        XCTAssertNil(NoopBreatheSweep.blockedReason(strapConnected: false, fitbitStreaming: false))
    }

    /// B4: the 60-second HRV reading says why it cannot start for a Fitbit, and never while a strap is connected.
    func testTheSpotReadingSaysWhyAFitbitCannotStartIt() {
        func reason(strap: Bool, only: Bool, live: Bool) -> String? {
            Act2SpotReadingCard.blockedReason(strapConnected: strap, fitbitOnly: only, fitbitStreaming: live)
        }
        XCTAssertNotNil(reason(strap: false, only: true, live: false), "a Fitbit wearer, with the Bluetooth link off")
        XCTAssertNotNil(reason(strap: false, only: false, live: true))
        XCTAssertNil(reason(strap: true, only: false, live: false))
        XCTAssertNil(reason(strap: false, only: false, live: false), "a strap out of reach")
    }
}
