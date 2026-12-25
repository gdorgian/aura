#if os(iOS)
import WhoopStore
import XCTest
@testable import NOOP_Staging

final class NoopYouMomentsTests: XCTestCase {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Athens")!; return c }
    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
    private func night(_ day: String, _ minutes: Double?) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: minutes, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil, disturbances: nil,
                    restingHr: nil, avgHrv: nil, recovery: nil, strain: nil, exerciseCount: nil)
    }

    func testTheMonthIsTheOneThatFinished() throws {
        let nights = [night("2026-10-31", 300), night("2026-11-01", 460), night("2026-11-02", nil), night("2026-11-30", 476), night("2026-12-24", 200)]
        let month = try XCTUnwrap(NoopRecap.month(nights, now: date(2026, 12, 25), calendar: calendar))
        XCTAssertEqual(month.days.count, 30)
        XCTAssertEqual(month.measured, [460, 476])
        XCTAssertEqual(calendar.component(.month, from: month.start), 11)
        XCTAssertNil(NoopRecap.month(nights, now: date(2026, 9, 10), calendar: calendar), "no night in August")
        let december = try XCTUnwrap(NoopRecap.month(nights, now: date(2027, 1, 1), calendar: calendar))
        XCTAssertEqual(december.measured, [200], "on New Year's Day the month is last year's December")
    }

    func testTheYearShowsOnlyInItsLastDays() throws {
        let worn: Set<Int> = [20251231, 20260101, 20261219, 20261224]
        XCTAssertNil(NoopRecap.year(worn: worn, now: date(2026, 12, 19), calendar: calendar))
        XCTAssertNil(NoopRecap.year(worn: worn, now: date(2027, 1, 1), calendar: calendar))
        XCTAssertNil(NoopRecap.year(worn: [20251231], now: date(2026, 12, 24), calendar: calendar))
        let year = try XCTUnwrap(NoopRecap.year(worn: worn, now: date(2026, 12, 24), calendar: calendar))
        XCTAssertEqual(year.measured.count, 3, "last year's day is not counted")
        XCTAssertEqual(year.days.count, 358)
        XCTAssertEqual(year.days.last, .some(.some(1)))
    }

    /// The recap is offered only where the wearer shares it, never among the other cards.
    func testTheRecapIsSharedAlone() throws {
        let recap = try XCTUnwrap(NoopRecap.year(worn: [20261224], now: date(2026, 12, 24), calendar: calendar))
        var subject = AuraShareSubject(origin: .recap, recap: AuraShareRecap(recap: recap, picture: nil))
        subject.streak = AuraShareStreak(days: 3, week: Array(repeating: true, count: 7))
        XCTAssertEqual(AuraShareRanking.rank(subject), [.recap])
        subject.origin = .today
        XCTAssertFalse(AuraShareRanking.rank(subject).contains(.recap))
        subject.recap = nil
        XCTAssertFalse(AuraShareTemplate.recap.available(for: subject))
    }
}
#endif
