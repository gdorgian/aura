import XCTest
import WhoopStore
@testable import StrandAnalytics

final class JournalFillTests: XCTestCase {
    private let day = "2026-12-10"
    private let all: Set<String> = ["sauna", "nap", "alcohol", "intimacy", "stretching"]

    private func row(_ item: String, source: String, answer: Bool? = nil, amount: Double? = nil,
                     id: String? = nil) -> LogEntryRow {
        LogEntryRow(id: id ?? "j-\(day)-\(item)", deviceId: "noop-log", item: item, day: day, amount: amount,
                    answer: answer, source: source, createdAt: 0)
    }

    private func plan(_ wants: [JournalFill.Want], rows: [LogEntryRow] = [], imported: Set<String> = [],
                      declined: Set<String> = [], tracked: Set<String>? = nil) -> [JournalFill.Action] {
        JournalFill.plan(wants: wants, days: [day], rows: rows, importedAnswers: imported,
                         declined: declined, tracked: tracked ?? all)
    }

    // MARK: Sources

    func testSportsMapOnlyToTheirOwnItem() {
        let wants = JournalFill.fromWorkouts([(day, "sauna"), (day, "yoga"), (day, "running"), (day, "icebath"),
                                              (day, "sexualactivity"), (day, "sexualactivity")])
        let byItem = Dictionary(uniqueKeysWithValues: wants.map { ($0.item, $0) })
        XCTAssertEqual(Set(byItem.keys), ["sauna", "iceBath", "intimacy"])
        XCTAssertNil(byItem["sauna"]?.count)
        XCTAssertEqual(byItem["intimacy"]?.count, 2)
        XCTAssertEqual(byItem["sauna"]?.source, .workout)
    }

    func testNapsCountPerDay() {
        XCTAssertEqual(JournalFill.fromNaps([day: 2, "2026-12-09": 0]),
                       [.init(day: day, item: "nap", count: 2, source: .sleep)])
    }

    func testAlcoholFromFoodsSkipsTracesAndCountsServings() {
        let wants = JournalFill.fromFoods([(day, 14, 2), (day, 2, 1), (day, nil, 1), (day, 20, 0.4),
                                           ("2026-12-09", 0.5, 1)])
        XCTAssertEqual(wants, [.init(day: day, item: "alcohol", count: 3, source: .food)])
    }

    // MARK: Per source: filled, manual wins both ways, cleared stays, no source unchanged

    private let cases: [(item: String, want: JournalFill.Want)] = [
        ("sauna", .init(day: "2026-12-10", item: "sauna", count: nil, source: .workout)),
        ("nap", .init(day: "2026-12-10", item: "nap", count: 1, source: .sleep)),
        ("alcohol", .init(day: "2026-12-10", item: "alcohol", count: 2, source: .food)),
    ]

    func testSourceWithNoAnswerFills() {
        for c in cases { XCTAssertEqual(plan([c.want]), [.write(c.want)], c.item) }
    }

    func testManualYesWinsAndIsNeverTakenBack() {
        for c in cases {
            // The source is gone, the wearer said yes by hand: nothing changes.
            XCTAssertEqual(plan([], rows: [row(c.item, source: "tap", answer: true)]), [], c.item)
            XCTAssertEqual(plan([c.want], rows: [row(c.item, source: "tap", answer: true, amount: 5)]), [], c.item)
        }
    }

    func testManualNoWinsOverTheSource() {
        for c in cases {
            XCTAssertEqual(plan([c.want], rows: [row(c.item, source: "tap", answer: false)]), [], c.item)
        }
    }

    func testClearedDayStaysCleared() {
        for c in cases {
            XCTAssertEqual(plan([c.want], declined: ["\(day)|\(c.item)"]), [], c.item)
        }
    }

    func testDayWithoutSourceIsUnchanged() {
        XCTAssertEqual(plan([]), [])
        // An item answered by hand on a day with no source stays as it is.
        XCTAssertEqual(plan([], rows: [row("sauna", source: "tap", answer: false)]), [])
    }

    // MARK: More

    func testFillTakenBackWhenItsSourceGoes() {
        for c in cases {
            let held = JournalFill.row(for: c.want, deviceId: "noop-log", now: 0)
            XCTAssertEqual(plan([], rows: [held]), [.remove(day: day, item: c.item)], c.item)
            XCTAssertEqual(plan([c.want], rows: [held]), [], c.item)
        }
    }

    func testCountFollowsTheSource() {
        let held = JournalFill.row(for: .init(day: day, item: "nap", count: 1, source: .sleep), deviceId: "noop-log", now: 0)
        let two = JournalFill.Want(day: day, item: "nap", count: 2, source: .sleep)
        XCTAssertEqual(plan([two], rows: [held]), [.write(two)])
    }

    func testMixedCountIsNeitherRewrittenNorTakenBack() {
        let fill = JournalFill.row(for: .init(day: day, item: "nap", count: 1, source: .sleep), deviceId: "noop-log", now: 0)
        let tap = row("nap", source: "tap", id: "tap-1")
        XCTAssertEqual(plan([], rows: [fill, tap]), [])
        XCTAssertEqual(plan([.init(day: day, item: "nap", count: 3, source: .sleep)], rows: [fill, tap]), [])
    }

    func testImportedNoStaysNo() {
        let want = JournalFill.Want(day: day, item: "sauna", count: nil, source: .workout)
        XCTAssertEqual(plan([want], imported: ["\(day)|sauna"]), [])
        // A fill written before the history was imported gives way to it.
        let held = JournalFill.row(for: want, deviceId: "noop-log", now: 0)
        XCTAssertEqual(plan([want], rows: [held], imported: ["\(day)|sauna"]), [.remove(day: day, item: "sauna")])
    }

    // MARK: The wearer's own items

    func testOwnItemIsFilledByTheSportOfItsName() {
        let done: [(day: String, names: Set<String>)] = [
            (day, ["yoga", "\u{438}\u{43e}\u{433}\u{430}"]), (day, ["yoga"]), (day, ["activity"]), ("2026-12-09", ["tabletennis"]),
        ]
        func wants(_ question: String, counted: Bool = false) -> [JournalFill.Want] {
            JournalFill.fromWorkouts(done, own: [(question, counted)])
        }
        XCTAssertEqual(wants("Yoga"), [.init(day: day, item: "q:Yoga", count: nil, source: .workout)])
        XCTAssertEqual(wants("Yoga", counted: true).first?.count, 2)
        XCTAssertEqual(wants("table tennis").first?.item, "q:table tennis")
        XCTAssertEqual(wants("\u{418}\u{43e}\u{433}\u{430}").count, 1, "named in the wearer's language")
        XCTAssertEqual(wants("Yoga class booked"), [], "only mentions it")
        XCTAssertEqual(wants("Activity"), [], "a session with no sport")
        XCTAssertEqual(wants("Took creatine"), [])
    }

    func testOwnItemFollowsTheSameRules() {
        let id = "q:Yoga"
        let want = JournalFill.Want(day: day, item: id, count: nil, source: .workout)
        let mine: Set<String> = [id]
        let held = JournalFill.row(for: want, deviceId: "noop-log", now: 0)
        XCTAssertEqual(held.source, "workout", "stays marked as filled")
        XCTAssertEqual(plan([want], tracked: mine), [.write(want)])
        XCTAssertEqual(plan([want], rows: [held], tracked: mine), [])
        XCTAssertEqual(plan([want], rows: [row(id, source: "tap", answer: true)], tracked: mine), [])
        XCTAssertEqual(plan([want], rows: [row(id, source: "tap", answer: false)], tracked: mine), [], "a no by hand stays")
        XCTAssertEqual(plan([], rows: [row(id, source: "tap", answer: true)], tracked: mine), [])
        XCTAssertEqual(plan([want], declined: ["\(day)|\(id)"], tracked: mine), [], "cleared stays cleared")
        XCTAssertEqual(plan([want], imported: ["\(day)|\(id)"], tracked: mine), [])
        XCTAssertEqual(plan([], rows: [held], tracked: mine), [.remove(day: day, item: id)], "its workout was deleted")
        XCTAssertEqual(plan([want], tracked: all), [], "not tracked")
    }

    func testUntrackedItemIsNotFilled() {
        let want = JournalFill.Want(day: day, item: "sauna", count: nil, source: .workout)
        XCTAssertEqual(plan([want], tracked: ["alcohol"]), [])
        // An item no longer tracked keeps its earlier fills; nothing is taken back.
        let held = JournalFill.row(for: want, deviceId: "noop-log", now: 0)
        XCTAssertEqual(plan([], rows: [held], tracked: ["alcohol"]), [])
    }

    func testDaysOutsideTheRangeAreLeftAlone() {
        let other = JournalFill.Want(day: "2026-12-01", item: "sauna", count: nil, source: .workout)
        XCTAssertEqual(plan([other]), [])
    }

    func testRowShape() {
        let yes = JournalFill.row(for: .init(day: day, item: "sauna", count: nil, source: .workout), deviceId: "noop-log", now: 7)
        XCTAssertEqual(yes.id, "j-\(day)-sauna")
        XCTAssertEqual(yes.answer, true)
        XCTAssertNil(yes.amount)
        XCTAssertNil(yes.start)
        XCTAssertEqual(yes.source, "workout")
        let one = JournalFill.row(for: .init(day: day, item: "nap", count: 1, source: .sleep), deviceId: "noop-log", now: 7)
        XCTAssertNil(one.answer)
        XCTAssertNil(one.amount)
        let two = JournalFill.row(for: .init(day: day, item: "nap", count: 2, source: .sleep), deviceId: "noop-log", now: 7)
        XCTAssertEqual(two.amount, 2)
        XCTAssertTrue(JournalFill.isFill("sleep"))
        XCTAssertFalse(JournalFill.isFill("tap"))
        XCTAssertFalse(JournalFill.isFill("auto"))
    }
}
