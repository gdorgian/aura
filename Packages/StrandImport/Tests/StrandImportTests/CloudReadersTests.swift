import XCTest
@testable import StrandImport

final class CloudReadersTests: XCTestCase {
    func testStravaActivitiesBecomeWorkouts() throws {
        let json = #"""
        [{"id": 1, "name": "Morning", "sport_type": "TrailRun", "start_date": "2026-11-28T06:30:00Z",
          "elapsed_time": 3600, "distance": 10250.5, "average_heartrate": 151.4, "max_heartrate": 178},
         {"id": 2, "sport_type": "Ride", "start_date": "bad", "elapsed_time": 60}]
        """#
        let workouts = try StravaReader.workouts(from: Data(json.utf8))
        XCTAssertEqual(workouts.count, 1, "an activity without a readable start is left out")
        XCTAssertEqual(workouts[0].sport, "Trail Run")
        XCTAssertEqual(workouts[0].end.timeIntervalSince(workouts[0].start), 3600)
        XCTAssertEqual(workouts[0].avgHr, 151)
        XCTAssertEqual(workouts[0].distanceM, 10250.5)
        XCTAssertEqual(StravaReader.result(workouts).brand, .strava)
    }

    func testWithingsWeightsSleepsAndActivityFoldIntoDays() throws {
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let meas = try WithingsReader.body(Data(#"""
        {"status": 0, "body": {"measuregrps": [
          {"date": 1795950000, "measures": [{"value": 8240, "type": 1, "unit": -2}, {"value": 18, "type": 6, "unit": 0}]},
          {"date": 1795940000, "measures": [{"value": 8300, "type": 1, "unit": -2}]}]}}
        """#.utf8))
        let weights = WithingsReader.weights(meas, calendar: utc)
        XCTAssertEqual(weights["2026-11-29"], 82.4, "the day's last weigh-in")

        let sleep = try WithingsReader.body(Data(#"""
        {"status": 0, "body": {"series": [{"startdate": 1795920000, "enddate": 1795947000,
          "data": {"deepsleepduration": 5400, "lightsleepduration": 14400, "remsleepduration": 5400,
                   "wakeupduration": 1800, "total_sleep_time": 25200, "sleep_efficiency": 0.93,
                   "hr_average": 58, "hr_min": 51, "sleep_score": 84}}]}}
        """#.utf8))
        let nights = WithingsReader.sleeps(sleep)
        XCTAssertEqual(nights.first?.totalSleepMin, 420)
        XCTAssertEqual(nights.first?.efficiencyPct ?? 0, 93, accuracy: 0.001)

        let act = try WithingsReader.body(Data(#"""
        {"status": 0, "body": {"activities": [{"date": "2026-11-29", "steps": 9120, "distance": 6800, "calories": 410}]}}
        """#.utf8))
        let result = WithingsReader.result(weights: weights, sleeps: nights, activity: WithingsReader.activity(act), calendar: utc)
        let day = try XCTUnwrap(result.days.first { $0.day == "2026-11-29" })
        XCTAssertEqual(day.steps, 9120)
        XCTAssertEqual(day.weightKg, 82.4)
        XCTAssertEqual(day.totalSleepMin, 420)
        XCTAssertEqual(day.restingHr, 51)
    }

    func testWithingsErrorStatusIsRefused() {
        XCTAssertThrowsError(try WithingsReader.body(Data(#"{"status": 401, "body": {}}"#.utf8)))
    }
}
