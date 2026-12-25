import XCTest
import StrandAnalytics
import WhoopStore
@testable import NOOP_Staging

/// The packs, what counts as a slip for each, and the counts of everyone who had a counter before them.
final class SoberPackTests: XCTestCase {
    private let now = 1_800_000_000
    private let day = 86_400

    private func row(_ id: String, _ item: String, _ start: Int, amount: Double? = nil, unit: String? = nil, note: String? = nil,
                     end: Int? = nil, answer: Bool? = true, created: Int? = nil) -> LogEntryRow {
        LogEntryRow(id: id, deviceId: LogBook.deviceId, item: item, day: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(start))),
                    start: start, end: end, amount: amount, unit: unit, answer: answer, source: "sheet", note: note, createdAt: created ?? start)
    }

    private func counter(_ key: String, days: Int, unit: String?) -> LogEntryRow {
        row("detox-" + key, DetoxLog.item, now - days * day, amount: 30, unit: unit, note: key)
    }

    private func days(_ rows: [LogEntryRow]) -> Int? { DetoxLog.running(entries: rows, foods: [:], now: now).first?.days(now: now) }

    // MARK: Counters from before the packs

    /// Every way a counter was stored before 23 Dec 2026, with the days it showed then.
    func testExistingCountersKeepTheirCount() {
        XCTAssertEqual(days([counter("alcohol", days: 40, unit: "days"), row("a", "alcohol", now - 9 * day)]), 9)
        XCTAssertEqual(days([counter("smoking", days: 25, unit: "days"), row("t", "tobacco", now - 24 * day)]), 24)
        XCTAssertEqual(days([counter("smoking", days: 25, unit: "sober|EUR|70"), row("t", "tobacco", now - 6 * day)]), 6)
        XCTAssertEqual(days([counter("drugs", days: 60, unit: "days"), row("c", "cannabis", now - 12 * day)]), 12, "cannabis reset it then, and still does")
        XCTAssertEqual(days([counter("drugs", days: 60, unit: "sober||"), row("c", "cannabis", now - 12 * day)]), 12)
        XCTAssertEqual(days([counter("item:tobacco", days: 30, unit: "days"), row("t", "tobacco", now - 3 * day)]), 3)
        XCTAssertEqual(days([counter("item:cannabis", days: 30, unit: "sober|USD|"), row("c", "cannabis", now - 5 * day)]), 5)
        XCTAssertEqual(days([counter("own:Late snacks", days: 30, unit: nil), row("s", DetoxLog.slipItem, now - 8 * day, note: "own:Late snacks")]), 8)
        XCTAssertEqual(days([counter("own:Vaping", days: 14, unit: "days"), row("t", "tobacco", now - 2 * day)]), 14, "a Tobacco entry never reset it")
        XCTAssertEqual(days([counter("sugar", days: 14, unit: "days"), row("k", DetoxLog.slipItem, now - 2 * day, unit: DetoxLog.keptUnit, note: "sugar")]), 14)
    }

    /// Someone who quit smoking or vaping before a vape had its own entry: both still count.
    func testAnExistingSmokingCounterCountsVapesToo() {
        XCTAssertEqual(days([counter("smoking", days: 25, unit: "days"), row("v", "vape", now - 2 * day)]), 2)
        XCTAssertEqual(days([counter("item:tobacco", days: 25, unit: "days"), row("v", "vape", now - 2 * day)]), 2)
    }

    func testAnswersOnAnOldCounterChangeOnlyWhatComesAfter() {
        var old = counter("drugs", days: 60, unit: "sober|EUR|70")
        let setup = DetoxLog.Setup(moneyPerDay: 30, currency: "EUR", minutesPerDay: 70, only: now - 4 * day)
        (old.amount, old.unit) = setup.stored
        XCTAssertEqual(DetoxLog.Setup(row: old), setup)
        XCTAssertEqual(days([old, row("before", "cannabis", now - 12 * day), row("after", "cannabis", now - 2 * day)]), 12)
    }

    // MARK: What resets what

    func testAVapeDoesNotResetASmokingOnlyCounter() {
        let only = counter("smoking", days: 20, unit: DetoxLog.Setup(only: 0).stored.unit)
        XCTAssertEqual(days([only, row("v", "vape", now - 2 * day)]), 20)
        XCTAssertEqual(days([only, row("t", "tobacco", now - 3 * day)]), 3)
        XCTAssertEqual(DetoxLog.stretches(entries: [only, row("v", "vape", now - 2 * day)], foods: [:], now: now).map(\.days), [20], "Clear Run agrees")
    }

    func testCannabisResetsADrugsCounterOnlyWhenItCoversIt() {
        let entry = row("c", "cannabis", now - 2 * day)
        XCTAssertEqual(days([counter("drugs", days: 20, unit: DetoxLog.Setup(only: 0).stored.unit), entry]), 20)
        XCTAssertEqual(days([counter("own:Opioids", days: 20, unit: DetoxLog.Setup().stored.unit), entry]), 20)
        XCTAssertEqual(days([counter("item:cannabis", days: 20, unit: DetoxLog.Setup().stored.unit), entry]), 2)
    }

    func testAVapeResetsTheVapingCounterAndTobaccoDoesNot() {
        let vaping = counter("own:Vaping", days: 20, unit: DetoxLog.Setup().stored.unit)
        XCTAssertEqual(days([vaping, row("v", "vape", now - 2 * day)]), 2)
        XCTAssertEqual(days([vaping, row("t", "tobacco", now - 2 * day)]), 20)
        XCTAssertEqual(DetoxLog.Target.own("Vaping").items, ["vape"], "or the store would never read it")
    }

    func testAVapeIsItsOwnLogItem() {
        for word in ["vape", "vaping", "had a vape"] { XCTAssertEqual(LogCatalog.resolve(word)?.id, "vape", word) }
        for word in ["cigarette", "nicotine", "tobacco"] { XCTAssertEqual(LogCatalog.resolve(word)?.id, "tobacco", word) }
        // The model learned its words before there was a vape.
        XCTAssertEqual(LogInput.checked([LogGuess(thing: "Tobacco")], text: "vape after lunch", items: LogCatalog.items).first?.item.id, "vape")
        XCTAssertEqual(LogInput.checked([LogGuess(thing: "Tobacco")], text: "one cigarette", items: LogCatalog.items).first?.item.id, "tobacco")
    }

    // MARK: Packs

    func testEveryPackHasAKeyThatLeadsBackToIt() {
        for pack in SoberPack.allCases where pack != .general {
            guard let target = pack.target else { XCTFail(pack.rawValue); continue }
            XCTAssertEqual(SoberPack.of(target), pack)
            XCTAssertEqual(DetoxLog.Target(key: target.key), target)
            XCTAssertEqual(DetoxLog.Target.named(pack.title), target, "typed under Something else, it is the same habit")
        }
        XCTAssertNil(SoberPack.general.target)
        for drug in SoberDrug.allCases {
            XCTAssertEqual(SoberPack.of(drug.target), .drugs)
        }
        for key in ["alcohol", "smoking", "drugs", "sugar", "caffeine", "item:tobacco", "item:vape", "item:q:Late snacks", "own:Glücksspiel"] {
            guard let target = DetoxLog.Target(key: key) else { XCTFail(key); continue }
            _ = SoberPack.of(target)
        }
        XCTAssertEqual(SoberPack.allCases.count, 11)
    }

    func testAPackGivenByHandKeepsTheKey() {
        let own = DetoxLog.Target.own("Glücksspiel")
        XCTAssertEqual(SoberPack.of(own, plan: nil), .general)
        var plan = SoberPlan()
        plan.pack = "gambling"
        XCTAssertEqual(SoberPack.of(own, plan: plan), .gambling)
        plan.pack = "fromALaterAura"
        XCTAssertEqual(SoberPack.of(own, plan: plan), .general)
    }

    func testNoHabitIsCountedTwice() {
        let taken: [(target: DetoxLog.Target, pack: SoberPack)] = [(.item("tobacco"), .smoking), (.own("Glücksspiel"), .gambling), (.own("Opioids"), .drugs)]
        XCTAssertTrue(SoberPack.isTaken(.kind(.smoking), by: taken))
        XCTAssertTrue(SoberPack.isTaken(.own("Gambling"), by: taken))
        XCTAssertTrue(SoberPack.isTaken(.own("Opioids"), by: taken))
        XCTAssertFalse(SoberPack.isTaken(.own("Stimulants"), by: taken))
        XCTAssertFalse(SoberPack.isTaken(.own("Vaping"), by: taken))
        XCTAssertFalse(SoberPack.isTaken(.own("Late snacks"), by: [(.own("Biting nails"), .general)]))
        // An ended or resting counter with a pack given by hand is the habit of that pack.
        XCTAssertTrue(SoberPack.isTaken(.own("Glücksspiel"), pack: .gambling, by: [(.own("Gambling"), .gambling)]))
        XCTAssertFalse(SoberPack.isTaken(.own("Glücksspiel"), by: [(.own("Gambling"), .gambling)]))
    }

    func testANoteWithOnlyAChoiceIsNotEmpty() throws {
        let c = counter("drugs", days: 3, unit: nil)
        var plan = SoberPlan(reason: "Me")
        plan.drug = "opioids"
        plan.hour = 21
        plan.reason = nil
        XCTAssertFalse(plan.isEmpty, "clearing the reason keeps the drug and the hour")
        XCTAssertEqual(SoberPlan(row: try XCTUnwrap(plan.row(counter: c, now: now))), plan)
        XCTAssertEqual(SoberDrug.of(.kind(.drugs), plan: plan), .opioids)
        XCTAssertEqual(SoberDrug.of(.own("Pills"), plan: nil), .pills)
    }

    // MARK: One event, one count

    func testASlipAndItsUrgeAreOneEvent() {
        let key = "alcohol"
        // From the page before 23 Dec: the urge row began and ended with the slip.
        let page = [row("detox-1", DetoxLog.slipItem, now - 5 * day, note: key, created: now - 4 * day)]
        let pageUrge = row("soberUrge-9", DetoxLog.urgeItem, now - 5 * day, unit: "stress", note: key, end: now - 5 * day, answer: false)
        // From the urge screen before 23 Dec: written a minute after "I had some", its time moved back by hand.
        let screen = [row("detox-2", DetoxLog.slipItem, now - 3 * day - 7_200, unit: DetoxLog.keptUnit, note: key, created: now - 3 * day + 360)]
        let screenUrge = row("soberUrge-8", DetoxLog.urgeItem, now - 3 * day, unit: "people", note: key, end: now - 3 * day + 300, answer: false)
        // From today on they share an id.
        let fresh = [row("detox-7", DetoxLog.slipItem, now - day, note: key)]
        let freshUrge = row("soberUrge-7", DetoxLog.urgeItem, now - day - 9_000, unit: "tired", note: key, end: now - 2 * day, answer: false)
        let passed = row("soberUrge-6", DetoxLog.urgeItem, now - 900, unit: "bored|moving", note: key, end: now - 300)
        let moments = SoberMoment.joined(slips: page + screen + fresh, urges: [pageUrge, screenUrge, freshUrge, passed])
        XCTAssertEqual(moments.map(\.kind), [.slip, .noted, .slip, .passed])
        XCTAssertEqual(moments.map(\.trigger), [.stress, .people, .tired, .bored])
        XCTAssertEqual(moments.last?.helped, .moving)
        XCTAssertEqual(moments.first?.at, now - 5 * day)
    }

    func testAnUrgeWithoutItsSlip() {
        let left = row("soberUrge-1", DetoxLog.urgeItem, now - day, note: "sugar", end: now - day + 60, answer: false)
        XCTAssertEqual(SoberMoment.joined(slips: [], urges: [left]).map(\.kind), [.urge], "had some, and the slip page was left: one urge")
        let orphan = row("soberUrge-2", DetoxLog.urgeItem, now - day, unit: "stress", note: "sugar", end: now - day, answer: false)
        XCTAssertTrue(SoberMoment.joined(slips: [], urges: [orphan]).isEmpty, "its slip was deleted on the Timeline")
        let beer = row("a", "alcohol", now - day)
        XCTAssertEqual(SoberMoment.joined(slips: [beer, row("b", "alcohol", now - 60)], urges: []).count, 2)
    }

    func testTheUrgeRowHoldsBothAnswers() {
        for (trigger, help) in [(SoberUrge.Trigger.stress, SoberUrge.Help?.none), (.bored, .someone)] {
            let r = row("soberUrge-1", DetoxLog.urgeItem, now, unit: SoberUrge.unit(trigger, help))
            XCTAssertEqual(SoberUrge.said(r).trigger, trigger)
            XCTAssertEqual(SoberUrge.said(r).helped, help)
        }
        XCTAssertEqual(SoberUrge.unit(.stress, nil), "stress", "as every row so far")
        XCTAssertNil(SoberUrge.unit(nil, nil))
        XCTAssertEqual(SoberUrge.said(row("u", DetoxLog.urgeItem, now, unit: "|leaving")).helped, .leaving)
    }

    // MARK: Looking back

    func testLookingBackCountsAndWaits() {
        let key: (Int) -> String = { Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0))) }
        let four = (0..<4).map { SoberMoment(at: now - $0 * day, kind: .passed, trigger: .stress, helped: .moving) }
        XCTAssertFalse(SoberLookBack.isOffered(four))
        XCTAssertTrue(SoberLookBack.isOffered(four + [.init(at: now, kind: .urge)]))
        XCTAssertTrue(SoberLookBack.isOffered([.init(at: now, kind: .noted)]))
        let back = SoberLookBack(moments: four + [.init(at: now, kind: .slip, trigger: .tired)])
        XCTAssertEqual(back.marks(day: key)[key(now)], .slip, "the heaviest thing of the day")
        XCTAssertEqual(back.marks(day: key).count, 4)
        XCTAssertEqual(back.hours().reduce(0, +), 5)
        XCTAssertEqual(back.triggers.map(\.count), [4, 1])
        XCTAssertEqual(back.helped.map(\.help), [.moving])
        XCTAssertNil(back.shortNights(asleep: [key(now): 300], since: key(now - 90 * day), day: key), "too few to set beside the nights")
        let many = SoberLookBack(moments: (0..<20).map { .init(at: now - $0 % 10 * day, kind: .urge) })
        // Days 0 to 9 back have an urge, 8 of them a night; days 10 to 29 have none, 3 of them after a short night.
        let hard = (0..<8).map { (key(now - $0 * day), $0 < 5 ? 330.0 : 450) }
        func others(_ n: Int) -> [(String, Double)] { (10..<(10 + n)).map { (key(now - $0 * day), $0 < 13 ? 330.0 : 450) } }
        func nights(_ asleep: [(String, Double)], since: Int = 90) -> SoberLookBack.ShortNights? {
            many.shortNights(asleep: Dictionary(uniqueKeysWithValues: asleep), since: key(now - since * day), day: key)
        }
        XCTAssertEqual(nights(hard + others(20)), .init(with: 5, days: 8, without: 3, others: 20), "nights not measured are left out")
        XCTAssertEqual(nights(hard + others(20), since: 19)?.others, 10, "days before the start are not the counter's")
        XCTAssertNil(nights(hard + others(6)), "a week of the other days is needed")
        XCTAssertNil(nights(Array(hard.prefix(6)) + others(20)), "and a week of days with an urge")
    }

    // MARK: The clock

    func testTheCardFollowsTheClock() {
        let hard = SoberHard(start: 18, source: .chosen)
        func card(_ hour: Int, _ today: SoberDay? = nil, _ hard: SoberHard? = nil, asks: Bool = true) -> SoberNow {
            SoberNow.card(minute: hour * 60, today: today, hard: hard, asks: asks)
        }
        XCTAssertEqual(card(8, nil, hard), .morning)
        XCTAssertEqual(card(8, .init(promise: false), hard), .next, "Not today closes it")
        XCTAssertEqual(card(3), .next)
        XCTAssertEqual(card(17, .init(promise: true), hard), .hard, "an hour before")
        XCTAssertEqual(card(20, nil, hard), .hard)
        XCTAssertEqual(card(21, nil, hard), .evening)
        XCTAssertEqual(card(21, .init(felt: .okay), hard), .next)
        XCTAssertEqual(card(8, asks: false), .next)
        XCTAssertEqual(card(21, asks: false), .next)
        let night = SoberHard(start: 23, source: .chosen)
        XCTAssertEqual(night.end, 2)
        XCTAssertTrue(night.isNear(22 * 60))
        XCTAssertTrue(night.isNear(60))
        XCTAssertFalse(night.isNear(2 * 60))
    }

    func testLearnedHoursGoBeforeChosenOnesAndThoseBeforeTheGuess() {
        var plan = SoberPlan()
        let window = SoberHours.Window(start: 20, inside: 11, of: 20)
        XCTAssertEqual(SoberHard.of(learned: nil, plan: plan, pack: .alcohol, guesses: true), .init(start: 18, source: .guess))
        XCTAssertNil(SoberHard.of(learned: nil, plan: plan, pack: .gambling, guesses: true), "unknown is unknown")
        XCTAssertNil(SoberHard.of(learned: nil, plan: plan, pack: .alcohol, guesses: false))
        plan.hour = 15
        XCTAssertEqual(SoberHard.of(learned: nil, plan: plan, pack: .alcohol, guesses: false)?.start, 15)
        XCTAssertEqual(SoberHard.of(learned: window, plan: plan, pack: .alcohol, guesses: true), .init(start: 20, source: .learned(window)))
    }

    func testTheDaysAnswersReadBack() {
        var am = row(SoberDay.id("2027-01-15", morning: true), SoberDay.item, now, unit: "am")
        am.answer = true
        var pm = row(SoberDay.id("2027-01-15", morning: false), SoberDay.item, now, amount: 3, unit: "pm", note: "Long one")
        pm.answer = nil
        let key = am.day
        XCTAssertEqual(SoberDay.days([am, pm])[key], SoberDay(promise: true, felt: .hard, line: "Long one"))
    }
}
