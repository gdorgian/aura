import XCTest
@testable import StrandTraining

final class SetTrendTests: XCTestCase {
    private func load(_ kg: Double?, _ reps: Int?) -> LiftLoad { LiftLoad(weightKg: kg, reps: reps) }

    func testOneNumberMovedDecides() {
        XCTAssertEqual(SetTrend.compare(load(80, 9), to: load(80, 8)), .up)
        XCTAssertEqual(SetTrend.compare(load(80, 7), to: load(80, 8)), .down)
        XCTAssertEqual(SetTrend.compare(load(82.5, 8), to: load(80, 8)), .up)
        XCTAssertEqual(SetTrend.compare(load(77.5, 8), to: load(80, 8)), .down)
        XCTAssertEqual(SetTrend.compare(load(80, 8), to: load(80, 8)), .same)
    }

    func testBothMovedTheSameWay() {
        XCTAssertEqual(SetTrend.compare(load(82.5, 9), to: load(80, 8)), .up)
        XCTAssertEqual(SetTrend.compare(load(77.5, 7), to: load(80, 8)), .down)
    }

    func testOppositeMovesAreSettledByTheEstimatedMax() {
        // 85 × 6 ≈ 102 against 80 × 8 ≈ 101.3: stronger.
        XCTAssertEqual(SetTrend.compare(load(85, 6), to: load(80, 8)), .up)
        // 90 × 3 = 99 against 80 × 8 ≈ 101.3: weaker.
        XCTAssertEqual(SetTrend.compare(load(90, 3), to: load(80, 8)), .down)
        // 75 × 10 = 100 against 80 × 8 ≈ 101.3: weaker; 60 × 15 = 90 against 50 × 24 = 90: equal.
        XCTAssertEqual(SetTrend.compare(load(75, 10), to: load(80, 8)), .down)
        XCTAssertEqual(SetTrend.compare(load(60, 15), to: load(50, 24)), .same)
    }

    func testBodyweightComparesReps() {
        XCTAssertEqual(SetTrend.compare(load(nil, 12), to: load(nil, 10)), .up)
        XCTAssertEqual(SetTrend.compare(load(0, 10), to: load(nil, 10)), .same)
        XCTAssertEqual(SetTrend.compare(load(nil, 8), to: load(0, 10)), .down)
    }

    func testNoRepsNoArrow() {
        XCTAssertNil(SetTrend.compare(load(80, nil), to: load(80, 8)))
        XCTAssertNil(SetTrend.compare(load(80, 8), to: load(80, 0)))
    }

    func testWarmupsDoNotShiftThePairs() {
        let last: [SetTrend.Entry] = [
            .init(load: load(40, 10), isWarmup: true),
            .init(load: load(60, 5), isWarmup: true),
            .init(load: load(80, 8)),
            .init(load: load(80, 8)),
        ]
        let now: [SetTrend.Entry] = [
            .init(load: load(80, 9)),
            .init(load: load(80, 7)),
            .init(load: load(80, 8)),
        ]
        XCTAssertEqual(SetTrend.trends(now: now, last: last), [.up, .down, nil])
        let warmedToday = [SetTrend.Entry(load: load(50, 8), isWarmup: true)] + now
        XCTAssertEqual(SetTrend.trends(now: warmedToday, last: last), [nil, .up, .down, nil])
    }

    func testDropSetsAreLeftOutOnBothSides() {
        let last: [SetTrend.Entry] = [
            .init(load: load(80, 8)),
            .init(load: load(60, 10), isDrop: true),
            .init(load: load(80, 7)),
        ]
        let now: [SetTrend.Entry] = [
            .init(load: load(80, 8)),
            .init(load: load(80, 8)),
            .init(load: load(50, 12), isDrop: true),
        ]
        XCTAssertEqual(SetTrend.trends(now: now, last: last), [.same, .up, nil])
    }

    func testAFirstTimeHasNoArrows() {
        XCTAssertEqual(SetTrend.trends(now: [.init(load: load(80, 8))], last: []), [nil])
    }
}
