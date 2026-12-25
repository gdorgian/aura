import XCTest
@testable import NOOP_Staging

/// The mood widget through an evening with the band still off (`WidgetCompanion.worry`).
final class WidgetCompanionMoodTests: XCTestCase {
    private let calendar = Calendar.current
    private var day: Date { calendar.startOfDay(for: Date(timeIntervalSince1970: 1_798_000_000)) }

    private func companion(atRisk: Bool = true, trained: Bool = false) -> WidgetCompanion {
        WidgetCompanion(streaksOn: true, streakDays: 12, legStart: nil, legTarget: nil, trainedOn: trained ? day : nil,
                        restOn: nil, milestoneOn: nil, ownsFire: false, ownsRoad: false, atRisk: atRisk,
                        atRiskOn: atRisk ? day : nil)
    }

    private func moods(_ companion: WidgetCompanion, _ hours: [Int]) -> [String] {
        hours.map { companion.mood(at: calendar.date(byAdding: .hour, value: $0, to: day)!, calendar: calendar) }
    }

    func testTheWorryGrowsAt16And20And22AndMidnight() {
        XCTAssertEqual(moods(companion(), [15, 16, 19, 20, 21, 22, 23, 24, 25]),
                       ["happy", "curious", "curious", "worried", "worried", "scared", "scared", "scared", "asleep"])
    }

    func testASafeStreakAndATrainedDayBringNoWorry() {
        XCTAssertEqual(moods(companion(atRisk: false), [16, 20, 22, 24]), ["happy", "happy", "happy", "asleep"])
        XCTAssertEqual(moods(companion(trained: true), [16, 20, 22, 24]), ["proud", "proud", "proud", "asleep"])
    }

    func testSayingTodayAgainChangesNothing() {
        let morning = day.addingTimeInterval(8 * 3_600), evening = day.addingTimeInterval(20 * 3_600)
        XCTAssertEqual(WidgetCompanion.today(nil, now: morning, calendar: calendar), morning)
        XCTAssertEqual(WidgetCompanion.today(morning, now: evening, calendar: calendar), morning)
        let next = calendar.date(byAdding: .day, value: 1, to: morning)!
        XCTAssertEqual(WidgetCompanion.today(morning, now: next, calendar: calendar), next)
    }

    func testYesterdaysReadingDoesNotWorryToday() {
        XCTAssertEqual(moods(companion(), [24 + 16, 24 + 20, 24 + 22]), ["happy", "happy", "happy"])
    }
}
