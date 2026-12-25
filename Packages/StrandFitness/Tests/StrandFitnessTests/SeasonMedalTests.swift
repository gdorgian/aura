import XCTest
@testable import StrandFitness

final class SeasonMedalTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    /// Monday 2026-01-05 plus `n` days.
    private func day(_ n: Int, from start: DateComponents = DateComponents(year: 2026, month: 1, day: 5)) -> Date {
        cal.date(byAdding: .hour, value: n * 24 + 9, to: cal.date(from: start)!)!
    }

    /// `weeks` balanced weeks from Monday `start`: 5 nights of 7 h (Mon–Fri) and 3 sessions (Mon, Wed, Fri).
    private func balanced(weeks: Int, from start: DateComponents) -> TrophySources {
        var s = TrophySources()
        for w in 0..<weeks {
            for d in 0..<7 { s.days.append(.init(date: day(w * 7 + d, from: start), recovery: 60, strain: nil, sleepMin: d < 5 ? 450 : 300)) }
            for d in [0, 2, 4] {
                s.sessions.append(.init(start: day(w * 7 + d, from: start), durationS: 1_800, sport: "Run", kind: .run, distanceM: 5_000))
            }
        }
        return s
    }

    private let jan = DateComponents(year: 2026, month: 1, day: 5)

    func testEightBalancedWeeksEarnTheSeasonOnTheDayTheEighthWasMet() {
        let e = balanced(weeks: 8, from: jan).events(calendar: cal)
        let id = SeasonMedal.id(year: 2026, season: .winter)
        XCTAssertEqual(e[id]?.count, 8)
        // Week 8 has its third session and its fifth night on Friday: Friday is the day.
        XCTAssertEqual(e[id]?.last?.date, day(7 * 7 + 4, from: jan))
        let p = TrophyEngine.evaluate(e, calendar: cal).first { $0.id == id }
        XCTAssertEqual(p?.tier, 1)
        XCTAssertEqual(p?.crossed, [day(53, from: jan)])
    }

    func testSevenWeeksEarnNothingAndShowNothing() {
        let e = balanced(weeks: 7, from: jan).events(calendar: cal)
        XCTAssertTrue(e.keys.allSatisfy { SeasonMedal.parse($0) == nil })
        XCTAssertTrue(TrophyEngine.evaluate(e, calendar: cal).allSatisfy { SeasonMedal.parse($0.id) == nil })
    }

    func testTwoRestDaysStandInForThreeSessions() {
        var s = TrophySources()
        for w in 0..<8 {
            for d in 0..<7 {
                s.days.append(.init(date: day(w * 7 + d, from: jan), recovery: d == 1 || d == 3 ? 20 : 60, strain: nil,
                                    sleepMin: d < 5 ? 450 : 300))
            }
        }
        XCTAssertEqual(s.events(calendar: cal)[SeasonMedal.id(year: 2026, season: .winter)]?.count, 8)
        // Four nights of 7 h a week is not balanced.
        s.days = s.days.map { .init(date: $0.date, recovery: $0.recovery, strain: nil, sleepMin: cal.component(.weekday, from: $0.date) == 6 ? 300 : $0.sleepMin) }
        XCTAssertNil(s.events(calendar: cal)[SeasonMedal.id(year: 2026, season: .winter)])
    }

    func testAWeekBelongsToTheSeasonHoldingItsThursdayAtFebruaryAndMarch() {
        // Monday 23 Feb 2026 runs into March, but its Thursday is 26 Feb: the week is winter's. The next eight are spring's.
        let e = balanced(weeks: 9, from: DateComponents(year: 2026, month: 2, day: 23)).events(calendar: cal)
        XCTAssertEqual(e[SeasonMedal.id(year: 2026, season: .spring)]?.count, 8)
        XCTAssertNil(e[SeasonMedal.id(year: 2026, season: .winter)])
        // Without the ninth week spring has only seven.
        let seven = balanced(weeks: 8, from: DateComponents(year: 2026, month: 2, day: 23)).events(calendar: cal)
        XCTAssertNil(seven[SeasonMedal.id(year: 2026, season: .spring)])
    }

    func testWinterRunsFromDecemberAcrossTheNewYearAndIsNamedForItsJanuary() {
        // Monday 23 Nov 2026 (Thursday 26 Nov) is autumn's. Monday 30 Nov 2026 (Thursday 3 Dec) starts winter, and the
        // eight weeks to Sunday 24 Jan 2027 are one winter: Winter 2027.
        let e = balanced(weeks: 9, from: DateComponents(year: 2026, month: 11, day: 23)).events(calendar: cal)
        let winter = SeasonMedal.id(year: 2027, season: .winter)
        XCTAssertEqual(winter, "season-2027-1")
        XCTAssertEqual(e[winter]?.count, 8)
        XCTAssertNil(e[SeasonMedal.id(year: 2026, season: .winter)])
        XCTAssertNil(e[SeasonMedal.id(year: 2026, season: .autumn)])
        // Earned on Friday 22 Jan 2027, the eighth winter week.
        XCTAssertEqual(e[winter]?.last?.date, day(8 * 7 + 4, from: DateComponents(year: 2026, month: 11, day: 23)))
    }

    func testEachYearIsItsOwnMedalWithItsOwnEpicChest() {
        var s = balanced(weeks: 8, from: jan)
        let next = balanced(weeks: 8, from: DateComponents(year: 2027, month: 1, day: 4))
        s.days += next.days
        s.sessions += next.sessions
        let progress = TrophyEngine.evaluate(s.events(calendar: cal), calendar: cal).filter { SeasonMedal.parse($0.id) != nil }
        XCTAssertEqual(progress.map(\.id), ["season-2026-1", "season-2027-1"])

        let awards = progress.flatMap(\.awards)
        XCTAssertEqual(awards.map(\.id), ["season-2026-1.1", "season-2027-1.1"])
        let moments = ProgressRules.moments(awards: awards, rungs: [])
        XCTAssertEqual(moments.map(\.chest), [ProgressRules.Chest(id: "tr-season-2026-1.1", tier: .epic),
                                              ProgressRules.Chest(id: "tr-season-2027-1.1", tier: .epic)])
    }

    func testIdsRoundTripAndNameTheSeason() {
        XCTAssertEqual(SeasonMedal.parse("season-2027-4")?.season, .autumn)
        XCTAssertEqual(SeasonMedal.parse("season-2027-4")?.year, 2027)
        XCTAssertNil(SeasonMedal.parse("season-2027-5"))
        XCTAssertNil(SeasonMedal.parse("show-up"))
        XCTAssertEqual(TrophyCatalog.named("season-2027-4")?.name, "Autumn")
        XCTAssertEqual(ProgressRules.trophyTier("season-2027-4.1")?.trophy.family, .rare)
    }
}
