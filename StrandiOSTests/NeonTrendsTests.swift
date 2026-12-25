import XCTest
@testable import NOOP_Staging

/// What Neon draws on Trends, Vitals and Heart.
@MainActor
final class NeonTrendsTests: XCTestCase {
    /// `of(measure:)` calls everything it does not know a workout, so a marker of another kind has to be caught first.
    func testMarkersGetTheirOwnDrawing() {
        let training: Set<String> = ["strain", "lean_mass", "scale_fat_free", "scale_muscle", "scale_skeletal", "strength_min", "intensity_min"]
        for d in MetricCatalog.all where NeonTopic.of(marker: d.key, category: d.category) == .workout {
            XCTAssertTrue(training.contains(d.key), d.id)
        }
        XCTAssertEqual(NeonTopic.of(marker: "weight", category: "Health"), .weight)
        XCTAssertEqual(NeonTopic.of(marker: "vo2max_est", category: "Heart"), .breathing)
        XCTAssertEqual(NeonTopic.of(marker: "protein_g", category: "Nutrition"), .food)
        XCTAssertEqual(NeonTopic.of(marker: "hrv", category: "Charge"), .hrv)
    }

    func testTheFiveSignalsHaveFiveDrawings() {
        XCTAssertEqual(NoopVital.designOrder.map(NeonTopic.of(vital:)), [.heart, .hrv, .breathing, .vitals, .temperature])
    }

    /// Half the ring is the wearer's own age, ten years either way fill or empty it, and a waiting age has no arc.
    func testBodyAgeRing() {
        XCTAssertEqual(NeonRing.bodyAge(40, own: 40).fill, 0.5)
        XCTAssertEqual(NeonRing.bodyAge(35, own: 40).fill, 0.25)
        XCTAssertEqual(NeonRing.bodyAge(60, own: 40).fill, 1)
        XCTAssertEqual(NeonRing.bodyAge(20, own: 40).fill, 0.02)
        XCTAssertNil(NeonRing.bodyAge(nil, own: 40).fill)
        XCTAssertEqual(NeonRing.bodyAge(35, own: 40).hues, NeonRing.bodyAge(45, own: 40).hues)
    }
}
