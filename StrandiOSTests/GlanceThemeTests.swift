import SwiftUI
import XCTest
@testable import NOOP_Staging

/// Glance as a whole theme: the choices it adds to the kit, its rows that open in place, and the Timeline's pill.
@MainActor
final class GlanceThemeTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)
    private let now = Date(timeIntervalSince1970: 1_798_200_000)

    /// A reading for each day counted back from today; nil leaves the day out.
    private func week(_ back: [Int: Double]) -> NoopKitWeek {
        let points = back.sorted { $0.key > $1.key }
            .map { NoopMetricPoint(date: calendar.date(byAdding: .day, value: -$0.key, to: now)!, value: $0.value) }
        return NoopKitWeek(points, now: now, calendar: calendar)
    }

    // MARK: The recipe

    func testARecipeThatSaysNothingKeepsAurasDrawing() {
        let style = NoopThemeRecipe.Style()
        XCTAssertEqual(style.marks, .solid)
        XCTAssertEqual(style.controls, .glass)
        XCTAssertEqual(style.words, .labels)
        XCTAssertEqual(style.rows, .sheet)
        XCTAssertNil(style.line)
        XCTAssertNil(style.pill)
    }

    func testGlanceKeepsItsStoredIDAndItsHeaders() {
        XCTAssertEqual(NoopHeroFamily(rawValue: "glance"), .glance)
        XCTAssertEqual(NoopHeroFamily.glance.rawValue, "glance")
        XCTAssertEqual(NoopHeroFamily.glance.recipe, .glance)
        XCTAssertEqual(NoopTheme.all.filter { $0.family == .glance }.map(\.header), ["rings-glance"])
        // Its tab is a dark inset; the other theme with names under the icons keeps its raised pill.
        XCTAssertEqual(NoopThemeRecipe.glance.tab, .inset)
        XCTAssertEqual(NoopThemeRecipe.clay.tab, .named)
        // Its recipe draws the cards and is not a second theme in the picker.
        XCTAssertFalse(NoopThemeRecipe.all.contains { $0.id == "glance" })
    }

    // MARK: A row's week

    func testAnEmptyWeekHasNoAverageAndSevenDays() {
        let week = week([:])
        XCTAssertEqual(week.days.count, 7)
        XCTAssertNil(week.average)
        XCTAssertNil(week.change)
        XCTAssertEqual(week.parts, [Double?](repeating: nil, count: 7))
        XCTAssertEqual(week.scale(), 0...1)
    }

    func testOneReadingIsTheAverageWithNothingToCompare() {
        let week = week([0: 60])
        XCTAssertEqual(week.average, 60)
        XCTAssertNil(week.change)
        XCTAssertEqual(week.parts.compactMap { $0 }.count, 1)
        XCTAssertNotNil(week.parts.last ?? nil)
        XCTAssertTrue(week.scale().contains(60))
    }

    func testAFullWeekIsComparedWithTheOneBefore() {
        let week = week(Dictionary(uniqueKeysWithValues: (0..<14).map { ($0, $0 < 7 ? 70.0 : 60.0) }))
        XCTAssertEqual(week.average ?? 0, 70, accuracy: 0.001)
        XCTAssertEqual(week.change ?? 0, 10, accuracy: 0.001)
        XCTAssertEqual(week.days.last.map { calendar.isDate($0.date, inSameDayAs: now) }, true)
    }

    func testTheChartHoldsEveryDayAndAScoreKeepsItsWholeScale() {
        for values in [[2140.0, 2500, 1900], [34.1, 34.3, 33.9], [0, 12, 48], [-0.4, 0.2, 0.1], [0, 0, 0]] {
            let week = week(Dictionary(uniqueKeysWithValues: values.enumerated().map { ($0.offset, $0.element) })), scale = week.scale()
            for value in values { XCTAssertTrue(scale.contains(value), "\(value) in \(scale)") }
        }
        XCTAssertEqual(week([0: 63]).scale(limit: 100), 0...100)
    }

    func testOneRowAtMostIsOpen() {
        XCTAssertEqual(NoopKitMeasures.tapped("hrv", opened: nil), "hrv")
        XCTAssertEqual(NoopKitMeasures.tapped("rhr", opened: "hrv"), "rhr")
        XCTAssertNil(NoopKitMeasures.tapped("hrv", opened: "hrv"))
    }

    // MARK: The pill

    private func span(_ kind: LogTimeline.Span.Kind, minutes: Int, strain: Double? = nil) -> LogTimeline.Span {
        LogTimeline.Span(id: "s", kind: kind, title: "", symbol: "moon", start: 0, end: minutes * 60, strain: strain)
    }

    func testThePillSaysAWorkoutsStoredStrainOnTheWearersScale() {
        XCTAssertEqual(NoopTimelinePill.Value.of(span(.workout, minutes: 48, strain: 50), scale: .hundred),
                       .init(figure: UnitFormatter.effortDisplay(50, scale: .hundred), unit: "Strain"))
        XCTAssertEqual(NoopTimelinePill.Value.of(span(.workout, minutes: 48, strain: 50), scale: .whoop),
                       .init(figure: UnitFormatter.effortDisplay(50, scale: .whoop), unit: "Strain"))
        XCTAssertNil(NoopTimelinePill.Value.of(span(.workout, minutes: 48), scale: .whoop))
    }

    func testThePillSaysANapsMinutesAndNothingOfANight() {
        XCTAssertEqual(NoopTimelinePill.Value.of(span(.sleep, minutes: 25), scale: .whoop), .init(figure: "25", unit: "min"))
        XCTAssertNil(NoopTimelinePill.Value.of(span(.sleep, minutes: 440), scale: .whoop))
    }

    // MARK: Columns along a time

    func testColumnsBridgeAShortGapAndLeaveALongOneEmpty() {
        let start = now, points = [0.0, 300, 600, 3000, 3300].map { (time: start.addingTimeInterval($0), value: 60.0) }
        let bars = NoopKitDotColumns.bars(points, from: start, to: start.addingTimeInterval(3600), count: 36, gap: 900, scale: 40...140) { _ in .white }
        XCTAssertEqual(bars.count, 36)
        for i in 0...6 { XCTAssertEqual(bars[i].part ?? -1, 0.2, accuracy: 0.001, "\(i)") }
        XCTAssertNil(bars[15].part)
        XCTAssertNil(bars[35].part)
        XCTAssertTrue(NoopKitDotColumns.bars([], from: start, to: start.addingTimeInterval(3600), count: 4, gap: 900, scale: 40...140) { _ in .white }
            .allSatisfy { $0.part == nil })
    }
}
