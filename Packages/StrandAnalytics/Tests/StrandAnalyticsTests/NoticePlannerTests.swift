import XCTest
@testable import StrandAnalytics

final class NoticePlannerTests: XCTestCase {
    private typealias P = NoticePlanner
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Athens")!
        return c
    }()
    private var morning: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 8))! }
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 0) -> Date {
        calendar.date(byAdding: .day, value: day, to: calendar.date(bySettingHour: hour, minute: minute, second: 0, of: morning)!)!
    }
    private func set(_ id: String, _ date: Date) -> P.Notice { .init(id: id, at: date, wearerSet: true) }
    private func own(_ id: String, _ date: Date, rank: Int = 0, until: Date? = nil, early: TimeInterval = 0,
                     ownQuiet: Bool = false) -> P.Notice {
        .init(id: id, at: date, wearerSet: false, rank: rank, usefulUntil: until ?? date.addingTimeInterval(4 * 3_600),
              mayComeEarlier: early, keepsOwnQuiet: ownQuiet)
    }
    private func plan(_ n: [P.Notice], now: Date? = nil, limit: Int = P.places, others: [Date] = [], sent: [Date] = [],
                      quiet: P.Quiet? = nil) -> P.Plan {
        P.plan(n, now: now ?? morning, limit: limit, others: others, sent: sent, quiet: quiet, calendar: calendar)
    }
    private let night = P.Quiet(start: 22 * 60, end: 7 * 60)

    func testOf80DueTheNearest64Stay() {
        let all = (1...80).map { set("n\($0)", morning.addingTimeInterval(Double($0) * 3_600)) }
        let first = plan(all.shuffled())
        XCTAssertEqual(Set(first.times.keys), Set((1...64).map { "n\($0)" }))
        XCTAssertEqual(first.waiting.count, 16)
        XCTAssertEqual(Set(first.waiting.values), [.place])
        // Ten hours on ten have gone out, and the next ten take their places.
        let later = plan(all, now: morning.addingTimeInterval(10 * 3_600))
        XCTAssertEqual(Set(later.times.keys), Set((11...74).map { "n\($0)" }))
    }

    func testTheWearersOwnTimesComeFirst() {
        let mine = (1...5).map { set("mine\($0)", at(20, day: $0)) }
        let result = plan([own("near", at(9))] + mine, limit: 5)
        XCTAssertEqual(result.times.count, 5)
        XCTAssertNil(result.times["near"])
        XCTAssertEqual(result.waiting, ["near": .place])
    }

    func testTheLastWordComesWhereTheRemindersEnd() {
        let doses = (1...10).map { set("dose-\($0)", at(9, day: $0)) }
        let end = P.Notice(id: "dose-end", at: at(9, day: 11), wearerSet: true, closes: "dose-")
        let all = plan(doses + [end])
        XCTAssertEqual(all.times.count, 11)
        XCTAssertEqual(all.times["dose-end"], at(9, day: 11))
        // Out of places, with a plan of the wearer's among them: it takes the time of the first dose that has none.
        let cut = plan(doses + [end, set("plan", at(20, day: 2))], limit: 6)
        XCTAssertEqual(Set(cut.times.keys), ["dose-1", "dose-2", "plan", "dose-3", "dose-4", "dose-end"])
        XCTAssertEqual(cut.times["dose-end"], at(9, day: 5))
        // The next day a place is free and it moves on.
        XCTAssertEqual(plan(doses + [end, set("plan", at(20, day: 2))], now: at(10, day: 1), limit: 6).times["dose-end"], at(9, day: 6))
        // Only a plan waits: the reminders are whole.
        XCTAssertEqual(plan([doses[0], end, set("plan", at(20, day: 2))], limit: 2).times, ["dose-1": at(9, day: 1), "dose-end": at(9, day: 11)])
        XCTAssertEqual(plan(doses + [end], limit: 0).times, [:])
    }

    func testTheWearersOwnTimesAreNeverMovedNorCounted() {
        let mine = (0..<20).map { set("m\($0)", at(23, $0)) }
        let result = plan(mine, quiet: night)
        XCTAssertEqual(result.times, Dictionary(uniqueKeysWithValues: mine.map { ($0.id, $0.at) }))
        XCTAssertEqual(plan(mine + [own("a", at(12))], quiet: night).times["a"], at(12))
    }

    func testSuggestionsKeepTheirDistance() {
        let result = plan([set("medicine", at(18)), own("backup", at(18), rank: 1), own("week", at(18, 5))], others: [at(18, 40)])
        XCTAssertEqual(result.times["medicine"], at(18))
        XCTAssertEqual(result.times["week"], at(18, 15))
        XCTAssertEqual(result.times["backup"], at(18, 55), "18:30 is too near 18:40")
    }

    func testAMovedNoticeDoesNotDriftWithEachPlan() {
        let notices = [set("a", at(18)), own("b", at(18))]
        XCTAssertEqual(plan(notices, now: at(9)), plan(notices, now: at(17, 59)))
    }

    func testSixSuggestionsADay() {
        let all = (0..<8).map { own("s\($0)", at(9 + $0), rank: $0) }
        let result = plan(all)
        XCTAssertEqual(result.waiting, ["s6": .day, "s7": .day])
        // What went out today counts too.
        XCTAssertEqual(plan(all, now: at(8, 30), sent: [at(8), at(8, 16)]).times.count, 4)
        XCTAssertEqual(plan([own("s", at(9, day: 1))], sent: (0..<6).map { at(1 + $0) }).times.count, 1, "another day")
    }

    func testQuietHours() {
        let late = own("late", at(23), until: at(12, day: 1))
        XCTAssertEqual(plan([late], quiet: night).times["late"], at(7, day: 1))
        XCTAssertEqual(plan([late]).times["late"], at(23))
        XCTAssertEqual(plan([own("streak", at(23), until: at(23, 59))], quiet: night).waiting, ["streak": .late])
        XCTAssertEqual(plan([own("jet lag", at(23), ownQuiet: true)], quiet: night).times["jet lag"], at(23))
    }

    func testANudgeBeforeBedComesALittleEarlyInstead() {
        let nudge = own("bed", at(22, 30), until: at(23), early: 3_600)
        XCTAssertEqual(plan([nudge], quiet: night).times["bed"], at(21, 59))
        let tooLate = own("bed", at(23, 30), until: at(23, 59), early: 3_600)
        XCTAssertEqual(plan([tooLate], quiet: night).waiting, ["bed": .late])
    }
}
