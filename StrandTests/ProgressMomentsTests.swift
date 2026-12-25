import XCTest
import StrandFitness
@testable import NOOP_Staging

/// The one celebration queue (plan U3): one event is one moment, its chest opens inside it and never again on its own,
/// full screens and banners keep their daily caps, and nothing rises at night.
final class ProgressMomentsTests: XCTestCase {

    private var suites: [String] = []

    override func tearDownWithError() throws {
        for name in suites { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        suites = []
    }

    private func freshDefaults() throws -> UserDefaults {
        let name = "moments-test-\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private func day(_ n: Int) -> Date { Date(timeIntervalSinceReferenceDate: 800_000_000 + Double(n) * 86_400) }
    private func at(_ hour: Int, on d: Date) -> Date { Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: d)! }
    private let cal = Calendar(identifier: .gregorian)

    private func run(_ n: Int) -> WearRun.Reading {
        WearRun.reading((0..<n).map { WearDayStreak.WeekDay(date: day($0), day: .worn) }, freezes: [], calendar: cal)
    }

    @MainActor private func stores() throws -> (NoopGoalsStore, NoopProgressStore, UserDefaults) {
        let d = try freshDefaults()
        let goals = NoopGoalsStore(defaults: d, replaced: { false })
        let progress = NoopProgressStore(defaults: d, goals: goals, replaced: { false })
        // The first run saves history quietly (and gives the Welcome chest); what comes after is news.
        progress.settle(trophies: [], wear: run(29), timeKeys: [], training: nil, now: day(28))
        return (goals, progress, try freshDefaults())
    }

    @MainActor func testARungIsOneMomentAndItsChestIsNotShownAgain() throws {
        let (goals, progress, book) = try stores()
        let thirty = run(30)
        progress.settle(trophies: TrophyEngine.evaluate(["always-on": thirty.bestSteps], calendar: cal), wear: thirty,
                        timeKeys: [], training: nil, now: day(29))
        var banners = 0
        let queue = ProgressMoments(progress: progress, goals: goals, defaults: book, banner: { _, _ in banners += 1 })

        let show = try XCTUnwrap(queue.next(now: at(14, on: day(29))))
        guard case let .moment(m, chest) = show else { return XCTFail("expected one full moment, got \(show)") }
        XCTAssertEqual(m.rung, 30)
        // Always On Tier I (20) crossed on day 19 is history by now; a tier on the rung's own day would ride inside
        // this moment (`ProgressRulesTests.testARungAndItsTierAreOneMomentWithOneChest`).
        XCTAssertEqual(m.awards, [])
        XCTAssertEqual(chest?.id, "sr-30")
        XCTAssertEqual(banners, 0)

        queue.shown(show)
        XCTAssertTrue(progress.moments.isEmpty)
        // Next comes the Welcome chest, never the rung's chest a second time.
        XCTAssertEqual(queue.next(now: at(14, on: day(29))), .chest(try XCTUnwrap(goals.chests.first { $0.id == ProgressRules.welcomeChestId })))
        queue.shown(.chest(try XCTUnwrap(goals.chests.first { $0.id == ProgressRules.welcomeChestId })))
        XCTAssertNil(queue.next(now: at(14, on: day(29))))
        XCTAssertTrue(goals.unopened.contains { $0.id == "sr-30" }, "it still waits to be opened in the collection")
    }

    @MainActor func testFirstTiersAreBannersTwoADayThenTheBellOnly() throws {
        let (goals, progress, book) = try stores()
        goals.markPresented(ProgressRules.welcomeChestId)
        // One a day, each Tier I crossed today at its own minute: three events.
        func daily(_ n: Int, at offset: Double) -> [TrophyEvent] {
            (0..<n).map { TrophyEvent(date: day(29 - $0).addingTimeInterval(offset)) }
        }
        func tierOne(_ id: String) -> Int { Int(TrophyCatalog.named(id)!.thresholds[0]) }
        let trophies = TrophyEngine.evaluate(["show-up": daily(tierOne("show-up"), at: 0), "full-nights": daily(tierOne("full-nights"), at: 100),
                                              "green-days": daily(tierOne("green-days"), at: 200)], calendar: cal)
        progress.settle(trophies: trophies, wear: run(29), timeKeys: [], training: nil, now: day(29))
        XCTAssertEqual(progress.moments.count, 3, "three events, three moments")

        var quiet: [Bool] = []
        let queue = ProgressMoments(progress: progress, goals: goals, defaults: book, banner: { b, q in if case .medal = b { quiet.append(q) } })
        XCTAssertNil(queue.next(now: at(14, on: day(29))))
        XCTAssertEqual(quiet, [false, false, true])
        XCTAssertTrue(progress.moments.isEmpty)
    }

    /// A step toward a tier is a small banner: no chest, never full screen, shown once, then kept in `seen`.
    @MainActor func testAStepIsABannerOnceAndNoChest() throws {
        let (goals, progress, book) = try stores()
        goals.markPresented(ProgressRules.welcomeChestId)
        // Full Nights Tier I is 15: the 8th night, today, is the second step of four; the first (night 4) is old.
        let nights = TrophyEngine.evaluate(["full-nights": (0..<8).map { TrophyEvent(date: day(29 - $0)) }], calendar: cal)
        progress.settle(trophies: nights, wear: run(29), timeKeys: [], training: nil, now: day(29))
        XCTAssertEqual(progress.stepBanners.map(\.id), ["full-nights.1.2"])
        XCTAssertTrue(progress.moments.isEmpty)

        var posted: [String] = []
        let queue = ProgressMoments(progress: progress, goals: goals, defaults: book, banner: { b, _ in
            if case let .step(s) = b { posted.append(s.id) }
        })
        XCTAssertNil(queue.next(now: at(14, on: day(29))), "a step never takes the screen")
        XCTAssertEqual(posted, ["full-nights.1.2"])
        XCTAssertTrue(progress.stepBanners.isEmpty)
        XCTAssertEqual(goals.chests.map(\.id), [ProgressRules.welcomeChestId], "no chest for a step")

        // Saved as seen: the same reading on the next run shows nothing again.
        progress.settle(trophies: nights, wear: run(29), timeKeys: [], training: nil, now: day(29))
        XCTAssertTrue(progress.stepBanners.isEmpty)
    }

    /// Tier IV takes the screen once the trophies are read; the small sport medals share one banner. Nothing is lost.
    @MainActor func testSportMedalsWaitForTheTrophiesAndShareOneBanner() throws {
        let d = try freshDefaults()
        func live(_ running: Int, others: [String]) -> [AuraSportMedals.Progress] {
            let runs = (0..<running).compactMap { AuraSportMedals.Session(sport: "Running", source: "manual", start: day($0)) }
            let rest = others.compactMap { AuraSportMedals.Session(sport: $0, source: "manual", start: day(39)) }
            return AuraSportMedals.progress(runs + rest, calendar: cal)
        }
        var ledger = AuraSportMedals.Ledger()
        ledger.record(live(39, others: []), now: day(38), calendar: cal)
        ledger.record(live(40, others: ["Yoga", "Boxing"]), now: day(39), calendar: cal)
        d.set(try JSONEncoder().encode(NoopProgressStore.StoredTrophies(backfilled: true, sports: ledger)), forKey: NoopProgressStore.trophiesKey)
        let goals = NoopGoalsStore(defaults: d, replaced: { false })
        let progress = NoopProgressStore(defaults: d, goals: goals, replaced: { false })
        var banners: [Int] = []
        let queue = ProgressMoments(progress: progress, goals: goals, defaults: try freshDefaults(), banner: { b, _ in
            if case let .sports(medals) = b { banners.append(medals.count) }
        })
        XCTAssertNil(queue.next(now: at(14, on: day(39))), "a trophy moment may still come")
        XCTAssertEqual(banners, [])

        progress.settle(trophies: [], wear: nil, timeKeys: [], training: nil, now: day(39))
        let show = try XCTUnwrap(queue.next(now: at(14, on: day(39))))
        XCTAssertEqual(show, .sport("sport-running.4"))
        XCTAssertEqual(banners, [2], "two small medals, one banner")
        queue.shown(show)
        XCTAssertTrue(progress.pendingSportMedals.isEmpty)
        XCTAssertNil(queue.next(now: at(14, on: day(39))))
    }

    @MainActor func testNothingRisesAtNight() throws {
        let (goals, progress, book) = try stores()
        let thirty = run(30)
        progress.settle(trophies: [], wear: thirty, timeKeys: [], training: nil, now: day(29))
        let queue = ProgressMoments(progress: progress, goals: goals, defaults: book, banner: { _, _ in })
        XCTAssertNil(queue.next(now: at(23, on: day(29))))
        XCTAssertNil(queue.next(now: at(3, on: day(30))))
        XCTAssertNotNil(queue.next(now: at(14, on: day(30))))
    }

    /// The New day screen is gone: a night that only moves counts raises nothing in the morning,
    /// and a rung reached overnight still comes, once, on its own screen.
    @MainActor func testAnOrdinaryMorningRaisesNothingAndARungStillComes() throws {
        let (goals, progress, book) = try stores()
        goals.markPresented(ProgressRules.welcomeChestId)
        let queue = ProgressMoments(progress: progress, goals: goals, defaults: book, banner: { _, _ in })
        let nights = { (n: Int) in TrophyEngine.evaluate(["full-nights": (0..<n).map { TrophyEvent(date: self.day($0)) }], calendar: self.cal) }
        progress.settle(trophies: nights(27), wear: run(28), timeKeys: [], training: nil, now: day(27))
        while let show = queue.next(now: at(8, on: day(28))) { queue.shown(show) }
        progress.settle(trophies: nights(28), wear: run(29), timeKeys: [], training: nil, now: day(28))
        XCTAssertNil(queue.next(now: at(8, on: day(29))))

        progress.settle(trophies: nights(29), wear: run(30), timeKeys: [], training: nil, now: day(29))
        let show = try XCTUnwrap(queue.next(now: at(8, on: day(30))))
        guard case let .moment(m, chest) = show else { return XCTFail("expected the rung, got \(show)") }
        XCTAssertEqual(m.rung, 30)
        XCTAssertEqual(chest?.id, "sr-30")
        queue.shown(show)
        XCTAssertNil(queue.next(now: at(9, on: day(30))))
    }
}
