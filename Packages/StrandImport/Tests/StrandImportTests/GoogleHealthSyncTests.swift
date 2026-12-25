import XCTest
@testable import StrandImport

/// The Google Health API reads that carry a Fitbit's whole record (every health value from
/// Google). Response shapes follow the v4 discovery document.
final class GoogleHealthSyncTests: XCTestCase {
    func testANightAndANapWithStagesSummaryAndTheMainFlag() throws {
        let page = """
        {"dataPoints":[
          {"sleep":{"interval":{"startTime":"2026-11-26T22:30:00Z","endTime":"2026-11-27T06:30:00Z"},
            "type":"STAGES",
            "stages":[{"startTime":"2026-11-26T22:30:00Z","endTime":"2026-11-27T00:00:00Z","type":"LIGHT"},
                      {"startTime":"2026-11-27T00:00:00Z","endTime":"2026-11-27T01:30:00Z","type":"DEEP"},
                      {"startTime":"2026-11-27T01:30:00Z","endTime":"2026-11-27T01:40:00Z","type":"AWAKE"},
                      {"startTime":"2026-11-27T01:40:00Z","endTime":"2026-11-27T06:30:00Z","type":"REM"}],
            "summary":{"minutesInSleepPeriod":"480","minutesAsleep":"470","minutesAwake":"10"},
            "metadata":{"mainSleep":true,"nap":false}}},
          {"sleep":{"interval":{"startTime":"2026-11-27T13:00:00.000Z","endTime":"2026-11-27T13:40:00.000Z"},
            "type":"CLASSIC",
            "stages":[{"startTime":"2026-11-27T13:00:00Z","endTime":"2026-11-27T13:35:00Z","type":"ASLEEP"},
                      {"startTime":"2026-11-27T13:35:00Z","endTime":"2026-11-27T13:40:00Z","type":"RESTLESS"}],
            "summary":{"minutesInSleepPeriod":"40","minutesAsleep":"35"},
            "metadata":{"mainSleep":false,"nap":true}}},
          {"sleep":{"interval":{"startTime":"2026-11-27T15:00:00Z","endTime":"2026-11-27T15:00:00Z"}}}],
         "nextPageToken":"p2"}
        """
        let (nights, next) = try GoogleHealthSync.nights(Data(page.utf8))
        XCTAssertEqual(next, "p2")
        XCTAssertEqual(nights.count, 2, "a sleep that ends where it starts is skipped")
        let night = nights[0]
        XCTAssertTrue(night.isMain)
        XCTAssertEqual(night.session.totalSleepMin, 470)
        XCTAssertEqual(night.session.awakeMin, 10)
        XCTAssertEqual(try XCTUnwrap(night.session.efficiencyPct), 470.0 / 480 * 100, accuracy: 1e-9)
        XCTAssertEqual(night.session.deepMin, 90)
        XCTAssertEqual(night.session.remMin, 290)
        XCTAssertEqual(night.session.lightMin, 90)
        XCTAssertEqual(night.session.stages.map(\.stage), ["light", "deep", "wake", "rem"])
        let nap = nights[1]
        XCTAssertFalse(nap.isMain)
        XCTAssertEqual(nap.session.stages.map(\.stage), ["light", "wake"])
        XCTAssertEqual(nap.session.totalSleepMin, 35)
    }

    func testHeartRateMinutesAndAnEmptyMinuteIsSkipped() throws {
        let page = """
        {"rollupDataPoints":[
          {"startTime":"2026-11-27T10:01:00Z","endTime":"2026-11-27T10:02:00Z","heartRate":{"beatsPerMinuteAvg":61.6}},
          {"startTime":"2026-11-27T10:00:00Z","endTime":"2026-11-27T10:01:00Z","heartRate":{"beatsPerMinuteAvg":60.2,
            "beatsPerMinuteMin":58,"beatsPerMinuteMax":63}},
          {"startTime":"2026-11-27T10:02:00Z","endTime":"2026-11-27T10:03:00Z","heartRate":{"beatsPerMinuteAvg":0}}]}
        """
        let (points, next) = try GoogleHealthSync.heartRate(Data(page.utf8))
        XCTAssertNil(next)
        let start = try XCTUnwrap(GoogleHealthSync.date(rfc: "2026-11-27T10:00:00Z"))
        XCTAssertEqual(points, [WearableHeartPoint(ts: Int(start.timeIntervalSince1970), bpm: 60),
                                WearableHeartPoint(ts: Int(start.timeIntervalSince1970) + 60, bpm: 62)])
    }

    func testDayTotalsForStepsAndEnergy() throws {
        var days: [String: GoogleHealthDay] = [:]
        let steps = """
        {"rollupDataPoints":[{"civilStartTime":{"date":{"year":2026,"month":11,"day":26},"time":{}},"steps":{"countSum":"9876"}}],
         "nextPageToken":"more"}
        """
        XCTAssertEqual(try GoogleHealthSync.dayTotals(Data(steps.utf8), type: "steps", into: &days), "more")
        let energy = """
        {"rollupDataPoints":[{"civilStartTime":{"date":{"year":2026,"month":11,"day":26}},"activeEnergyBurned":{"kcalSum":512.5}}]}
        """
        XCTAssertNil(try GoogleHealthSync.dayTotals(Data(energy.utf8), type: "active-energy-burned", into: &days))
        XCTAssertEqual(days["2026-11-26"], GoogleHealthDay(steps: 9876, activeKcal: 512.5))
    }

    func testThePairedTrackerGivesBatteryModelAndLastSync() throws {
        let page = """
        {"pairedDevices":[
          {"name":"users/me/pairedDevices/1","deviceType":"SCALE","deviceVersion":"Aria Air"},
          {"name":"users/me/pairedDevices/2","deviceType":"TRACKER","deviceVersion":"Fitbit Air","batteryLevel":64,
           "batteryStatus":"Medium","lastSyncTime":"2026-11-27T11:05:00Z"}]}
        """
        let devices = try GoogleHealthSync.devices(Data(page.utf8))
        let tracker = try XCTUnwrap(devices.first { $0.isTracker })
        XCTAssertEqual(tracker.model, "Fitbit Air")
        XCTAssertEqual(tracker.batteryLevel, 64)
        XCTAssertEqual(tracker.batteryStatus, "Medium")
        XCTAssertEqual(tracker.lastSync, GoogleHealthSync.date(rfc: "2026-11-27T11:05:00Z"))
        XCTAssertEqual(devices.filter { $0.isTracker }.count, 1)
    }

    func testDailySpO2AndBreathingFoldIntoDays() throws {
        var days: [String: GoogleHealthDay] = [:]
        let spo2 = """
        {"dataPoints":[{"dailyOxygenSaturation":{"date":{"year":2026,"month":11,"day":27},"averagePercentage":95.4}}]}
        """
        _ = try GoogleHealthDaily.fold(Data(spo2.utf8), kind: .oxygenSaturation, into: &days)
        let resp = """
        {"dataPoints":[{"dailyRespiratoryRate":{"date":{"year":2026,"month":11,"day":27},"breathsPerMinute":14.2}}]}
        """
        _ = try GoogleHealthDaily.fold(Data(resp.utf8), kind: .respiratoryRate, into: &days)
        XCTAssertEqual(days["2026-11-27"], GoogleHealthDay(spo2Pct: 95.4, respRateBpm: 14.2))
    }

    func testWorkoutsWithTheirFiguresAndTheNextPage() throws {
        let page = """
        {"dataPoints":[
          {"exercise":{"interval":{"startTime":"2026-11-27T16:00:00Z","endTime":"2026-11-27T16:40:00Z"},
            "exerciseType":"WEIGHTS","displayName":"Weights",
            "metricsSummary":{"caloriesKcal":210.5,"distanceMillimeters":0,"steps":"0","averageHeartRateBeatsPerMinute":"112"}}},
          {"exercise":{"interval":{"startTime":"2026-11-27T06:00:00Z","endTime":"2026-11-27T06:31:00Z"},
            "exerciseType":"RUNNING","activeDuration":"1800.5s",
            "metricsSummary":{"caloriesKcal":400,"distanceMillimeters":5230000,"steps":"5012","averageHeartRateBeatsPerMinute":"148"}}}],
         "nextPageToken":"more"}
        """
        let (sessions, next) = try GoogleHealthSync.workouts(Data(page.utf8))
        XCTAssertEqual(next, "more")
        XCTAssertEqual(sessions.map(\.workout.sport), ["Running", "Strength Training"], "in time order, as Apple Health names them")
        let run = sessions[0]
        XCTAssertEqual(run.workout.distanceM, 5_230)
        XCTAssertEqual(run.workout.steps, 5_012)
        XCTAssertEqual(run.workout.avgHr, 148)
        XCTAssertEqual(run.workout.energyKcal, 400)
        XCTAssertEqual(run.activeSeconds, 1_800.5)
        XCTAssertNil(sessions[1].workout.distanceM, "zero is not measured")
        XCTAssertNil(sessions[1].workout.steps)
        XCTAssertNil(sessions[1].activeSeconds)
    }

    func testAnUnknownOrEmptyWorkoutStillReadsAndAWrongOneIsSkipped() throws {
        let page = """
        {"dataPoints":[
          {"exercise":{"interval":{"startTime":"2026-11-27T06:00:00Z","endTime":"2026-11-27T06:31:00Z"},"exerciseType":"MOON_WALK"}},
          {"exercise":{"interval":{"startTime":"2026-11-27T08:00:00Z","endTime":"2026-11-27T07:00:00Z"},"exerciseType":"RUNNING"}},
          {"exercise":{"interval":{"startTime":"2026-11-27T09:00:00Z","endTime":"2026-11-27T09:00:59Z"},"exerciseType":"RUNNING"}}]}
        """
        let (sessions, next) = try GoogleHealthSync.workouts(Data(page.utf8))
        XCTAssertNil(next)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.workout.sport, "Workout")
        XCTAssertNil(sessions.first?.workout.energyKcal)
    }

    func testRequestsCarryTheirFiltersAndRanges() throws {
        let exercise = GoogleHealthSync.exerciseURL(fromDay: "2026-11-20", pageToken: "a+b").absoluteString
        XCTAssertTrue(exercise.hasPrefix("https://health.googleapis.com/v4/users/me/dataTypes/exercise/dataPoints:reconcile?"))
        XCTAssertTrue(exercise.contains("filter=exercise.interval.civil_start_time%20%3E%3D%20%222026-11-20%22"))
        XCTAssertTrue(exercise.contains("dataSourceFamily=users%2Fme%2FdataSourceFamilies%2Fgoogle-wearables"))
        XCTAssertTrue(exercise.hasSuffix("pageToken=a%2Bb"))
        let sleep = GoogleHealthSync.sleepURL(fromDay: "2026-11-20").absoluteString
        XCTAssertTrue(sleep.hasPrefix("https://health.googleapis.com/v4/users/me/dataTypes/sleep/dataPoints:reconcile?"))
        XCTAssertTrue(sleep.contains("filter=sleep.interval.civil_end_time%20%3E%3D%20%222026-11-20%22"))
        XCTAssertTrue(sleep.contains("pageSize=25"))
        XCTAssertTrue(sleep.contains("dataSourceFamily=users%2Fme%2FdataSourceFamilies%2Fgoogle-wearables"))

        let from = try XCTUnwrap(GoogleHealthSync.date(rfc: "2026-11-26T00:00:00Z"))
        let hr = try XCTUnwrap(JSONSerialization.jsonObject(
            with: GoogleHealthSync.heartRateBody(from: from, to: from.addingTimeInterval(86_400))) as? [String: Any])
        XCTAssertEqual(hr["windowSize"] as? String, "60s")
        XCTAssertEqual((hr["range"] as? [String: Any])?["endTime"] as? String, "2026-11-27T00:00:00Z")

        let totals = try XCTUnwrap(JSONSerialization.jsonObject(
            with: GoogleHealthSync.dayTotalBody(fromDay: "2026-11-01", toDay: "2026-11-27")) as? [String: Any])
        let range = try XCTUnwrap(totals["range"] as? [String: Any])
        XCTAssertEqual(((range["start"] as? [String: Any])?["date"] as? [String: Int])?["day"], 1)
        XCTAssertEqual(((range["end"] as? [String: Any])?["date"] as? [String: Int])?["day"], 28, "the end is exclusive")
        XCTAssertEqual(totals["windowSizeDays"] as? Int, 1)
    }
}
