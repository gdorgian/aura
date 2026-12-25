import WhoopStore
import XCTest
@testable import NOOP_Staging

final class FindingLogTests: XCTestCase {
    /// What counts as something Aura found, and what is only news of the day.
    func testWhichInboxRowsAreKept() {
        XCTAssertEqual(FindingLog.kind(alertKey: "illness:2026-12-17", deepLink: nil), "illness")
        XCTAssertEqual(FindingLog.kind(alertKey: "best:2026-12-17", deepLink: nil), "best")
        XCTAssertEqual(FindingLog.kind(alertKey: nil, deepLink: "proactive:bodyConcern"), "bodyConcern")
        XCTAssertNil(FindingLog.kind(alertKey: "battery-low:2026-12-17", deepLink: "devices"))
        XCTAssertNil(FindingLog.kind(alertKey: "progress:medal", deepLink: nil))
        XCTAssertNil(FindingLog.kind(alertKey: nil, deepLink: "proactive:goalDeadline:\(UUID().uuidString)"))
        XCTAssertNil(FindingLog.kind(alertKey: nil, deepLink: "trends"))
        XCTAssertNil(FindingLog.kind(alertKey: nil, deepLink: nil))
    }

    @MainActor func testPageGroupsByMonthNewestFirst() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let at = { (month: Int, day: Int) in
            Int(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!.timeIntervalSince1970)
        }
        let rows = [at(12, 20), at(12, 3), at(11, 28)].enumerated().map {
            FindingRow(id: "\($0.offset)", deviceId: "noop-log", at: $0.element, kind: "illness", title: "t", message: "m")
        }
        XCTAssertEqual(NoopFindingsPage.grouped(rows, calendar: calendar).map { $0.rows.map(\.id) }, [["0", "1"], ["2"]])
        XCTAssertTrue(NoopFindingsPage.grouped([]).isEmpty)
    }
}
