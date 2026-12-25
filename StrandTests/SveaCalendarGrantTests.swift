import XCTest
@testable import NOOP_Staging

/// Svea's calendar (7 Dec 2026): offered only with its own grant, and that grant never gates other tools.
final class SveaCalendarGrantTests: XCTestCase {
    func testCalendarToolsNeedTheCalendarGrant() {
        let personal = SveaDataGrants.personalDefault
        XCTAssertFalse(SveaDataGrantPolicy.mayOffer(.calendar, grants: personal))
        XCTAssertFalse(SveaDataGrantPolicy.mayOffer(.addCalendarBlock, grants: personal))
        let withCalendar = SveaDataGrants(allowed: personal.allowed.union([.calendar]))
        XCTAssertTrue(SveaDataGrantPolicy.mayOffer(.calendar, grants: withCalendar))
        XCTAssertTrue(SveaDataGrantPolicy.mayOffer(.addCalendarBlock, grants: withCalendar))
    }

    func testTheCalendarGrantGatesNoOtherTool() {
        for tool in CoachTool.allCases where tool != .calendar && tool != .addCalendarBlock {
            let required = SveaDataGrantPolicy.fixedRequirements(for: tool) ?? []
            XCTAssertFalse(required.contains(.calendar), "\(tool.rawValue) must not need the calendar")
        }
    }

    func testAddingABlockWaitsForATap() {
        XCTAssertTrue(CoachPendingWrite.tools.contains(CoachTool.addCalendarBlock.rawValue))
        let summary = CoachPendingWrite.summary(tool: CoachTool.addCalendarBlock.rawValue,
                                                input: ["title": "Recovery walk", "start": "2026-12-08 15:00", "minutes": 30])
        XCTAssertTrue(summary.hasPrefix("Recovery walk"))
        XCTAssertTrue(summary.hasSuffix("30 min"))
    }

    func testStartTimesParseAsLocalTime() {
        let date = SveaCalendar.parse("2026-12-08 15:00")
        XCTAssertNotNil(date)
        XCTAssertEqual(date.map { Calendar.current.component(.hour, from: $0) }, 15)
        XCTAssertNil(SveaCalendar.parse("tomorrow 3pm"))
    }
}
