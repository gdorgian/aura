import XCTest
@testable import StrandAnalytics

final class SoberChipsTests: XCTestCase {
    private let day = 86_400
    private let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    /// 15 January 2027, 12:00 UTC.
    private let noon = 1_800_014_400

    private func counter(_ id: String = "a", days: Int, reachedAgo: Int = 3_600, slip: Int? = nil, known: Int = 0) -> SoberChips.Running {
        .init(id: id, since: noon - days * day - reachedAgo, lastSlip: slip, knownUntil: known)
    }

    private func due(_ counters: [SoberChips.Running], at now: Int? = nil, urge: Bool = false, last: Int? = nil) -> [SoberChips.Due] {
        SoberChips.due(counters, now: now ?? noon, openUrge: urge, lastMoment: last, calendar: utc)
    }

    func testTheClockTheseTestsUseIsNoon() {
        XCTAssertEqual(utc.component(.hour, from: Date(timeIntervalSince1970: TimeInterval(noon))), 12)
    }

    func testEveryLineIsOneDayAndTheRingClosesAtAYear() {
        for days in SoberMath.schedule { XCTAssertEqual(SoberChip(days: days).lines, days) }
        XCTAssertEqual(SoberChip(days: 365).lines, 365)
        XCTAssertEqual([SoberChip(days: 180), SoberChip(days: 365)].map(\.number), [180, 1])
    }

    func testTheYearsGoOnWithoutAnEnd() {
        for year in 1...30 {
            let chip = SoberChip(days: year * 365)
            XCTAssertEqual([chip.years, chip.lines, chip.number], [year, 365, year])
        }
        let long = SoberChips.earned([.init(from: 0, to: (12 * 365 + 3) * day)], calendar: utc)
        XCTAssertEqual(long.count, 9 + 11)
        XCTAssertEqual(long.last?.chip.years, 12)
    }

    func testAStartAgainAddsASecondDateAndNoSecondChip() {
        let earned = SoberChips.earned([.init(from: 50 * day, to: 58 * day), .init(from: 0, to: 31 * day)])
        XCTAssertEqual(earned.map(\.chip.days), [1, 3, 7, 14, 30])
        XCTAssertEqual(earned[2].times, [.init(since: 0, at: 7 * day), .init(since: 50 * day, at: 57 * day)])
        XCTAssertEqual(earned[4].times.count, 1)
        XCTAssertTrue(SoberChips.earned([.init(from: 0, to: day - 1)]).isEmpty)
    }

    func testAChipReachedSinceTheLastLookIsGivenOnce() {
        XCTAssertEqual(due([counter(days: 30)]).map(\.chip.days), [30])
        XCTAssertTrue(due([counter(days: 30, known: noon - 3_600)]).isEmpty, "known already")
        XCTAssertTrue(due([counter(days: 0)]).isEmpty)
        // Three milestones passed while Aura was closed: the last one plays.
        XCTAssertEqual(due([counter(days: 16, known: noon - 15 * day)]).map(\.chip.days), [14])
    }

    func testWhatWasPassedBeforeAuraKnewNeverPlays() {
        // A counter made today for a quit 40 days ago: its chips lie in the case.
        XCTAssertTrue(due([counter(days: 40, known: noon - 60)]).isEmpty)
        // Its next one plays.
        XCTAssertEqual(due([.init(id: "a", since: noon - 60 * day, lastSlip: nil, knownUntil: noon - 20 * day)]).map(\.chip.days), [60])
    }

    // MARK: Years

    /// 13 Dec 2018, 09:00 UTC, and hours of the days around its eighth anniversary.
    private var quit: Int { at(2018, 12, 13, 9) }
    private func at(_ y: Int, _ m: Int, _ d: Int, _ hour: Int) -> Int {
        Int(utc.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!.timeIntervalSince1970)
    }
    private func years(_ now: Int, known: Int = 0, given: [SoberChips.Given] = []) -> [Int] {
        due([.init(id: "a", since: quit, lastSlip: nil, knownUntil: known, given: given)], at: now).map(\.chip.years)
    }

    func testTheYearsChipIsGivenOnTheAnniversary() {
        let seventh = at(2025, 12, 13, 12)
        XCTAssertTrue(years(at(2026, 12, 11, 12), known: seventh).isEmpty, "8 × 365 days")
        XCTAssertTrue(years(at(2026, 12, 12, 12), known: seventh).isEmpty, "the day before")
        XCTAssertEqual(years(at(2026, 12, 13, 12), known: seventh), [8])
        let stretch = SoberMath.Stretch(from: quit, to: at(2026, 12, 13, 12))
        XCTAssertEqual(SoberChips.earned([stretch], calendar: utc).last?.times, [.init(since: quit, at: at(2026, 12, 13, 9))])
    }

    func testAChipGivenEarlyStaysAndIsNotGivenAgain() throws {
        // Played on 11 December, when eight years were 8 × 365 days.
        let mark = at(2026, 12, 11, 12), eve = at(2026, 12, 12, 12), day8 = at(2026, 12, 13, 12)
        let given = try XCTUnwrap(SoberChips.Given(playedAt: mark, in: .init(from: quit, to: eve), calendar: utc))
        XCTAssertEqual(given, .init(since: quit, days: 8 * 365))
        for now in [eve, day8, at(2027, 3, 1, 12)] {
            let last = SoberChips.earned([.init(from: quit, to: now)], given: [given], calendar: utc).last
            XCTAssertEqual(last?.chip.years, 8)
            XCTAssertEqual(last?.times.count, 1)
            XCTAssertTrue(years(now, known: mark, given: [given]).isEmpty)
        }
        // A slip before the anniversary: the chip stays, dated when it was given.
        let closed = SoberChips.earned([.init(from: quit, to: eve), .init(from: eve, to: day8)], given: [given], calendar: utc).last
        XCTAssertEqual(closed?.times, [.init(since: quit, at: quit + 8 * 365 * day)])
        // The ninth plays, on its own anniversary.
        XCTAssertEqual(years(at(2027, 12, 13, 12), known: mark, given: [given]), [9])
    }

    func testAMarkOnlyKeepsAChipThatCameEarly() {
        let stretch = SoberMath.Stretch(from: quit, to: at(2027, 1, 1, 12))
        XCTAssertNil(SoberChips.Given(playedAt: at(2026, 12, 10, 12), in: stretch, calendar: utc), "seven years, long reached")
        XCTAssertNil(SoberChips.Given(playedAt: at(2026, 12, 13, 12), in: stretch, calendar: utc))
        XCTAssertNil(SoberChips.Given(playedAt: quit + 30 * day, in: stretch, calendar: utc))
        XCTAssertNil(SoberChips.Given(playedAt: at(2026, 12, 11, 12), in: .init(from: quit, to: at(2026, 12, 1, 12)), calendar: utc), "after it ended")
    }

    func testATimeZoneMoveGivesNoSecondMoment() {
        // Quit on 29 February 2024 at 03:00 in Athens, still the 28th in New York: the year ends there 24 hours later.
        var york = utc, athens = utc
        york.timeZone = TimeZone(identifier: "America/New_York")!
        athens.timeZone = TimeZone(identifier: "Europe/Athens")!
        let since = Int(athens.date(from: DateComponents(year: 2024, month: 2, day: 29, hour: 3))!.timeIntervalSince1970)
        let played = Int(athens.date(from: DateComponents(year: 2025, month: 2, day: 28, hour: 12))!.timeIntervalSince1970)
        func due(_ now: Int, _ calendar: Calendar, _ given: [SoberChips.Given]) -> [SoberChips.Due] {
            SoberChips.due([.init(id: "a", since: since, lastSlip: nil, knownUntil: given.isEmpty ? since : played, given: given)],
                           now: now, openUrge: false, lastMoment: nil, calendar: calendar)
        }
        let first = due(played, athens, [])
        XCTAssertEqual(first.map(\.chip.days), [365])
        let given = first.map { SoberChips.Given(since: $0.since, days: $0.chip.days) }
        let there = Int(york.date(from: DateComponents(year: 2025, month: 2, day: 28, hour: 21))!.timeIntervalSince1970)
        XCTAssertTrue(due(there, york, given).isEmpty)
        XCTAssertEqual(due(there, york, []).count, 1, "without the note it would play again")
    }

    func testAChipStandsForATiersDays() {
        XCTAssertEqual([30, 90, 365, 730, 1_825, 2_000].map { SoberChip.standing(for: $0)?.days }, [30, 90, 365, 730, 1_825, 1_825])
        XCTAssertNil(SoberChip.standing(for: 0))
    }

    func testItWaits() {
        let c = [counter(days: 30)]
        XCTAssertTrue(due(c, urge: true).isEmpty)
        XCTAssertTrue(due(c, last: noon - 7_200).isEmpty, "one a day")
        XCTAssertEqual(due(c, last: noon - 13 * 3_600).count, 1, "yesterday's does not hold today's")
        for hour in 0..<24 {
            let now = noon + (hour - 12) * 3_600 + (hour < 12 ? day : 0)
            XCTAssertEqual(due(c, at: now).isEmpty, hour < 6 || hour >= 22, "hour \(hour)")
        }
    }

    func testNoneWithinADayOfASlipOfAnyCounter() {
        XCTAssertTrue(due([counter(days: 30, slip: noon - day + 1)]).isEmpty)
        XCTAssertTrue(due([counter(days: 30), counter("b", days: 0, slip: noon - 60)]).isEmpty)
        XCTAssertEqual(due([counter(days: 30, slip: noon - day)]).count, 1)
    }

    func testTwoCountersOnOneDayShareTheMoment() {
        XCTAssertEqual(due([counter("a", days: 7), counter("b", days: 30)]).map(\.id), ["b", "a"])
        // Reached the day before: it waits for its own day.
        XCTAssertEqual(due([counter("a", days: 7, reachedAgo: 20 * 3_600), counter("b", days: 30)]).map(\.id), ["b"])
        XCTAssertEqual(due([counter("a", days: 1), counter("b", days: 1), counter("c", days: 1)]).map(\.id), ["a", "b"])
    }

    func testTheFaceOfTheMomentHasTheChipsOwnLinesAllLit() {
        for days in SoberMath.schedule + [730, 3_650] {
            let face = SoberMath.Dial(struck: SoberChip(days: days))
            XCTAssertEqual([face.lines, face.done], [min(days, 365), min(days, 365)])
        }
    }
}
