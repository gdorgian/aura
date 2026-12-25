import XCTest
import WhoopStore
@testable import NOOP_Staging

/// The doctor report: measured values over the period, "not measured" where empty, nothing filled in.
final class DoctorReportTests: XCTestCase {
    private func day(_ d: String, sleep: Double? = nil, rhr: Int? = nil, hrv: Double? = nil, spo2: Double? = nil, steps: Int? = nil) -> DailyMetric {
        DailyMetric(day: d, totalSleepMin: sleep, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil, disturbances: nil,
                    restingHr: rhr, avgHrv: hrv, recovery: 80, strain: 12, exerciseCount: nil, spo2Pct: spo2, steps: steps)
    }

    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    func testAMeasureWithNoDaysSaysNotMeasured() {
        let r = DoctorReport.make(days: [day("2026-12-05", rhr: 60)], workouts: [], periodDays: 30, today: "2026-12-06", calendar: cal)
        let hrv = r.heart.first { $0.label.hasPrefix("Heart rate variability") }!
        XCTAssertNil(hrv.value)
        XCTAssertEqual(hrv.days, 0)
    }

    func testAverageRangeAndChangeOverThePeriod() {
        let days = [day("2026-11-10", rhr: 70), day("2026-11-12", rhr: 66), day("2026-11-30", rhr: 58), day("2026-12-04", rhr: 54),
                    day("2026-10-01", rhr: 99)]   // outside the 30 days: left out
        let r = DoctorReport.make(days: days, workouts: [], periodDays: 30, today: "2026-12-06", calendar: cal)
        let rhr = r.heart.first { $0.label == "Resting heart rate" }!
        XCTAssertEqual(rhr.value, "62 bpm")
        XCTAssertEqual(rhr.range, "54–70")
        XCTAssertEqual(rhr.change, "68 → 56")
        XCTAssertEqual(rhr.days, 4)
        XCTAssertEqual(r.from, "2026-11-07")
        XCTAssertEqual(rhr.points, [70, 66, 58, 54])
        XCTAssertEqual(rhr.direction, -1)
    }

    func testCoverageCountsNightsWithSleepAndEmptyMeansNothingMeasured() {
        let r = DoctorReport.make(days: [day("2026-12-04", sleep: 420), day("2026-12-05", sleep: 10, rhr: 60)], workouts: [],
                                  periodDays: 30, today: "2026-12-06", calendar: cal)
        XCTAssertEqual(r.nightsCovered, 1)
        XCTAssertFalse(r.isEmpty)
        XCTAssertTrue(r.notMeasured.contains("Deep sleep"))
        XCTAssertTrue(DoctorReport.make(days: [], workouts: [], periodDays: 30, today: "2026-12-06", calendar: cal).isEmpty)
    }

    func testASteadyMeasureHasNoDirection() {
        let r = DoctorReport.make(days: [day("2026-11-10", rhr: 60), day("2026-12-04", rhr: 61)], workouts: [],
                                  periodDays: 30, today: "2026-12-06", calendar: cal)
        XCTAssertEqual(r.heart.first { $0.label == "Resting heart rate" }!.direction, 0)
    }

    func testAStrapOxygenRatioIsNotShownAsAPercentage() {
        let r = DoctorReport.make(days: [day("2026-12-05", spo2: 1.04)], workouts: [], periodDays: 30, today: "2026-12-06", calendar: cal)
        XCTAssertNil(r.heart.first { $0.label.hasPrefix("Blood oxygen") }!.value)
    }

    func testWorkoutsAreCountedInThePeriod() {
        let start = Int(cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 8))!.timeIntervalSince1970)
        let w = WorkoutRow(startTs: start, endTs: start + 1800, sport: "running", source: "test", durationS: 1800, energyKcal: nil,
                           avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil, kcalTyped: nil, avgHrTyped: nil)
        let r = DoctorReport.make(days: [], workouts: [w, w], periodDays: 30, today: "2026-12-06", calendar: cal)
        XCTAssertEqual(r.activity.last?.value, "2 (60 min in all)")
    }

    func testOwnScoresAreNotInTheReport() {
        let r = DoctorReport.make(days: [day("2026-12-05", rhr: 60)], workouts: [], periodDays: 30, today: "2026-12-06", calendar: cal)
        let labels = (r.sleep + r.heart + r.activity).map(\.label).joined(separator: " ").lowercased()
        XCTAssertFalse(labels.contains("recovery"))
        XCTAssertFalse(labels.contains("strain"))
    }
}
