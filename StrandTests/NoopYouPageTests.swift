#if os(iOS)
import StrandFitness
import XCTest
@testable import NOOP_Staging

final class NoopYouPageTests: XCTestCase {
    // MARK: Ways in

    @MainActor func testYouStandsOnTodayAndOldYouStillOpensNutrition() {
        let nav = NoopNavigation(resetsDay: false)
        nav.reset(to: .youPage)
        XCTAssertEqual(nav.path, [.today, .youPage])
        XCTAssertEqual(nav.selectedTab, .today)
        XCTAssertEqual(NoopNavigation.landing(.you), .nutrition)
    }

    @MainActor func testProfileOpensYouAndGoesBackToOneAlreadyOpen() {
        let nav = NoopNavigation(resetsDay: false)
        nav.reset(to: .today)
        nav.push(.settings)
        nav.openProfile()
        XCTAssertEqual(nav.path, [.today, .settings, .youPage], "a settings search result keeps its way back")
        nav.push(.ages)
        nav.openProfile()
        XCTAssertEqual(nav.path, [.today, .settings, .youPage])
    }

    // MARK: Body age

    func testBodyAgeColumnIsLeftOutUnderEighteenAndWithoutABirthday() {
        var record = NoopAgesRecord()
        record.bodyAge = 29.3
        XCTAssertEqual(NoopYouAge(record: record, confirmed: false, age: 30), .hidden)
        XCTAssertEqual(NoopYouAge(record: record, confirmed: true, age: 17), .hidden)
        XCTAssertEqual(NoopYouAge(record: record, confirmed: true, age: 18), .age(AgesFormat.plain(29.3)))
    }

    func testBodyAgeColumnCountsNightsThenShowsADash() {
        var record = NoopAgesRecord()
        record.loaded = true
        record.totalNights = 5
        XCTAssertEqual(NoopYouAge(record: record, confirmed: true, age: 30), .learning(5, of: 14))
        record.totalNights = 40
        XCTAssertEqual(NoopYouAge(record: record, confirmed: true, age: 30), .missing)
    }

    // MARK: Your details

    func testBirthdaysRunFromThirteenToAHundred() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let today = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 15)))
        let range = ProfileStore.birthdays(on: today, calendar: cal)
        XCTAssertEqual(cal.dateComponents([.year], from: range.upperBound, to: today).year, 13)
        XCTAssertEqual(cal.dateComponents([.year], from: range.lowerBound, to: today).year, 100)
    }

    // MARK: Devices

    private func strap(_ status: StrapStatus = .ready, connected: Bool = true, syncing: Bool = false, syncPercent: Int? = nil,
                       charging: Bool = false, percent: Int? = 76, radio: NoopYouRadio = .on, looking: Bool = false) -> NoopYouStrapState {
        .resolve(status: status, connected: connected, syncing: syncing, syncPercent: syncPercent, charging: charging,
                 percent: percent, radio: radio, looking: looking)
    }

    func testStrapStatesAndTheirOrder() {
        XCTAssertEqual(strap().link, .ready)
        XCTAssertEqual(strap(syncing: true, syncPercent: 42).link, .syncing(42))
        XCTAssertEqual(strap(syncing: true, charging: true).link, .syncing(nil), "a running sync is said before the charge")
        XCTAssertEqual(strap(charging: true, percent: 57).link, .charging)
        XCTAssertEqual(strap(charging: true, percent: 100).link, .full)
        XCTAssertEqual(strap(.connecting).link, .connecting)
        XCTAssertEqual(strap(.liveHeartRateOnly).link, .heartRateOnly)
        XCTAssertEqual(strap(.offline, connected: false).link, .disconnected)
        XCTAssertEqual(strap(.offline, connected: false, looking: true).link, .looking)
        XCTAssertEqual(strap(.needsYou(.refusesToPair), connected: false, radio: .off), .init(link: .radioOff), "no radio comes before any problem")
        XCTAssertEqual(strap(.offline, connected: false, radio: .denied).link, .radioDenied)
    }

    func testStrapLowIsUnderTwentyAndOffThePack() {
        XCTAssertTrue(strap(percent: 19).low)
        XCTAssertFalse(strap(percent: 20).low)
        XCTAssertFalse(strap(charging: true, percent: 14).low)
        XCTAssertFalse(strap(percent: nil).low)
    }

    func testEveryStrapProblemStandsBesideTheLink() {
        let all: [StrapProblem] = [.refusesToPair, .pairingPaused, .handshakeOff, .handshakeUnanswered, .pairingReset, .behind, .historyHeld, .whoop4Refused]
        for problem in all {
            let away = strap(.needsYou(problem), connected: false)
            XCTAssertEqual(away.problem, problem)
            XCTAssertTrue(away.reconnects)
            XCTAssertEqual(strap(.needsYou(problem)).problem, problem)
        }
        XCTAssertEqual(strap(.needsYou(.historyHeld), syncing: true).link, .heartRateOnly, "held history never reads as syncing")
    }

    func testFitbitStates() {
        XCTAssertEqual(NoopYouFitbitState.resolve(link: .off, streaming: false, google: .connected), .google)
        XCTAssertNil(NoopYouFitbitState.google.dot)
        XCTAssertEqual(NoopYouFitbitState.resolve(link: .connected, streaming: false, google: .needsSignIn), .needsSignIn)
        XCTAssertEqual(NoopYouFitbitState.resolve(link: .connected, streaming: false, google: .signedOut), .connected)
        XCTAssertEqual(NoopYouFitbitState.resolve(link: .away, streaming: false, google: .signedOut), .notConnected)
        XCTAssertEqual(NoopYouFitbitState.resolve(link: .looking, streaming: false, google: .connected), .looking)
        XCTAssertEqual(NoopStrapPicture.Model.fitbit(named: "Fitbit Air"), .air)
        XCTAssertNil(NoopStrapPicture.Model.fitbit(named: "Charge 6"))
    }

    // MARK: Links

    func testLinksThatNameADeviceOpenItsPageOverYou() {
        XCTAssertEqual(NoopNavigation.onYou(.strap), [.today, .youPage, .strap])
        XCTAssertEqual(NoopNavigation.onYou(.fitbit), [.today, .youPage, .fitbit])
        XCTAssertEqual(NoopNavigation.onYou(.googleHealth), [.today, .youPage, .fitbit])
        XCTAssertEqual(NoopNavigation.onYou(.fitnessProgress), [.today, .youPage])
        XCTAssertNil(NoopNavigation.onYou(.rest))
        // An installed widget's link still names a page that exists.
        XCTAssertEqual(NoopRoute(rawValue: WidgetLink.strap.route), .strap)
        XCTAssertEqual(NoopRoute(rawValue: WidgetLink.strap.parent ?? ""), .youPage)
    }

    // MARK: Streak

    /// Thursday 24 December 2026, 20:00; the week starts on Monday the 21st.
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.firstWeekday = 2; return c }
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 20))! }
    private func dec(_ day: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day))! }

    /// `hours` of wear by December day; days not named were worn 12 hours from the 1st on.
    private func streak(_ hours: [Int: Double], synced: Date? = nil, freezes: [Date] = [], pauses: [NoopGoalsStore.Pause] = [],
                        atRisk: Double? = nil, wearLeft: TimeInterval = 0, wornFrom: Int = 1) -> NoopYouStreak {
        var coverage: [Date: Double] = [:]
        for day in wornFrom...24 { coverage[dec(day)] = (hours[day] ?? (day == 24 ? 0 : 12)) * 3_600 }
        let reading = WearDayStreak.reading(coverage: coverage, syncedThrough: synced ?? now, today: now, calendar: cal)
        var paused = Set<Date>()
        for pause in pauses { for day in 1...31 where pause.start <= dec(day) && dec(day) <= pause.end { paused.insert(dec(day)) } }
        let run = WearRun.reading(reading.history, freezes: freezes, paused: paused, calendar: cal)
        return NoopYouStreak(.init(shown: .init(reading, coverage: coverage, today: now, calendar: cal), history: reading.history, wear: run,
                                   pauses: pauses, atRisk: atRisk, wearLeft: wearLeft, now: now, calendar: cal, locale: Locale(identifier: "en_US")))
    }

    func testAPlainWeek() {
        let s = streak([:])
        XCTAssertEqual(s.week.map(\.mark), [.worn, .worn, .worn, .today, .upcoming, .upcoming, .upcoming])
        XCTAssertFalse(s.lit)
        XCTAssertTrue(streak([24: 5]).lit)
    }

    func testAFreezeDayShowsTheFreezeAndIsNamed() {
        let s = streak([23: 0], freezes: [dec(2)])
        XCTAssertEqual(s.week[2].mark, .freeze)
        XCTAssertNil(s.repair)
        XCTAssertTrue(s.line?.contains("Wednesday") == true)
    }

    func testARepairCountsItsDaysAndNamesTheLast() {
        // Monday missed, Tuesday and Wednesday worn: one more of today, Friday and Saturday.
        let s = streak([21: 0])
        XCTAssertEqual(s.week[0].mark, .missed)
        XCTAssertEqual(s.repair?.worn, 2)
        XCTAssertEqual(s.repair?.daysLeft, 3)
        XCTAssertTrue(s.repair?.note.contains("Saturday") == true)
    }

    func testAFinishedRepairIsNamedForTwoDays() {
        let done = streak([20: 0])
        XCTAssertEqual(done.tone, .good, "Monday to Wednesday repaired Sunday's miss")
        XCTAssertNil(done.repair)
        XCTAssertNotEqual(streak([17: 0]).tone, .good, "a repair from days ago is not news")
    }

    func testARunThatStartedAgainWasNotRepaired() {
        let s = streak([15: 0, 16: 0, 17: 0, 18: 0, 19: 0, 20: 0])
        XCTAssertNotEqual(s.tone, .good)
        XCTAssertNil(s.repair)
    }

    func testALateDayIsNotSyncedNeverMissed() {
        let s = streak([23: 0], synced: dec(23).addingTimeInterval(3_600))
        XCTAssertEqual(s.week[2].mark, .notSynced)
        XCTAssertTrue(s.line?.contains("Wednesday") == true)
    }

    func testAPausedDayIsPausedAndAWornOneKeepsItsCheck() {
        let s = streak([22: 0], pauses: [.init(start: dec(22), end: dec(27))])
        XCTAssertTrue(s.paused)
        XCTAssertEqual(s.week.map(\.mark), [.worn, .paused, .worn, .paused, .paused, .paused, .paused])
        XCTAssertTrue(s.line?.contains("Sunday") == true)
    }

    func testAtRiskSaysWhatIsLeft() {
        let s = streak([:], atRisk: 0.5, wearLeft: 45 * 60)
        XCTAssertEqual(s.week[3].mark, .atRisk(0.5))
        XCTAssertEqual(s.tone, .amber)
        XCTAssertTrue(s.line?.contains("45") == true)
    }

    // MARK: Weekly challenge

    func testStampRowsAndTheNextChest() {
        XCTAssertEqual([0, 1, 3, 4, 7, 8].map(NoopYouChallenge.nextChest), [1, 4, 4, 8, 8, 12])
        for wins in 1...12 { XCTAssertEqual(AuraFocusWeek.chestIDs(for: wins).last == "focus-\(wins)", NoopYouChallenge.pays(wins)) }
        XCTAssertEqual(NoopYouChallenge.row(stamps: 0, justEarned: false), 1...4)
        XCTAssertEqual(NoopYouChallenge.row(stamps: 4, justEarned: true), 1...4)
        XCTAssertEqual(NoopYouChallenge.row(stamps: 4, justEarned: false), 5...8)
    }

    func testChallengeStates() {
        func quest(_ tier: WeeklyQuests.Tier, done: Double) -> NoopGoalsStore.QuestReading {
            .init(quest: .init(kind: .sessions, tier: tier, target: 2), done: done)
        }
        let done = WeeklyQuests.Tier.allCases.map { quest($0, done: 2) }
        let monday = dec(21)
        let chest = "qa-\(Int(monday.timeIntervalSince1970))"
        func state(_ quests: [NoopGoalsStore.QuestReading], focus: NoopGoalsStore.QuestReading? = nil, stamps: Int = 0, waiting: [String] = []) -> NoopYouChallenge.State {
            NoopYouChallenge(quests: quests, focus: focus, stamps: stamps, waiting: waiting, weekStart: monday).state
        }
        XCTAssertEqual(state([quest(.bronze, done: 1)]), .quests)
        XCTAssertEqual(state(done, waiting: [chest]), .allDone(chestWaits: true))
        XCTAssertEqual(state(done), .allDone(chestWaits: false))
        XCTAssertEqual(state(done, focus: quest(.gold, done: 0)), .focus, "a focus comes before the three quests")
        XCTAssertEqual(state(done, focus: quest(.gold, done: 2), stamps: 4, waiting: ["focus-4"]), .focusDone(chestWaits: true))
        XCTAssertEqual(state(done, focus: quest(.gold, done: 2), stamps: 2, waiting: ["focus-1"]), .focusDone(chestWaits: false))
    }
}
#endif
