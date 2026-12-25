import XCTest
import StrandAnalytics
import StrandFitness
import WhoopStore
@testable import NOOP_Staging

/// When a Sober chip's moment plays, and that its picture and its haptics share one time.
@MainActor
final class NoopChipTests: XCTestCase {
    private let day = 86_400
    /// Noon UTC on 15 Jan 2027.
    private let now = 1_800_014_400
    private var marks: NoopChipMarks!
    private let suite = "noop.chip.tests"
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    override func setUp() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        marks = NoopChipMarks(defaults: defaults)
    }

    override func tearDown() async throws {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private func shown(_ id: String = "a", since: Int, made: Int? = nil, edited: Int? = nil) -> SoberStore.Shown {
        let row = LogEntryRow(id: id, deviceId: LogBook.deviceId, item: DetoxLog.item, day: "2027-01-01", start: since, answer: true,
                              source: "sheet", note: "alcohol", createdAt: made ?? since, editedAt: edited)
        return .init(counters: [DetoxLog.State(row: row, target: .kind(.alcohol), setup: .init(), started: since, lastSlip: nil,
                                               slips: 0, noted: 0, longest: now - since)])
    }

    func testDaysPassedBeforeThereWereChipsAreQuietWithOneLine() {
        let old = shown(since: now - 40 * day)
        XCTAssertTrue(marks.due(old, now: now, calendar: calendar).isEmpty)
        XCTAssertTrue(marks.alreadyYours)
        marks.saidAlreadyYours()
        XCTAssertFalse(marks.alreadyYours)
        // The next milestone after the first look plays.
        let later = now + 20 * day
        XCTAssertEqual(marks.due(old, now: later, calendar: calendar).map(\.chip.days), [60])
    }

    func testAMomentPlaysOnce() {
        let counter = shown(since: now)
        XCTAssertTrue(marks.due(counter, now: now, calendar: calendar).isEmpty)
        let next = now + day + 60
        let due = marks.due(counter, now: next, calendar: calendar)
        XCTAssertEqual(due.map(\.chip.days), [1])
        marks.give(due, now: next)
        XCTAssertTrue(marks.due(counter, now: next + 60, calendar: calendar).isEmpty)
        XCTAssertTrue(marks.due(counter, now: next + day, calendar: calendar).isEmpty)
        XCTAssertEqual(marks.due(counter, now: now + 3 * day + 60, calendar: calendar).map(\.chip.days), [3])
    }

    /// A moment that played on day 8 × 365, while that was a year, left only its time: the chip stays and plays no more.
    func testAYearGivenEarlyStaysAndPlaysNoMore() throws {
        func at(_ month: Int, _ day: Int, _ year: Int = 2026) -> Int {
            Int(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!.timeIntervalSince1970)
        }
        let counter = shown(since: at(12, 13, 2018))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(at(1, 1), forKey: "noop.sober.chips.from")
        defaults.set(at(12, 11), forKey: "noop.sober.chips.known.a")
        for now in [at(12, 12), at(12, 13), at(12, 20)] {
            XCTAssertTrue(marks.due(counter, now: now, calendar: calendar).isEmpty)
            let state = counter.counters[0]
            let chips = state.chips(now: now, given: marks.given(state, now: now, calendar: calendar), calendar: calendar)
            XCTAssertEqual(chips.last?.chip.years, 8)
        }
        let ninth = marks.due(counter, now: at(12, 13, 2027), calendar: calendar)
        XCTAssertEqual(ninth.map(\.chip.years), [9])
        marks.give(ninth, now: at(12, 13, 2027))
        XCTAssertTrue(marks.due(counter, now: at(12, 14, 2027), calendar: calendar).isEmpty)
    }

    func testAMovedQuitDateGivesNothing() {
        _ = marks.due(shown("other", since: now - day / 2), now: now, calendar: calendar)
        let later = now + 5 * day
        XCTAssertTrue(marks.due(shown(since: later - 30 * day, made: now - 400 * day, edited: later), now: later, calendar: calendar).isEmpty)
    }

    func testPeekingWritesNothing() {
        XCTAssertTrue(marks.due(shown(since: now - 40 * day), now: now, peeking: true, calendar: calendar).isEmpty)
        XCTAssertFalse(marks.alreadyYours)
    }

    func testEveryScoreCutsThenLandsThenRests() {
        for (days, again) in [(1, false), (30, false), (180, false), (365, false), (3_650, false), (365, true)] {
            let score = NoopChipScore(SoberChip(days: days), again: again)
            XCTAssertEqual(score.drawn(0), 0)
            XCTAssertLessThan(score.cut.upperBound, score.hit)
            XCTAssertEqual(score.fall(score.cut.upperBound), 0, accuracy: 0.001)
            XCTAssertEqual(score.fall(score.hit), 1, accuracy: 0.001)
            var last = 0.0
            for step in 0...200 {
                let drawn = score.drawn(score.length * Double(step) / 200)
                XCTAssertGreaterThanOrEqual(drawn, last - 0.0001)
                XCTAssertLessThanOrEqual(drawn, 1)
                last = drawn
            }
            // The live chip takes over exactly where the moment leaves it.
            let end = score.pose(score.length)
            XCTAssertEqual(end.pitch, NoopChipPose.rest.pitch, accuracy: 0.0001)
            XCTAssertEqual(end.yaw, NoopChipPose.rest.yaw, accuracy: 0.0001)
            XCTAssertEqual(score.sweep(score.length), 0, accuracy: 0.0001)
            XCTAssertFalse(score.open(score.length))
            // Flat until it falls, so its lines lie on the dial's.
            XCTAssertEqual(score.pose(score.cut.upperBound), NoopChipPose(pitch: 0, yaw: 0))
        }
        XCTAssertEqual(NoopChipScore(SoberChip(days: 365), again: false).hit, NoopHaptics.chipYearHitAt)
        XCTAssertEqual(NoopChipScore(SoberChip(days: 365), again: true).kind, .day)
    }

    // MARK: The chips

    private static let milestones = SoberMath.schedule.filter { $0 < 365 } + (1...50).map { $0 * 365 }

    func testEveryMilestoneHasItsDesign() throws {
        for days in Self.milestones {
            let chip = SoberChip(days: days), item = try XCTUnwrap(AuraMedalArt.item("sober-\(days)"), "\(days)")
            XCTAssertEqual(item.mesh, "chip")
            XCTAssertFalse(NoopChipText.made(chip).isEmpty)
        }
        // The same number twice is never the same metal and colour: 3, 7, 14 and 30 stand for days and for years.
        for n in [3, 7, 14, 30] {
            let days = try XCTUnwrap(AuraMedalArt.item("sober-\(n)")), years = try XCTUnwrap(AuraMedalArt.item("sober-\(n * 365)"))
            XCTAssertNotEqual(days.tone, years.tone)
        }
    }

    func testAWeekSaysSevenDaysAndAYearSaysOneYear() {
        let week = SoberChip(days: 7), year = SoberChip(days: 365), first = SoberChip(days: 1)
        XCTAssertEqual([week, year, first].map(NoopChipText.figure), ["7", "1", "24"])
        XCTAssertEqual([week, year, first].map { NoopChipText.unit($0, language: "en") }, ["DAYS", "YEAR", "hours"])
        XCTAssertEqual(Set(Self.milestones.map { NoopChipText.figure(SoberChip(days: $0)) + ($0 < 365 ? "d" : "y") }).count, Self.milestones.count)
    }

    /// The lines are counted on the finished picture, along a circle that every line crosses.
    func testEveryLineIsOneDayFree() throws {
        for days in SoberMath.schedule + (Array(1...10) + [13, 15, 20, 25, 30, 40, 50]).map({ $0 * 365 }) {
            let chip = SoberChip(days: days), front = try XCTUnwrap(NoopChipArt.front(chip))
            XCTAssertEqual(lines(on: front), min(days, 365), "\(days)")
        }
    }

    private func lines(on picture: CGImage) -> Int {
        guard let data = picture.dataProvider?.data as Data? else { return 0 }
        func metal(_ x: Double, _ y: Double) -> Double {
            let i = Int(x), j = Int(y), u = x - Double(i), v = y - Double(j)
            func at(_ i: Int, _ j: Int) -> Double { Double(data[j * picture.bytesPerRow + i * 4]) }
            return (at(i, j) * (1 - u) + at(i + 1, j) * u) * (1 - v) + (at(i, j + 1) * (1 - u) + at(i + 1, j + 1) * u) * v
        }
        let steps = 14_600, r = 0.765 * 512
        let ring = (0..<steps).map { i -> Double in
            let turn = (Double(i) + 0.5) / Double(steps) * 2 * .pi
            return metal(511.5 + r * sin(turn), 511.5 - r * cos(turn))
        }
        var count = 0, on = (ring.last ?? 0) > 127
        for value in ring {
            if !on, value > 150 { count += 1; on = true } else if on, value < 105 { on = false }
        }
        return count
    }

    func testStonesCountTheYears() {
        for years in 1...50 {
            let stones = NoopChipBand(SoberChip(days: years * 365)).stones
            XCTAssertEqual(stones.reduce(0) { $0 + ($1 ? 10 : 1) }, years == 1 ? 0 : years)
            XCTAssertLessThanOrEqual(stones.count, 13)
        }
        XCTAssertTrue(NoopChipBand(SoberChip(days: 180)).stones.isEmpty)
    }

    /// A chip given before the chips looked like this keeps its date and is not given again: the marks and the days are the same.
    func testAChipGivenBeforeTheNewLookIsNotGivenAgain() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let since = now - 30 * day - 600
        defaults.set(since, forKey: "noop.sober.chips.from")
        defaults.set([since, 30, now - 500], forKey: "noop.sober.chips.given.a")
        defaults.set(now - 500, forKey: "noop.sober.chips.last")
        let counter = shown(since: since)
        for later in [now, now + day, now + 20 * day] { XCTAssertTrue(marks.due(counter, now: later, calendar: calendar).isEmpty) }
        let chips = counter.counters[0].chips(now: now, given: marks.given(counter.counters[0], now: now, calendar: calendar), calendar: calendar)
        XCTAssertEqual(chips.map(\.chip.days), [1, 3, 7, 14, 30])
        XCTAssertEqual(chips.last?.times.map(\.at), [since + 30 * day])
    }

    // MARK: The back

    private func set(_ reason: String) -> [NoopChipArt.Reason.Line] { NoopChipArt.Reason(reason).set(from: -205, to: 128) }

    func testAReasonFillsTheBackAndIsCutAtAWord() {
        let short = set("For my girls."), words = "I want to be there in the mornings, remember every evening, and be someone my children can call."
        XCTAssertEqual(short.map(\.text), ["For my girls."])
        XCTAssertEqual(short[0].size, NoopChipArt.Reason.sizes[0])
        let some = set(words)
        XCTAssertLessThan(some[0].size, short[0].size)
        XCTAssertEqual(some.map(\.text).joined(separator: " "), words)
        let long = set(String(repeating: "mornings with everyone ", count: 20))
        XCTAssertTrue(long.last?.text.hasSuffix("…") ?? false)
        XCTAssertTrue(long.last?.text.dropLast().split(separator: " ").allSatisfy { ["mornings", "with", "everyone"].contains($0) } ?? false)
    }

    func testEveryKindOfReasonStaysOnTheField() {
        let reasons = ["a", "Maria ❤️\nAnton 👶🏽\nour dog 🐶", "🏃‍♀️🌅💙", "One\n\n\nTwo\r\nThree\nFour\nFive\nSix\nSeven\nEight\nNine",
                       "Für die Verantwortung gegenüber meiner Familie und die Geburtstagsüberraschungen.",
                       "Хочу просыпаться по утрам с ясной головой и быть рядом с детьми.",
                       "მინდა, დილით შვილებთან ერთად ვიყო და ყველაფერი მახსოვდეს.",
                       "Donaudampfschifffahrtsgesellschaftskapitänsmützenabzeichen", String(repeating: "a", count: 400)]
        for reason in reasons {
            let lines = set(reason)
            XCTAssertFalse(lines.isEmpty, reason)
            for line in lines {
                XCTAssertGreaterThanOrEqual(line.size, 38)
                // Its corners lie inside the ring at 365.
                XCTAssertLessThan(hypot(line.ink.width / 2, abs(line.y) + line.size * 0.5), 365, line.text)
            }
        }
        XCTAssertEqual(set("Maria\nAnton").map(\.text), ["Maria", "Anton"])
        XCTAssertFalse(set("🏃‍♀️🌅💙").contains { $0.text.contains("…") })
    }

    func testNoReasonLeavesNoGap() throws {
        for empty in ["", "  ", "\n \n"] {
            XCTAssertTrue(NoopChipArt.Reason(empty).isEmpty)
            let chip = SoberChip(days: 30)
            let blank = try XCTUnwrap(NoopChipArt.back(chip, .init(earned: now, reason: empty))?.dataProvider?.data as Data?)
            XCTAssertEqual(blank, NoopChipArt.back(chip, .init(earned: now))?.dataProvider?.data as Data?)
        }
    }

    /// The reason is on the back of the chip in the hand, only when the wearer lets it. A still and a share card hold the
    /// milestone and nothing they wrote.
    func testAReasonIsOnlyOnTheBackAndOnlyWhenAllowed() throws {
        let state = shown(since: now - 8 * day).counters[0], earned = try XCTUnwrap(state.chips(now: now).last)
        var plan = SoberPlan()
        plan.reason = "For Ana."
        XCTAssertNil(NoopChipShown(earned, counter: state, plan: plan).back.reason)
        plan.reasonOnChips = true
        let shown = NoopChipShown(earned, counter: state, plan: plan)
        XCTAssertEqual(shown.back.reason, "For Ana.")
        XCTAssertEqual(shown.back.earned, state.since + 7 * day)
        let card = String(describing: AuraShareChip(chip: shown.chip, tint: shown.target.tint))
        XCTAssertFalse(card.contains("For Ana."))
    }

    /// Clear Run's tiers are chips' days, so its own moment stays silent; every other trophy still has one.
    func testOnlyClearRunIsSilent() throws {
        let at = Date(timeIntervalSince1970: TimeInterval(now))
        let sober = try XCTUnwrap(ProgressRules.moments(awards: [.init(id: "clear-run.1", date: at)], rungs: []).first)
        let nights = try XCTUnwrap(ProgressRules.moments(awards: [.init(id: "full-nights.1", date: at)], rungs: []).first)
        XCTAssertTrue(ProgressMoments.isSober(sober))
        XCTAssertFalse(ProgressMoments.isSober(nights))
        let rung = try XCTUnwrap(ProgressRules.moments(awards: [], rungs: [.init(rung: 7, date: at)]).first)
        XCTAssertFalse(ProgressMoments.isSober(rung))
    }
}
