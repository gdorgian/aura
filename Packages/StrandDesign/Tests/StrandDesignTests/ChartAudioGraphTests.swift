import XCTest
@testable import StrandDesign

/// The audio graph's axis maths, which is the part that can be silently wrong: an `AXChartDescriptor`
/// with a zero-width axis or out-of-order points still builds, still shows up in VoiceOver's rotor,
/// and simply plays nonsense — there is no crash and no warning to notice it by. These pin the two
/// invariants `AudioGraphPlan.series` exists to guarantee.
final class ChartAudioGraphTests: XCTestCase {

    private func point(_ x: Double, _ y: Double) -> AudioGraphPoint {
        AudioGraphPoint(x: x, y: y, label: "\(x)")
    }

    // MARK: Axis spans

    func testSpanCoversEveryValue() {
        let range = AudioGraphPlan.span([12, 4, 88, 30])
        XCTAssertEqual(range.lowerBound, 4)
        XCTAssertEqual(range.upperBound, 88)
    }

    func testFlatSeriesGetsAWidthRatherThanAZeroRange() {
        // A resting heart rate that held at 52 all week. min == max, and mapping a value into a
        // zero-width range is a divide-by-zero — every tone identical, or NaN.
        let range = AudioGraphPlan.span([52, 52, 52])
        XCTAssertLessThan(range.lowerBound, range.upperBound)
        XCTAssertTrue(range.contains(52))
    }

    func testFlatSeriesAtLargeMagnitudeGetsAProportionateWidth() {
        // A half-unit pad is invisible next to 1,000,000; the span scales with magnitude so the
        // padding is never lost to floating-point resolution.
        let range = AudioGraphPlan.span([1_000_000, 1_000_000])
        XCTAssertGreaterThan(range.upperBound - range.lowerBound, 1)
    }

    func testFlatSeriesAtZeroStillGetsAWidth() {
        // abs(0) * 0.01 is 0 — the floor is what saves this case.
        let range = AudioGraphPlan.span([0, 0])
        XCTAssertLessThan(range.lowerBound, range.upperBound)
    }

    func testEmptySeriesGetsAUsableRangeRatherThanCrashing() {
        let range = AudioGraphPlan.span([])
        XCTAssertLessThan(range.lowerBound, range.upperBound)
    }

    func testASingleReadingIsTreatedAsFlatNotAsEmpty() {
        let plan = AudioGraphPlan.series(title: "HRV", xLabel: "Date", yLabel: "HRV",
                                         points: [point(100, 42)])
        XCTAssertEqual(plan.points.count, 1)
        XCTAssertLessThan(plan.yRange.lowerBound, plan.yRange.upperBound)
        XCTAssertLessThan(plan.xRange.lowerBound, plan.xRange.upperBound)
    }

    // MARK: Ordering

    func testPointsAreSortedByX() {
        // VoiceOver steps the points in array order. An unsorted series scrubs back and forth in
        // time while announcing itself as a trend.
        let plan = AudioGraphPlan.series(title: "Charge", xLabel: "Date", yLabel: "Charge",
                                         points: [point(3, 30), point(1, 10), point(2, 20)])
        XCTAssertEqual(plan.points.map(\.x), [1, 2, 3])
        XCTAssertEqual(plan.points.map(\.y), [10, 20, 30])
    }

    func testAxisRangesFollowTheSortedData() {
        let plan = AudioGraphPlan.series(title: "Charge", xLabel: "Date", yLabel: "Charge",
                                         points: [point(3, 30), point(1, 10), point(2, 20)])
        XCTAssertEqual(plan.xRange, 1...3)
        XCTAssertEqual(plan.yRange, 10...30)
    }

    func testLabelsTravelWithTheirPointThroughTheSort() {
        // A label attached to the wrong reading is worse than no label: it states a number
        // confidently and wrongly.
        let plan = AudioGraphPlan.series(
            title: "Charge", xLabel: "Date", yLabel: "Charge",
            points: [AudioGraphPoint(x: 2, y: 20, label: "second"),
                     AudioGraphPoint(x: 1, y: 10, label: "first")]
        )
        XCTAssertEqual(plan.points.map(\.label), ["first", "second"])
    }

    // MARK: Empty

    func testAnEmptySeriesProducesAnEmptyButValidPlan() {
        let plan = AudioGraphPlan.series(title: "Charge", xLabel: "Date", yLabel: "Charge", points: [])
        XCTAssertTrue(plan.points.isEmpty)
        XCTAssertLessThan(plan.xRange.lowerBound, plan.xRange.upperBound)
        XCTAssertLessThan(plan.yRange.lowerBound, plan.yRange.upperBound)
    }

    func testTrendIsJudgedAgainstTheSeriesOwnScatter() {
        XCTAssertNil(ChartTrend.of([1, 2, 3, 4, 5]))
        XCTAssertEqual(ChartTrend.of([50, 51, 52, 53, 54, 55, 56]), .rising)
        XCTAssertEqual(ChartTrend.of([60, 58, 57, 55, 54, 52]), .falling)
        XCTAssertEqual(ChartTrend.of([50, 54, 49, 53, 50, 54, 49, 53, 51]), .steady)
        XCTAssertEqual(ChartTrend.of([50, 50, 50, 50, 50, 50]), .steady)
        XCTAssertEqual(ChartTrend.of([50, 52, 51, 49, 50, 51, 52, 50, 56]), .steady, "one odd reading is not a trend")
        XCTAssertEqual(ChartTrend.of([.nan, 1, 2, 3, 4, 5, 6]), .rising)
    }

    /// The plan is made when the audio graph is opened, never when the chart is drawn, and an open one follows its data.
    func testPlanIsMadeOnlyWhenAsked() {
        var asked = 0, top = 2.0
        let bridge = PlanChartDescriptor {
            asked += 1
            return AudioGraphSpeech(plan: .series(title: "Pulse", xLabel: "Time", yLabel: "Pulse",
                                                  points: [.init(x: 0, y: 1, label: "a"), .init(x: 1, y: top, label: "b")]),
                                    summary: "Latest \(top)") { "\(Int($0)) bpm" }
        }
        XCTAssertEqual(asked, 0)
        let descriptor = bridge.makeChartDescriptor()
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(descriptor.summary, "Latest 2.0")
        XCTAssertEqual(descriptor.yAxis?.valueDescriptionProvider(1), "1 bpm")
        top = 9
        bridge.updateChartDescriptor(descriptor)
        XCTAssertEqual(descriptor.series.first?.dataPoints.count, 2)
        XCTAssertEqual(descriptor.yAxis?.range.upperBound, 9)
    }
}
