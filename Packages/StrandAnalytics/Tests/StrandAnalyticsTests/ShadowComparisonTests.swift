import XCTest
@testable import StrandAnalytics

/// Lab › Shadow checks comparison, read from the strap-log lines the three checks write.
final class ShadowComparisonTests: XCTestCase {

    private func stamp(_ line: String) -> String { "[06:12:03] " + line }

    private func sleepNet(_ day: String, aura deep: Int, net netDeep: Int) -> String {
        "sleepNet(shadow): day=\(day) start=10 end=20 coverage=97% "
            + "net[wake=30 light=240 deep=\(netDeep) rem=90] v2[wake=35 light=250 deep=\(deep) rem=80] agree=71%"
    }

    private func spo2(_ day: String, _ mean: Double, candidate: Int?) -> String {
        AnalyticsEngine.spo2WindowShadowLine(
            day: day, window: AnalyticsEngine.Spo2WindowNight(mean: mean, validWindows: 5, windows: 6, statusSeconds: 0),
            candidate: candidate)
    }

    func testEmptyLogHasNoNights() {
        XCTAssertEqual(ShadowComparison.nights(fromLog: ""), [])
        XCTAssertEqual(ShadowComparison.nights(fromLog: stamp("hrv day=2026-12-16 window=whole avgHrv=48.0")), [],
                       "Aura's own HRV line alone is not a shadow night")
        XCTAssertEqual(ShadowComparison.summary([]), ShadowComparison.Summary())
    }

    func testOneNightJoinsAllThreeChecksAndAurasHrv() throws {
        let log = [
            stamp("hrv day=2026-12-16 window=whole avgHrv=48.3"),
            stamp(sleepNet("2026-12-16", aura: 60, net: 75)),
            stamp(BeatTimingGate.shadowLine(day: "2026-12-16", start: 10, end: 20, tiles: 92, noisy: 60)),
            stamp(spo2("2026-12-16", 95.5, candidate: 96)),
        ].joined(separator: "\n")
        let nights = ShadowComparison.nights(fromLog: log)
        let n = try XCTUnwrap(nights.first)
        XCTAssertEqual(nights.count, 1)
        XCTAssertEqual(n.day, "2026-12-16")
        XCTAssertEqual(n.auraStages, ShadowComparison.Stages(wake: 35, light: 250, deep: 60, rem: 80))
        XCTAssertEqual(n.netStages, ShadowComparison.Stages(wake: 30, light: 240, deep: 75, rem: 90))
        XCTAssertEqual(n.hrv, 48.3)
        XCTAssertEqual(n.hrvHeld, true)
        XCTAssertEqual(n.spo2Now, 96)
        XCTAssertEqual(n.spo2Window, 95.5)
    }

    func testLastLinePerNightWinsAndFailedStagingIsSkipped() throws {
        let log = [
            sleepNet("2026-12-15", aura: 50, net: 52),
            sleepNet("2026-12-15", aura: 50, net: 80),
            "sleepNet(shadow): day=2026-12-14 start=1 end=2 failed=noMotion",
            BeatTimingGate.shadowLine(day: "2026-12-15", start: 1, end: 2, tiles: 90, noisy: 60),
            BeatTimingGate.shadowLine(day: "2026-12-15", start: 1, end: 2, tiles: 90, noisy: 1),
            spo2("2026-12-15", 94, candidate: nil),
        ].joined(separator: "\n")
        let nights = ShadowComparison.nights(fromLog: log)
        XCTAssertEqual(nights.map(\.day), ["2026-12-15"])
        XCTAssertEqual(nights[0].netStages?.deep, 80)
        XCTAssertEqual(nights[0].hrvHeld, false)
        XCTAssertNil(nights[0].spo2Now, "candidate=nil reads as no value")
        XCTAssertNil(nights[0].hrv)
    }

    func testSummaryCountsDeepChangesHeldNightsAndSpo2Range() {
        let log = [
            sleepNet("2026-12-10", aura: 60, net: 71),   // +11: changes
            sleepNet("2026-12-11", aura: 60, net: 70),   // +10: not over the line
            sleepNet("2026-12-12", aura: 60, net: 45),   // -15: changes
            BeatTimingGate.shadowLine(day: "2026-12-10", start: 1, end: 2, tiles: 90, noisy: 60),
            BeatTimingGate.shadowLine(day: "2026-12-11", start: 1, end: 2, tiles: 90, noisy: 2),
            spo2("2026-12-11", 96.5, candidate: 97),
            spo2("2026-12-13", 93.0, candidate: 94),
        ].joined(separator: "\n")
        let nights = ShadowComparison.nights(fromLog: log)
        XCTAssertEqual(nights.map(\.day), ["2026-12-13", "2026-12-12", "2026-12-11", "2026-12-10"], "newest first")
        let s = ShadowComparison.summary(nights)
        XCTAssertEqual(s.nights, 4)
        XCTAssertEqual(s.stageNights, 3)
        XCTAssertEqual(s.deepChanged, 2)
        XCTAssertEqual(s.hrvNights, 2)
        XCTAssertEqual(s.hrvHeld, 1)
        XCTAssertEqual(s.spo2Nights, 2)
        XCTAssertEqual(s.spo2Low, 93.0)
        XCTAssertEqual(s.spo2High, 96.5)
    }
}
