import XCTest
import StrandFitness
@testable import NOOP_Staging

final class AuraFocusWeekTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        c.firstWeekday = 2
        return c
    }

    private func week(_ kind: WeeklyQuests.Kind = .sessions, target: Double = 1) -> AuraFocusWeek {
        let start = calendar.date(from: DateComponents(year: 2026, month: 3, day: 2))!
        return AuraFocusWeek(quest: .init(kind: kind, tier: .bronze, target: target),
                             accepted: start.addingTimeInterval(3600), start: start,
                             end: calendar.date(byAdding: .day, value: 7, to: start)!, zone: calendar.timeZone)
    }

    private func inputs(_ dates: [Date] = [], days: [WeeklyQuests.Day] = []) -> WeeklyQuests.Inputs {
        let sessions = dates.map { PeriodGoal.Session(start: $0, durationS: 60, distanceM: 0, climbM: 0, sport: "Run") }
        return WeeklyQuests.Inputs(sessions: sessions, liftSport: "Strength", nights: [], days: days, lowRecovery: [])
    }

    func testChestMilestonesAndLegacyPaidWeek() {
        XCTAssertEqual(AuraFocusWeek.chestIDs(for: 0), [])
        XCTAssertEqual(AuraFocusWeek.chestIDs(for: 3), ["focus-1"])
        XCTAssertEqual(AuraFocusWeek.chestIDs(for: 12), ["focus-1", "focus-4", "focus-8", "focus-12"])
        let plan = week()
        let id = "qa-\(Int(plan.start.timeIntervalSince1970))"
        XCTAssertTrue(AuraFocusWeek.paid(plan.start.addingTimeInterval(3600), chestIDs: [id]))
        XCTAssertFalse(AuraFocusWeek.paid(plan.end, chestIDs: [id]))
    }

    func testLateSundayAndMondayCutoffAtDST() throws {
        let plan = week()
        XCTAssertEqual(plan.end.timeIntervalSince(plan.start), 167 * 3600)
        let late = plan.end.addingTimeInterval(-120)
        let data = inputs([plan.accepted.addingTimeInterval(-1), late, plan.end])
        let copy = try JSONDecoder().decode(AuraFocusWeek.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(copy.progress(data, through: late), 0)
        XCTAssertEqual(copy.progress(data, through: plan.end.addingTimeInterval(3600)), 1)
        XCTAssertEqual(copy.seasonID, "season-2026-2")
    }

    func testPartialDayAndDuplicateDays() {
        let plan = week(.stepDays(steps: 2000))
        let days = [0, 1, 1, 7].map { delta in
            WeeklyQuests.Day(date: calendar.date(byAdding: .day, value: delta, to: plan.start)!, strain: nil, steps: 2010, tallyReps: 4)
        }
        let data = inputs(days: days)
        XCTAssertEqual(plan.progress(data, through: plan.end), 1)
        XCTAssertEqual(week(.tallyDays).progress(data, through: plan.end), 1)
        XCTAssertEqual(week(.tallyReps).progress(data, through: plan.end), 4)
    }

    func testMergePreservesOneStampAcrossTimeZones() {
        let plan = week()
        let offset = TimeInterval(12 * 3600)
        let other = AuraFocusWeek(quest: plan.quest, accepted: plan.accepted.addingTimeInterval(offset),
                                  start: plan.start.addingTimeInterval(offset), end: plan.end.addingTimeInterval(offset),
                                  zone: TimeZone(identifier: "Pacific/Honolulu")!, won: true)
        XCTAssertEqual(AuraFocusWeek.joined([plan], [other]), [other])
        XCTAssertEqual(AuraFocusWeek.joined([other], [plan]), [other])
    }

    func testFocusOptionsRespectTimeLeftAndExcludeWaterAndStrain() {
        let plan = week()
        let tomorrow = calendar.date(byAdding: .day, value: -1, to: plan.end)!
        let options = AuraFocusWeek.options([week(.sessions, target: 4).quest, week(.stepDays(steps: 500)).quest,
                                            week(.waterDays).quest, week(.easyAfterHard).quest],
                                           inputs: inputs(), now: tomorrow.addingTimeInterval(3600),
                                           week: DateInterval(start: plan.start, end: plan.end), calendar: calendar)
        XCTAssertEqual(options, [plan.quest])
    }
}
