import XCTest
import StrandAnalytics
import WhoopStore
import StrandFitness
@testable import NOOP_Staging

/// Pins how Tally reads what is typed in the + sheet, and how its sets sit in the day log.
final class TallyTests: XCTestCase {

    private func read(_ text: String) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: Tally.parse(text).map { ($0.exercise.key, $0.amount) })
    }

    func testCountsBeforeEachMove() {
        XCTAssertEqual(read("30 push-ups 20 squats"), ["pushups": 30, "squats": 20])
        XCTAssertEqual(read("10 pullups, 15 dips and 20 sit ups"), ["pullups": 10, "dips": 15, "situps": 20])
    }

    func testTheLastMoveMayCarryItsCountAfter() {
        XCTAssertEqual(read("20 push-ups 10 dips plank 60s"), ["pushups": 20, "dips": 10, "plank": 60])
    }

    func testCountsAfterEachMove() {
        XCTAssertEqual(read("pull-ups 12, squats 25"), ["pullups": 12, "squats": 25])
    }

    func testSetsMultiply() {
        XCTAssertEqual(read("3x10 push-ups"), ["pushups": 30])
        XCTAssertEqual(read("3 sets of 8 pull ups"), ["pullups": 24])
    }

    func testTheSameMoveAddsUp() {
        XCTAssertEqual(read("10 push-ups then 15 push ups"), ["pushups": 25])
    }

    func testAHoldIsSeconds() {
        XCTAssertEqual(read("plank 90s"), ["plank": 90])
        XCTAssertEqual(read("1:30 plank"), ["plank": 90])
        XCTAssertEqual(read("2 min plank"), ["plank": 120])
    }

    func testOtherLanguages() {
        XCTAssertEqual(read("20 Liegestütze"), ["pushups": 20])
        XCTAssertEqual(read("15 отжиманий и 10 подтягиваний"), ["pushups": 15, "pullups": 10])
        XCTAssertEqual(read("12 отжиманий на брусьях"), ["dips": 12])
    }

    func testChinUpsAreNotPullUps() {
        XCTAssertEqual(read("8 chin-ups"), ["chinups": 8])
    }

    func testNoNumberOrNoMoveReadsNothing() {
        XCTAssertTrue(Tally.parse("push-ups").isEmpty)
        XCTAssertTrue(Tally.parse("coffee and 2 eggs").isEmpty)
        XCTAssertTrue(Tally.parse("squatting all day").isEmpty)
    }

    func testTallyItemsAreLoggableButNotJournalCounts() {
        for e in Tally.exercises {
            let item = LogCatalog.item(id: e.itemID)
            XCTAssertNotNil(item, e.key)
            XCTAssertEqual(item?.group, .tally)
            XCTAssertFalse(LogBook.countedItems.contains(e.itemID), "a Tally set is not a journal count")
        }
    }

    func testThePickerKeepsThree() {
        let three = ["pushups", "pullups", "squats"]
        XCTAssertEqual(NoopTallyPrefs.toggle(three, "pullups"), ["pushups", "squats"])
        XCTAssertEqual(NoopTallyPrefs.toggle(["pushups", "squats"], "dips"), ["pushups", "squats", "dips"])
        XCTAssertEqual(NoopTallyPrefs.toggle(three, "dips"), three, "a fourth waits until one comes out")
    }

    // MARK: The widget and Control Center

    func testTheControlCenterMovesAreTheTallyMoves() {
        XCTAssertEqual(Set(TallyMove.allCases.map(\.rawValue)), Set(Tally.exercises.map(\.key)))
        for e in Tally.exercises { XCTAssertEqual(TallyMove(rawValue: e.key)?.step, TallyLogging.step(seconds: e.seconds), e.key) }
    }

    private func widget(turnsAt: Date) -> WidgetPanels.Tally {
        .init(moves: [.init(id: "pushups", name: "Push-ups", symbol: "", hue: 0, seconds: false, week: [1, 2, 3, 4, 5, 6, 40], step: 10)],
              day: "2026-12-20", turnsAt: turnsAt, revision: 3)
    }

    /// The day ends when Aura says so: at 00:30 before bed the evening's count stands, after the turn it is 0.
    func testTheWidgetTurnsOverWithAurasDayNotAtMidnight() {
        let turn = Date(timeIntervalSince1970: 1_800_000_000)
        let t = widget(turnsAt: turn)
        XCTAssertEqual(t.shown(at: turn.addingTimeInterval(-1)).moves[0].count, 40)
        XCTAssertEqual(t.shown(at: turn).moves[0].week, [2, 3, 4, 5, 6, 40, 0])
    }

    func testATapShowsAtOnceAndIsANewRevision() {
        let turn = Date(timeIntervalSince1970: 1_800_000_000)
        let before = widget(turnsAt: turn).adding(10, to: "pushups", at: turn.addingTimeInterval(-60))
        XCTAssertEqual(before.moves[0].count, 50)
        XCTAssertEqual(before.revision, 4)
        let after = widget(turnsAt: turn).adding(10, to: "pushups", at: turn.addingTimeInterval(60))
        XCTAssertEqual(after.moves[0].count, 10)
        // The app files the set by this name until its nights are read: never yesterday's once the day has turned.
        XCTAssertEqual(before.day, "2026-12-20")
        XCTAssertEqual(after.day, "")
        XCTAssertEqual(after.shown(at: turn.addingTimeInterval(120)).moves[0].count, 10)
        XCTAssertEqual(widget(turnsAt: turn).adding(10, to: "squats", at: turn.addingTimeInterval(-60)).revision, 3)
    }

    /// Panels saved by the version before Tally still decode.
    func testOlderPanelsDecode() throws {
        let old = try JSONDecoder().decode(WidgetPanels.self, from: Data(#"{"updated":0}"#.utf8))
        XCTAssertNil(old.tally)
    }

    // MARK: Targets and the backup

    /// The three moves, every move's usual set and the targets come back from a backup.
    @MainActor
    func testTallySettingsRideTheBackup() throws {
        for e in Tally.exercises { XCTAssertTrue(BackupAuraState.keys.contains("noop.tally.usual.\(e.key)"), e.key) }
        let a = "tally-\(UUID().uuidString)", b = "tally-\(UUID().uuidString)"
        let phone = try XCTUnwrap(UserDefaults(suiteName: a)), fresh = try XCTUnwrap(UserDefaults(suiteName: b))
        defer { phone.removePersistentDomain(forName: a); fresh.removePersistentDomain(forName: b) }
        let target = TallyTarget(amount: 40, stepsUp: true, now: Date(timeIntervalSince1970: 1_800_000_000), calendar: .current)
        phone.set("dips,plank,squats", forKey: NoopTallyPrefs.keysKey)
        phone.set(String(decoding: try JSONEncoder().encode(["dips": target]), as: UTF8.self), forKey: NoopTallyTargets.key)
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: phone)), to: fresh)
        XCTAssertEqual(NoopTallyPrefs.exercises(fresh.string(forKey: NoopTallyPrefs.keysKey) ?? "").map(\.key), ["dips", "plank", "squats"])
        XCTAssertEqual(NoopTallyTargets.read(fresh.string(forKey: NoopTallyTargets.key) ?? ""), ["dips": target])
    }

    /// The Move reminder offers ten reps of the first move counted in reps, never ten seconds of a plank.
    @MainActor
    func testTheMoveReminderOffersARepMove() {
        XCTAssertEqual(SittingReminder.move("plank,dips,squats")?.key, "dips")
        XCTAssertEqual(SittingReminder.move(nil)?.key, "pushups")
    }

    /// Its own switch is the only gate, and the interval serves the first reminder and the next.
    @MainActor
    func testTheMoveReminderNeedsOnlyItsOwnSwitch() throws {
        let name = "sitting-\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        XCTAssertFalse(InactivityPrefs.loadConfig(d).enabled)
        d.set(true, forKey: "inactivity.enabled")
        d.set(60, forKey: "inactivity.thresholdMinutes")
        let config = InactivityPrefs.loadConfig(d)
        XCTAssertEqual([config.thresholdMinutes, config.reNudgeMinutes], [60, 60])
        XCTAssertTrue(SedentaryDetector.mayBuzz(config, worn: true, boutEndEpochSec: 12 * 3600, tzOffsetSec: 0))
        XCTAssertFalse(SedentaryDetector.mayBuzz(config, worn: true, boutEndEpochSec: 3 * 3600, tzOffsetSec: 0))
    }

    // MARK: Quests

    @MainActor
    func testQuestDaysCountRepsAndKeepAHoldAsASet() {
        func row(_ id: String, _ item: String, _ day: String, _ amount: Double) -> LogEntryRow {
            LogEntryRow(id: id, deviceId: "d", item: item, day: day, amount: amount, unit: "reps", source: "tap", createdAt: 0)
        }
        let one = NoopCycleDay.date("2026-12-20")!, two = NoopCycleDay.date("2026-12-21")!
        let days = NoopGoalsStore.tallyDays([row("a", "tally.pushups", "2026-12-20", 20), row("b", "tally.squats", "2026-12-20", 15),
                                             row("c", "tally.plank", "2026-12-21", 60), row("d", "coffee", "2026-12-21", 1)])
        XCTAssertEqual(days, [one: 35, two: 0])
        // A day the strap has no row for joins; the others keep what they had.
        let merged = NoopGoalsStore.withTally([.init(date: one, strain: 9, steps: 4_000)], days)
        XCTAssertEqual(merged.map(\.tallyReps), [35, 0])
        XCTAssertEqual(merged.first?.steps, 4_000)
    }
}
