import XCTest
import WhoopStore
@testable import NOOP_Staging

/// HRV and resting heart rate open one sheet from everywhere.
final class NoopMetricSheetMergeTests: XCTestCase {

    func testTrendsHRVOpensTheVitalsSheet() {
        let r = NoopMetricSheetRequest(metricID: "my-whoop:hrv", group: "marker")
        XCTAssertEqual(r.metrics.map(\.id), ["hrv"])
        XCTAssertEqual(r.selectedID, "hrv")
    }

    func testPeersKeepOrderAndMergeSources() {
        let r = NoopMetricSheetRequest(metricID: "my-whoop:rhr", group: "marker",
                                       peers: ["my-whoop:recovery", "my-whoop:hrv", "my-whoop:rhr", "xiaomi-band:rhr"])
        XCTAssertEqual(r.metrics.map(\.id), ["recovery", "hrv", "rhr"])
        XCTAssertEqual(r.selectedID, "rhr")
    }

    func testStrapMeasuresOpenTheirOwnSheet() {
        XCTAssertEqual(NoopMetricSheetRequest(metricID: "my-whoop:spo2", group: "marker").selectedID, "spo2")
        XCTAssertEqual(NoopMetricSheetRequest(metricID: "my-whoop:recovery", group: "marker").selectedID, "recovery")
        let sleep = NoopMetricSheetRequest(metricID: "my-whoop:sleep_deep_min", group: "marker",
                                           peers: ["my-whoop:sleep_consistency", "my-whoop:sleep_total_min", "my-whoop:sleep_deep_min"])
        XCTAssertEqual(sleep.metrics.map(\.id), ["my-whoop:sleep_consistency", "asleep", "deep"])
        XCTAssertEqual(sleep.selectedID, "deep")
    }

    func testSkinTempIsOneSheetAndFollowsTheLatestNight() {
        XCTAssertEqual(NoopMetricSheetRequest(metricID: "my-whoop:skin_temp", group: "marker").selectedID, "temp")
        func day(_ d: String, abs: Double?, dev: Double?) -> DailyMetric {
            DailyMetric(day: d, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                        disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil, strain: nil, exerciseCount: nil,
                        skinTempDevC: dev, skinTempC: abs)
        }
        XCTAssertTrue(NoopMetric.skinLeadsAbsolute([day("2026-11-01", abs: nil, dev: 0.2), day("2026-11-02", abs: 34.1, dev: 0.3)]))
        XCTAssertFalse(NoopMetric.skinLeadsAbsolute([day("2026-11-01", abs: 34.0, dev: nil), day("2026-11-02", abs: nil, dev: 0.3)]))
        XCTAssertFalse(NoopMetric.skinLeadsAbsolute([]))
    }

    func testOtherMeasuresAndGroupsAreUnchanged() {
        // A marker no other device shares keeps its own sheet.
        XCTAssertEqual(NoopMetricSheetRequest(metricID: "xiaomi-band:vitality", group: "marker").selectedID, "xiaomi-band:vitality")
        XCTAssertEqual(NoopMetricSheetRequest(metricID: "hrv").selectedID, "hrv")
        XCTAssertEqual(NoopMetricSheetRequest(metricID: "asleep", group: "sleep").selectedID, "asleep")
    }

    @MainActor func testAllSignalsAndItsSheetLandOnTrends() {
        XCTAssertTrue(NoopNavigation.retired(.instrumentIndex))
        XCTAssertTrue(NoopNavigation.retired(.instrumentMetric))
        XCTAssertEqual(NoopNavigation.landing(.instrumentIndex), .trends)
        XCTAssertEqual(NoopNavigation.landing(.instrumentMetric), .trends)
        // Compare stays, opened from Trends.
        XCTAssertFalse(NoopNavigation.retired(.instrumentCompare))
    }

    @MainActor func testGoogleHealthLandsOnTheFitbitPage() {
        // One place for a Fitbit (12 Dec 2026): the Google sign-in lives on Devices › Fitbit.
        XCTAssertEqual(NoopNavigation.landing(.googleHealth), .fitbit)
        XCTAssertEqual(NoopNavigation.landing(.fitbit), .fitbit)
    }

    @MainActor func testWhatAuraRecordsLandsOnYourData() {
        // What Aura records left Your data (12 Dec 2026); its old route, and an import's Done, open Your data.
        XCTAssertEqual(NoopNavigation.landing(.data), .settingsData)
    }

    @MainActor func testMarkerTilesOpenTheirOneSheet() {
        XCTAssertEqual(NoopTodayTileView.markerSheet(.weight)?.metricID, "apple-health:weight")
        XCTAssertEqual(NoopTodayTileView.markerSheet(.debt)?.metricID, "my-whoop:sleep_debt_min")
        XCTAssertEqual(NoopTodayTileView.markerSheet(.steps)?.metricID, "my-whoop:steps")
        XCTAssertNil(NoopTodayTileView.markerSheet(.heart))
    }

    func testOtherDevicesOpenTheOneSheet() {
        XCTAssertEqual(NoopMetricSheetRequest(metricID: "xiaomi-band:spo2", group: "marker").selectedID, "spo2")
        XCTAssertEqual(NoopMetricSheetRequest(metricID: "xiaomi-band:sleep_deep_min", group: "marker").selectedID, "deep")
        XCTAssertEqual(NoopMetricSheetRequest(metricID: "apple-health:steps", group: "marker").selectedID, "my-whoop:steps")
        XCTAssertEqual(NoopMetricSheetRequest(metricID: "xiaomi-band:avg_hr", group: "marker").selectedID, "my-whoop:avg_hr")
        let list = NoopMetricSheetRequest(metricID: "apple-health:steps", group: "marker",
                                          peers: ["my-whoop:steps", "apple-health:steps", "xiaomi-band:steps"])
        // Counted steps from every device are one chip; the WHOOP 4.0 estimate is the other.
        XCTAssertEqual(list.metrics.map(\.id), ["my-whoop:steps", "my-whoop:steps_est"])
    }

    func testSourcesThatMeasureDifferentThingsShareOneSheetAsChips() {
        let vo2 = NoopMetricSheetRequest(metricID: "my-whoop:vo2max_est", group: "marker")
        XCTAssertEqual(vo2.metrics.map(\.id), ["apple-health:vo2max", "my-whoop:vo2max_est"])
        XCTAssertEqual(vo2.selectedID, "my-whoop:vo2max_est")
        let energy = NoopMetricSheetRequest(metricID: "xiaomi-band:energy_kcal", group: "marker")
        XCTAssertNotNil(energy.metrics.first { $0.id == "apple-health:active_kcal" } ?? nil)
        let stress = NoopMetricSheetRequest(metricID: "xiaomi-band:stress", group: "marker")
        XCTAssertEqual(stress.metrics.prefix(NoopMetric.stress.count).map(\.id), NoopMetric.stress.map(\.id))
        XCTAssertEqual(stress.metrics.last?.short, "Mi Band")
        // The Stress page's own sheet carries the imported scores as chips too.
        XCTAssertEqual(NoopMetricSheetRequest(metricID: NoopMetric.stress[0].id, group: "stress").metrics.count,
                       NoopMetric.stress.count + 2)
        // Estimated steps open the one Steps sheet, on their own chip.
        let estimate = NoopMetricSheetRequest(metricID: "my-whoop:steps_est", group: "marker")
        XCTAssertEqual(estimate.metrics.map(\.id), ["my-whoop:steps", "my-whoop:steps_est"])
        XCTAssertEqual(estimate.selectedID, "my-whoop:steps_est")
    }
}
