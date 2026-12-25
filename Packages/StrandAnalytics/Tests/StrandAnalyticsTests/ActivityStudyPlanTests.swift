import XCTest
@testable import StrandAnalytics

final class ActivityStudyPlanTests: XCTestCase {
    private typealias Plan = ActivityStudyPlan
    private let week = ActivityStudyPlan.Span(from: 1_000_000, to: 1_000_000 + 7 * 86_400)

    func testWindowAddsThirtyMinutesEachSide() {
        XCTAssertEqual(Plan.window(start: 10_000, end: 13_600),
                       Plan.Span(from: 8_200, to: 15_400))
    }

    func testWindowRejectsImpossibleTimes() {
        XCTAssertNil(Plan.window(start: 10_000, end: 10_000))
        XCTAssertNil(Plan.window(start: 10_000, end: 9_000))
    }

    func testControlsAreRepeatableForOneStudy() {
        let seed = Plan.seed(from: "study-a")
        XCTAssertEqual(Plan.controlWindows(study: week, excluded: [], seed: seed),
                       Plan.controlWindows(study: week, excluded: [], seed: seed))
        XCTAssertNotEqual(Plan.controlWindows(study: week, excluded: [], seed: seed),
                          Plan.controlWindows(study: week, excluded: [], seed: Plan.seed(from: "study-b")))
    }

    func testControlsStayInsideTheStudyAndAvoidEverythingExcluded() {
        let excluded = stride(from: week.from, to: week.to, by: 86_400).map {
            Plan.Span(from: $0, to: $0 + 8 * 3_600)
        }
        let controls = Plan.controlWindows(study: week, excluded: excluded, seed: 42)
        XCTAssertEqual(controls.count, Plan.controlCount)
        for (index, control) in controls.enumerated() {
            XCTAssertGreaterThanOrEqual(control.from, week.from)
            XCTAssertLessThanOrEqual(control.to, week.to)
            XCTAssertEqual(control.to - control.from, Plan.controlSeconds)
            XCTAssertFalse(excluded.contains { $0.from <= control.to && control.from <= $0.to })
            if index > 0 { XCTAssertLessThan(controls[index - 1].to, control.from) }
        }
    }

    func testControlsReturnFewerRatherThanOverlapWhenThereIsNoRoom() {
        let short = Plan.Span(from: 0, to: 2 * 3_600)
        XCTAssertLessThanOrEqual(Plan.controlWindows(study: short, excluded: [], seed: 7).count, 1)
        XCTAssertEqual(Plan.controlWindows(study: short, excluded: [short], seed: 7), [])
        XCTAssertEqual(Plan.controlWindows(study: Plan.Span(from: 0, to: 60), excluded: [], seed: 7), [])
    }

    func testSeedIsStableAcrossRuns() {
        XCTAssertEqual(Plan.seed(from: "a"), 0xaf63dc4c8601ec8c)
    }
}
