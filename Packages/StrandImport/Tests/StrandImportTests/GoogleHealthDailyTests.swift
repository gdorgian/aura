import XCTest
@testable import StrandImport

final class GoogleHealthDailyTests: XCTestCase {
    func testTheListURLCarriesAnEncodedDateFilter() {
        let url = GoogleHealthDaily.listURL(.heartRateVariability, fromDay: "2026-08-01", pageToken: "a+b")
        XCTAssertEqual(url.absoluteString,
                       "https://health.googleapis.com/v4/users/me/dataTypes/daily-heart-rate-variability/dataPoints"
                       + "?filter=daily_heart_rate_variability.date%20%3E%3D%20%222026-08-01%22&pageSize=1000&pageToken=a%2Bb")
    }

    func testFoldsHRVRestingHeartRateAndSkinTemperatureIntoDays() throws {
        var days: [String: GoogleHealthDay] = [:]
        let hrv = """
        {"dataPoints":[{"name":"x","dailyHeartRateVariability":{"date":{"year":2026,"month":11,"day":24},
          "averageHeartRateVariabilityMilliseconds":38.5,"deepSleepRootMeanSquareOfSuccessiveDifferencesMilliseconds":41}}],
         "nextPageToken":"next"}
        """
        XCTAssertEqual(try GoogleHealthDaily.fold(Data(hrv.utf8), kind: .heartRateVariability, into: &days), "next")
        let rhr = """
        {"dataPoints":[{"dailyRestingHeartRate":{"date":{"year":2026,"month":11,"day":24},"beatsPerMinute":"70"}},
                       {"dailyRestingHeartRate":{"date":{"year":2026,"month":11,"day":23},"beatsPerMinute":"0"}}]}
        """
        XCTAssertNil(try GoogleHealthDaily.fold(Data(rhr.utf8), kind: .restingHeartRate, into: &days))
        let skin = """
        {"dataPoints":[{"dailySleepTemperatureDerivations":{"date":{"year":2026,"month":11,"day":24},
          "nightlyTemperatureCelsius":33.4,"baselineTemperatureCelsius":33.1}}],"nextPageToken":""}
        """
        XCTAssertNil(try GoogleHealthDaily.fold(Data(skin.utf8), kind: .skinTemperature, into: &days))

        let day = try XCTUnwrap(days["2026-11-24"])
        XCTAssertEqual(day.hrvMs, 38.5)
        XCTAssertEqual(day.restingHr, 70)
        XCTAssertEqual(day.nightlySkinC, 33.4)
        XCTAssertEqual(try XCTUnwrap(day.skinDeviationC), 0.3, accuracy: 0.0001)
        XCTAssertNil(days["2026-11-23"]?.restingHr, "a zero is no reading")
    }

    func testAPointWithoutADateOrValueIsSkipped() throws {
        var days: [String: GoogleHealthDay] = [:]
        let page = """
        {"dataPoints":[{"dailyHeartRateVariability":{"averageHeartRateVariabilityMilliseconds":30}},
                       {"steps":{}}]}
        """
        _ = try GoogleHealthDaily.fold(Data(page.utf8), kind: .heartRateVariability, into: &days)
        XCTAssertTrue(days.isEmpty)
        XCTAssertThrowsError(try GoogleHealthDaily.fold(Data("[]".utf8), kind: .heartRateVariability, into: &days))
    }

    func testVO2MaxReadsAsGoogleGivesItAndAnImpossibleOneIsNone() throws {
        let page = """
        {"dataPoints":[{"dailyVo2Max":{"date":{"year":2026,"month":12,"day":1},"vo2Max":47.3,"cardioFitnessLevel":"GOOD"}},
                       {"dailyVo2Max":{"date":{"year":2026,"month":12,"day":2},"vo2Max":0}},
                       {"dailyVo2Max":{"date":{"year":2026,"month":12,"day":3},"vo2Max":101}},
                       {"dailyVo2Max":{"date":{"year":2026,"month":12,"day":4}}}]}
        """
        var days: [String: GoogleHealthDay] = [:]
        XCTAssertNil(try GoogleHealthDaily.fold(Data(page.utf8), kind: .vo2Max, into: &days))
        XCTAssertEqual(days["2026-12-01"]?.vo2max, 47.3)
        for day in ["2026-12-02", "2026-12-03", "2026-12-04"] { XCTAssertNil(days[day]?.vo2max, day) }
        XCTAssertTrue(GoogleHealthDaily.listURL(.vo2Max, fromDay: "2026-12-01").absoluteString
            .contains("/daily-vo2-max/dataPoints?filter=daily_vo2_max.date%20%3E%3D%20%222026-12-01%22"))
        XCTAssertFalse(GoogleHealthDaily.Kind.nightly.contains(.vo2Max), "a refusal of it must not cost the night")
        XCTAssertEqual(GoogleHealthDaily.Kind.nightly.count, 5)
    }
}
