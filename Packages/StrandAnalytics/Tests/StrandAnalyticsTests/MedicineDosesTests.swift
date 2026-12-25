import XCTest
@testable import StrandAnalytics

final class MedicineDosesTests: XCTestCase {
    private typealias M = MedicineDoses
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Athens")!
        return c
    }()
    /// Monday 28 December 2026.
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 28) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private let twice = M.Medicine(id: "a", times: [8 * 60, 20 * 60])
    private func doses(_ m: [M.Medicine], back: Int = 0, ahead: Int = 0, now: Date? = nil) -> [M.Dose] {
        M.doses(m, now: now ?? at(12), back: back, ahead: ahead, calendar: calendar)
    }
    private func keys(_ logs: [M.Log], ticked: [String: String] = [:], back: Int = 0) -> Set<String> {
        Set(M.taken(doses([twice], back: back), ticked: ticked, logs: logs).keys)
    }

    func testDosesFollowTheClockAndTheWeekdays() {
        XCTAssertEqual(doses([twice]).map(\.key), ["a|2026-12-28|480", "a|2026-12-28|1200"])
        let mondays = M.Medicine(id: "w", times: [9 * 60], weekdays: [2])
        XCTAssertEqual(doses([mondays], ahead: 7).map(\.day), ["2026-12-28", "2027-01-04"])
        // The night the clocks go forward (28 March 2027).
        let spring = calendar.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 1))!
        XCTAssertEqual(calendar.component(.hour, from: doses([twice], now: spring)[0].at), 8)
    }

    func testAnEntryClosesTheNearestOpenDose() {
        XCTAssertEqual(keys([.init(id: "1", medicine: "a", at: at(9, 30))]), ["a|2026-12-28|480"])
        XCTAssertEqual(keys([.init(id: "1", medicine: "a", at: at(19, 30))]), ["a|2026-12-28|1200"])
        // Late for the morning's, and far too early for the evening's: the evening reminder still comes.
        XCTAssertEqual(keys([.init(id: "1", medicine: "a", at: at(15))]), ["a|2026-12-28|480"])
        XCTAssertEqual(keys([.init(id: "1", medicine: "b", at: at(9))]), [])
        XCTAssertEqual(keys([.init(id: "1", medicine: "a", at: at(8)), .init(id: "2", medicine: "a", at: at(8, 5))]),
                       ["a|2026-12-28|480"], "a second entry does not close the evening")
    }

    func testAfterMidnightTheEveningDoseIsClosed() {
        let late = M.doses([twice], now: at(0, 30, day: 29), back: 1, ahead: 0, calendar: calendar)
        let taken = M.taken(late, ticked: [:], logs: [.init(id: "1", medicine: "a", at: at(8)), .init(id: "2", medicine: "a", at: at(0, 20, day: 29))])
        XCTAssertEqual(taken, ["a|2026-12-28|480": "1", "a|2026-12-28|1200": "2"])
    }

    func testATickIsForItsOwnDoseAndGoesWithItsEntry() {
        let ticked = ["a|2026-12-28|1200": "1"]
        XCTAssertEqual(keys([.init(id: "1", medicine: "a", at: at(12))], ticked: ticked), ["a|2026-12-28|1200"])
        XCTAssertEqual(keys([], ticked: ticked), [], "deleted on the Timeline")
    }

    func testWhatIsStillToComeAndWhatStopsIt() {
        let both = doses([twice, .init(id: "b", times: [20 * 60])], ahead: 1)
        XCTAssertEqual(M.coming(both, taken: [], now: at(12)).map { $0.map(\.medicine) }, [["a", "b"], ["a"], ["a", "b"]])
        XCTAssertEqual(M.coming(both, taken: ["a|2026-12-28|1200"], now: at(12)).first?.map(\.medicine), ["b"])
        XCTAssertEqual(M.coming(both, taken: ["a|2026-12-28|1200", "b|2026-12-28|1200"], now: at(12)).first?.first?.day, "2026-12-29")
    }

    func testTheRemindersEndAtTheFirstDoseAfterTheWindow() {
        let window = doses([twice], ahead: 7)
        let end = M.ends([twice], now: at(12), ahead: 7, calendar: calendar)
        XCTAssertEqual(end, calendar.date(from: DateComponents(year: 2027, month: 1, day: 5, hour: 8)))
        XCTAssertLessThan(window.last!.at, end!)
        // Planned a day later, it moves on by a day.
        XCTAssertEqual(M.ends([twice], now: at(12, day: 29), ahead: 7, calendar: calendar),
                       calendar.date(from: DateComponents(year: 2027, month: 1, day: 6, hour: 8)))
        // Once a week: the Monday after the last one planned.
        let mondays = M.Medicine(id: "w", times: [9 * 60], weekdays: [2])
        XCTAssertEqual(M.ends([mondays], now: at(12), ahead: 7, calendar: calendar),
                       calendar.date(from: DateComponents(year: 2027, month: 1, day: 11, hour: 9)))
        XCTAssertNil(M.ends([], now: at(12), ahead: 7, calendar: calendar))
    }

    func testOneBuzzPerTimeAndNoneWhenTakenOrLate() {
        let all = doses([twice])
        XCTAssertTrue(M.buzzes(all, taken: [], last: nil, now: at(8, 1)))
        XCTAssertFalse(M.buzzes(all, taken: [], last: at(8), now: at(8, 1)))
        XCTAssertFalse(M.buzzes(all, taken: ["a|2026-12-28|480"], last: nil, now: at(8, 1)))
        XCTAssertFalse(M.buzzes(all, taken: [], last: nil, now: at(8, 6)))
        XCTAssertFalse(M.buzzes(all, taken: [], last: nil, now: at(7, 59)))
    }
}
