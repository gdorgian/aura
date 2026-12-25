import WhoopStore
import XCTest
@testable import NOOP_Staging

/// The day the wearer trains for: its phases, its count, its record and its place in a backup.
@MainActor
final class EventCountdownTests: XCTestCase {
    private let race = YearBarDay(2027, 4, 18)

    private func fresh() throws -> UserDefaults {
        let name = "event-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testTheUsualPlanIsA140DayOne() {
        let event = EventCountdown(name: "Race", day: race, today: YearBarDay(2026, 11, 1))
        XCTAssertEqual(EventCountdown.Phase.allCases.map(event.days), [56, 56, 14, 14])
        XCTAssertEqual(event.start(.base), YearBarDay(2026, 11, 29))
        // 24 December is the 26th day: base, week 4 of 8.
        let today = YearBarDay(2026, 12, 24), now = event.running(on: today)
        XCTAssertEqual(event.left(on: today), 115)
        XCTAssertEqual(now?.phase, .base)
        XCTAssertEqual(now?.week, 4)
        XCTAssertEqual(now?.of, 8)
        // Before the plan there is a count and no phase.
        XCTAssertNil(event.running(on: YearBarDay(2026, 11, 28)))
        XCTAssertEqual(event.left(on: YearBarDay(2026, 11, 28)), 141)
    }

    func testAPhaseStartsOnItsFirstDayAndEndsBeforeTheNext() {
        let event = EventCountdown(name: "Race", day: race, today: YearBarDay(2026, 11, 1))
        for phase in EventCountdown.Phase.allCases {
            XCTAssertEqual(event.running(on: event.start(phase))?.phase, phase)
            XCTAssertEqual(event.running(on: event.end(phase).adding(-1))?.phase, phase)
        }
    }

    func testTheDayItselfAndAfterHaveNoPhase() {
        let event = EventCountdown(name: "Race", day: race, today: YearBarDay(2027, 1, 1))
        XCTAssertEqual(event.left(on: race), 0)
        XCTAssertNil(event.running(on: race))
        XCTAssertEqual(event.left(on: race.adding(3)), -3)
        XCTAssertNil(event.running(on: race.adding(3)))
    }

    func testANearDayKeepsTheSharesOfWhatIsLeft() {
        let near = EventCountdown(name: "Race", day: race, today: race.adding(-50))
        XCTAssertEqual(EventCountdown.Phase.allCases.map(near.days), [20, 20, 5, 5])
        XCTAssertEqual(near.start(.base), race.adding(-50))
        // Tomorrow, today and a day in the past: never out of order, and never a crash.
        for days in [1, 0, -4] {
            let event = EventCountdown(name: "Race", day: race, today: race.adding(-days))
            let starts = EventCountdown.Phase.allCases.map { event.start($0) }
            XCTAssertEqual(starts, starts.sorted())
            XCTAssertEqual(EventCountdown.Phase.allCases.map(event.days).reduce(0, +), max(0, days))
        }
        XCTAssertNotNil(EventCountdown(name: "Race", day: race, today: race.adding(-1)).running(on: race.adding(-1)))
    }

    func testAPhaseCannotPassItsNeighbours() {
        var event = EventCountdown(name: "Race", day: race, today: YearBarDay(2026, 11, 1))
        event.move(.peak, to: race.adding(60))
        XCTAssertEqual(event.start(.peak), event.start(.taper))
        XCTAssertEqual(event.days(.peak), 0)
        event.move(.build, to: YearBarDay(2020, 1, 1))
        XCTAssertEqual(event.start(.build), event.start(.base))
        // A phase of no days never runs.
        XCTAssertEqual(event.running(on: event.start(.base))?.phase, .build)
        XCTAssertEqual(event.running(on: event.start(.taper))?.phase, .taper)
    }

    func testMovingTheDayMovesItsPlan() {
        var event = EventCountdown(name: "Race", day: race, today: YearBarDay(2026, 11, 1))
        event.move(.taper, to: race.adding(-7))
        event.move(to: race.adding(14))
        XCTAssertEqual(event.day, YearBarDay(2027, 5, 2))
        XCTAssertEqual(EventCountdown.Phase.allCases.map(event.days), [56, 56, 21, 7])
    }

    func testItIsKeptCarriedInABackupAndDeleted() throws {
        let phone = try fresh(), other = try fresh()
        XCTAssertNil(EventCountdown.load(from: phone))
        let event = EventCountdown(name: "Race", day: race, today: YearBarDay(2026, 11, 1))
        EventCountdown.save(event, to: phone)
        XCTAssertEqual(EventCountdown.load(from: phone), event)
        XCTAssertTrue(BackupAuraState.keys.contains(EventCountdown.key))
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: phone)), to: other)
        XCTAssertEqual(EventCountdown.load(from: other), event)
        EventCountdown.save(nil, to: phone)
        XCTAssertNil(phone.object(forKey: EventCountdown.key))
    }

    func testADamagedRecordIsNoDay() throws {
        for text in ["nothing", #"{"name":"Race","on":"2027-04-18","starts":[]}"#, #"{"name":"Race","on":"2027-04-31","starts":["2027-01-01","2027-01-02","2027-01-03","2027-01-04"]}"#,
                     #"{"name":"Race","on":"2027-04-18","starts":["2027-01-01","2027-03-02","2027-02-03","2027-04-04"]}"#] {
            XCTAssertNil(EventCountdown.decode(Data(text.utf8)), text)
        }
    }

    /// Each state says something of its own.
    func testTheCardsLine() {
        let event = EventCountdown(name: "Race", day: race, today: YearBarDay(2026, 11, 1))
        let lines = [NoopEventCard.line(nil, race)] + [-200, -100, 0, 5].map { NoopEventCard.line(event, race.adding($0)) }
        XCTAssertEqual(Set(lines).count, lines.count)
    }

    /// The card asks for a breath by its id, and an id the catalog does not hold falls back to another breath.
    func testTheBreathCardStartsWhatItSays() {
        XCTAssertEqual(NoopBreatheCatalog.item(id: NoopBreathCard.breath(pace: nil), lockedPace: nil, demo: false).stages.map(\.seconds), [4, 4, 4, 4])
        let own = NoopBreatheCatalog.item(id: NoopBreathCard.breath(pace: 5.5), lockedPace: 5.5, demo: false)
        XCTAssertEqual(own.id, "noop.resonance")
        XCTAssertEqual(own.cycleSeconds, 60 / 5.5, accuracy: 1e-9)
    }

    /// The breath card takes the place of "Bring it down" in its own theme only, and is no card of Today's.
    func testTheBreathCardIsNotOfferedOnToday() {
        XCTAssertFalse(NoopThemeCards.all.contains { $0.id == NoopBreathCard.section.id })
        XCTAssertEqual(NoopBreathCard.section.theme, "clay")
        XCTAssertEqual(NoopEventCard.section.theme, "clay")
    }
}
