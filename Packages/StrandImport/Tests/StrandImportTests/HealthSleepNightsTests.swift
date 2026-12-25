import XCTest
@testable import StrandImport

final class HealthSleepNightsTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_795_996_800)   // 2026-11-30 00:00 UTC
    private func s(_ fromMin: Double, _ toMin: Double, _ value: Int) -> HealthSleepNights.Sample {
        .init(start: t0.addingTimeInterval(fromMin * 60), end: t0.addingTimeInterval(toMin * 60), value: value)
    }

    func testJoinsStageBlocksIntoOneNightWithItsMinutes() throws {
        let night = HealthSleepNights.sessions([
            s(0, 30, 3), s(30, 90, 4), s(90, 100, 2), s(100, 160, 5), s(160, 200, 3),
        ])
        XCTAssertEqual(night.count, 1)
        let n = try XCTUnwrap(night.first)
        XCTAssertEqual(n.start, t0)
        XCTAssertEqual(n.end, t0.addingTimeInterval(200 * 60))
        XCTAssertEqual(n.deepMin, 60)
        XCTAssertEqual(n.remMin, 60)
        XCTAssertEqual(n.lightMin, 70)
        XCTAssertEqual(n.awakeMin, 10)
        XCTAssertEqual(n.totalSleepMin, 190)
        XCTAssertEqual(try XCTUnwrap(n.efficiencyPct), 95, accuracy: 0.001)
        XCTAssertEqual(n.stages.map(\.stage), ["light", "deep", "wake", "rem", "light"])
    }

    func testAGapOverAnHourStartsANewSessionAndOrderDoesNotMatter() {
        let sessions = HealthSleepNights.sessions([s(600, 640, 3), s(0, 60, 4), s(60, 90, 3)])
        XCTAssertEqual(sessions.map(\.totalSleepMin), [90, 40])
    }

    func testInBedAndEmptyBlocksAreLeftOutAndUnstagedSleepCountsAsLight() {
        let sessions = HealthSleepNights.sessions([s(0, 300, 0), s(10, 10, 3), s(20, 50, 1)])
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.start, t0.addingTimeInterval(20 * 60))
        XCTAssertEqual(sessions.first?.lightMin, 30)
    }

    func testTheHypnogramIsStoredInTheShapeTheWriteBackReads() throws {
        let night = try XCTUnwrap(HealthSleepNights.sessions([s(0, 30, 4), s(30, 40, 2)]).first)
        let json = HealthSleepNights.stagesJSON(night.stages)
        let start = Int(t0.timeIntervalSince1970)
        XCTAssertEqual(HealthWriteback.stageIntervals(stagesJSON: json, sessionStart: start, sessionEnd: start + 2400),
                       [.init(start: start, end: start + 1800, kind: .deep),
                        .init(start: start + 1800, end: start + 2400, kind: .awake)])
        XCTAssertNil(HealthSleepNights.stagesJSON([]))
    }

    func testNoSamplesGiveNoNights() {
        XCTAssertTrue(HealthSleepNights.sessions([]).isEmpty)
        XCTAssertTrue(HealthSleepNights.sessions([s(0, 300, 0)]).isEmpty)
    }

    func testTheLongestSessionEndingOnADayIsThatDaysNight() {
        let utc = TimeZone(identifier: "UTC")!
        let nights = HealthSleepNights.mainNights(
            HealthSleepNights.sessions([s(-120, 300, 3), s(700, 760, 3), s(1500, 1560, 3)]), timeZone: utc)
        XCTAssertEqual(nights["2026-11-30"]?.totalSleepMin, 420, "the night beats the afternoon nap")
        XCTAssertEqual(nights["2026-12-01"]?.totalSleepMin, 60)
        XCTAssertEqual(nights.count, 2)
    }
}
