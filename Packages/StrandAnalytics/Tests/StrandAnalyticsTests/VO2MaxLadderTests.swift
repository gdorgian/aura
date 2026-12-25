import XCTest
@testable import StrandAnalytics

/// The rungs sit on the published FRIEND percentiles, and the gap to the next one is exact.
final class VO2MaxLadderTests: XCTestCase {
    typealias L = VO2MaxLadder

    func testDecadesClampAtTheTableEnds() {
        XCTAssertEqual(L.decade(age: 17, sex: .male).ages, 20...29)
        XCTAssertEqual(L.decade(age: 35, sex: .female).ages, 30...39)
        XCTAssertEqual(L.decade(age: 86, sex: .male).ages, 70...79)
        XCTAssertFalse(L.covers(age: 17))
        XCTAssertTrue(L.covers(age: 79))
        XCTAssertFalse(L.covers(age: 80))
    }

    func testTheMedianMatchesTheBodyAgeNorm() {
        // The 50th percentile is the rung "Trained" starts at, and the same value VitalityEngine uses for 25 and 35.
        XCTAssertEqual(L.decade(age: 25, sex: .male).edges[2], VitalityEngine.vo2maxNorm(forAge: 25, sex: "male"))
        XCTAssertEqual(L.decade(age: 35, sex: .male).edges[2], VitalityEngine.vo2maxNorm(forAge: 35, sex: "male"))
        XCTAssertEqual(L.decade(age: 25, sex: .female).edges[2], VitalityEngine.vo2maxNorm(forAge: 25, sex: "female"))
    }

    func testPlacesAndGaps() {
        let thirties = L.decade(age: 34, sex: .male)
        let low = L.place(25, in: thirties)
        XCTAssertEqual(low.rung, .starting)
        XCTAssertEqual(low.next?.rung, .building)
        XCTAssertEqual(low.next?.gap ?? 0, 5.2, accuracy: 1e-9)

        let median = L.place(42.4, in: thirties)
        XCTAssertEqual(median.rung, .trained)
        XCTAssertEqual(median.next?.rung, .wellTrained)
        XCTAssertEqual(median.next?.gap ?? 0, 6.8, accuracy: 1e-9)

        let top = L.place(70, in: thirties)
        XCTAssertEqual(top.rung, .elite)
        XCTAssertNil(top.next)
    }

    func testUnstatedSexTakesTheMidpoint() {
        let d = L.decade(age: 45, sex: .unstated)
        XCTAssertEqual(d.edges[2], 32.25, accuracy: 0.051)  // (37.8 + 26.7) / 2, to one decimal
        XCTAssertEqual(L.floors(d).count, L.Rung.allCases.count)
    }

    func testEdgesRiseInEveryDecade() {
        for table in [L.men, L.women] {
            for d in table { XCTAssertEqual(d.edges, d.edges.sorted(), "\(d.ages)") }
        }
    }

    func testYoungEstimate() {
        XCTAssertEqual(L.weeksToSettle(weeklyEstimates: 0), 4)
        XCTAssertEqual(L.weeksToSettle(weeklyEstimates: 3), 1)
        XCTAssertNil(L.weeksToSettle(weeklyEstimates: 4))
    }
}
