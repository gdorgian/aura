import XCTest
import WhoopStore
@testable import NOOP_Staging

/// One weight however many places measured it: the newest reading of each day counts and names its source.
final class NoopBodySeriesTests: XCTestCase {
    private func ts(_ day: String, hour: Int) -> Int {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd HH"
        return Int(f.date(from: "\(day) \(hour)")!.timeIntervalSince1970)
    }

    func testNewestReadingOfTheDayWinsAndNamesItsSource() {
        let morning = ts("2026-11-10", hour: 8), evening = ts("2026-11-10", hour: 20)
        let rows = [
            BodyMeasurementRow(id: "body-weight-\(morning)", deviceId: "s", ts: morning, kind: .weight, value: 80.2,
                               note: #"{"source":"S400"}"#),
            BodyMeasurementRow(id: "body-weight-\(evening)", deviceId: "s", ts: evening, kind: .weight, value: 81.0),
            BodyMeasurementRow(id: "health-weight-2026-11-11", deviceId: "apple-health", ts: ts("2026-11-11", hour: 12),
                               kind: .weight, value: 79.9),
            BodyMeasurementRow(id: "hevy-2026-11-12-weight", deviceId: "s", ts: ts("2026-11-12", hour: 9), kind: .weight, value: 79.5),
        ]
        let out = NoopBodySeries.daily(.weight, rows: rows)
        XCTAssertEqual(out.map(\.day), ["2026-11-10", "2026-11-11", "2026-11-12"])
        XCTAssertEqual(out.map(\.value), [81.0, 79.9, 79.5])
        XCTAssertEqual(out.map(\.source), ["Logged", "Apple Health", "Hevy"])
    }

    func testScaleBodyFatTakesItsWeighInSource() {
        let t = ts("2026-11-10", hour: 8)
        let rows = [
            BodyMeasurementRow(id: "body-weight-\(t)", deviceId: "s", ts: t, kind: .weight, value: 80, note: #"{"source":"S400"}"#),
            BodyMeasurementRow(id: "body-bodyFat-\(t)", deviceId: "s", ts: t, kind: .bodyFat, value: 18.4),
        ]
        XCTAssertEqual(NoopBodySeries.daily(.bodyFat, rows: rows), [.init(day: "2026-11-10", value: 18.4, source: "Scale")])
    }

    func testScalePinsReadAsTheOneMeasure() {
        XCTAssertEqual(NoopMarkers.decode("smart-scale:scale_weight,apple-health:weight,my-whoop:hrv"),
                       ["apple-health:weight", "my-whoop:hrv"])
    }

    func testBMIFollowsTheOneWeightAndItsSource() {
        let weights = [NoopBodySeries.Reading(day: "2026-11-10", value: 80, source: "Scale")]
        let out = NoopBodySeries.bmi(weights: weights, heightCm: 180, health: ["2026-11-09": 24.0])
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].value, 80 / (1.8 * 1.8), accuracy: 0.001)
        XCTAssertEqual(out[0].source, "Scale")
        // No height on the profile: Apple Health's own BMI.
        XCTAssertEqual(NoopBodySeries.bmi(weights: weights, heightCm: nil, health: ["2026-11-09": 24.0]),
                       [.init(day: "2026-11-09", value: 24.0, source: "Apple Health")])
    }

    func testLeanMassTakesTheScaleOnADayItMeasured() {
        let out = NoopBodySeries.preferring(scale: ["2026-11-10": 64.1], health: ["2026-11-10": 63.0, "2026-11-09": 62.8])
        XCTAssertEqual(out, [.init(day: "2026-11-09", value: 62.8, source: "Apple Health"),
                             .init(day: "2026-11-10", value: 64.1, source: "Scale")])
    }
}
