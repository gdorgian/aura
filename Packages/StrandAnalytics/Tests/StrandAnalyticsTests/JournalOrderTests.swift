import XCTest
import WhoopStore
@testable import StrandAnalytics

final class JournalOrderTests: XCTestCase {
    private func row(_ item: String, _ day: Int, answer: Bool? = nil, source: String = "tap", n: Int = 0) -> LogEntryRow {
        LogEntryRow(id: "\(item)-\(day)-\(n)", deviceId: "noop-log", item: item, day: "2026-12-\(day)",
                    answer: answer, source: source, createdAt: 0)
    }

    func testUsesCountDaysAnsweredByHand() {
        let uses = JournalOrder.uses([
            row("alcohol", 10), row("alcohol", 10, n: 1), row("alcohol", 11),
            row("stress", 10, answer: false), row("stress", 11, answer: true),
            row("sauna", 10, answer: true, source: "workout"),
        ])
        XCTAssertEqual(uses, ["alcohol": 2, "stress": 1], "two on one day is one day; a no and a fill do not count")
    }

    func testMostUsedStandFirstAndTiesKeepTheirOrder() {
        let ids = ["mood", "stress", "alcohol", "q:Took creatine", "sauna"]
        XCTAssertEqual(JournalOrder.byUse(ids, uses: ["alcohol": 9, "q:Took creatine": 12, "sauna": 1]),
                       ["q:Took creatine", "alcohol", "sauna", "mood", "stress"])
        XCTAssertEqual(JournalOrder.byUse(ids, uses: [:]), ids)
        XCTAssertEqual(JournalOrder.byUse([], uses: ["alcohol": 1]), [])
    }
}
