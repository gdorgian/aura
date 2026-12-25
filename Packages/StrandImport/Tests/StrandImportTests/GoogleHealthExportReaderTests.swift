import XCTest
@testable import StrandImport

final class GoogleHealthExportReaderTests: XCTestCase {
    private func write(_ files: [String: String]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, text) in files { try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        return dir
    }

    func testEpochMatchesFormatterIncludingLeapDay() {
        XCTAssertEqual(GoogleHealthTime.epoch("2026-10-08T09:31:00Z"), 1_791_451_860)
        XCTAssertEqual(GoogleHealthTime.epoch("2024-02-29T00:00:00.123Z"), 1_709_164_800)
        XCTAssertNil(GoogleHealthTime.epoch("timestamp"))
    }

    func testFoldsAnExportIntoDaysSleepsWorkoutsAndHeartRate() throws {
        let dir = try write([
            "steps_2026-10-01.csv": "timestamp,steps,data source\n2026-10-08T22:00:00Z,10,F\n2026-10-08T20:00:00Z,5,F\n",
            "heart_rate_2026-10-17.csv": "timestamp,beats per minute,data source\n2026-10-09T01:00:01Z,60.0,F\n2026-10-09T01:00:31Z,70.0,F\n2026-10-09T01:01:00Z,80.0,F\n",
            "daily_resting_heart_rate.csv": "timestamp,beats per minute,data source\n2026-10-09T00:00:00Z,77.044,G\n",
            "daily_heart_rate_variability.csv": "timestamp,average heart rate variability milliseconds,non rem heart rate beats per minute,entropy,deep sleep root mean square of successive differences milliseconds,data source\n2026-10-09T00:00:00Z,29.0,70.5,2.1,28.3,G\n",
            "daily_sleep_temperature_derivations.csv": "timestamp,nightly temperature celsius,baseline temperature celsius,relative nightly stddev 30d celsius,data source\n2026-10-09T00:00:00Z,33.1,NaN,NaN,G\n",
            "UserSleeps_2026-09-07.csv": "sleep_id,minutes_asleep,minutes_awake,sleep_start,sleep_end\n1,100,10,2026-10-08T23:00:00Z,2026-10-09T01:00:00Z\n",
            "UserSleepStages_2026-09-07.csv": "sleep_id,sleep_stage_type,sleep_stage_start,sleep_stage_end\n1,DEEP,2026-10-08T23:00:00Z,2026-10-08T23:30:00Z\n1,AWAKE,2026-10-08T23:30:00Z,2026-10-08T23:40:00Z\n",
            "UserExercises_2026-09-07.csv": "exercise_start,exercise_end,activity_name,tracker_total_calories,tracker_avg_heart_rate,tracker_total_distance_mm\n2026-10-08T09:19:32Z,2026-10-08T09:19:42Z,Walk,0,0,0\n2026-10-08T10:00:00Z,2026-10-08T10:30:00Z,Outdoor Walk,120,95,2000000\n",
            "UserActivityProbabilities_1.csv": "ignored\n",
        ])
        let r = try GoogleHealthExportReader().read(from: dir, timeZone: TimeZone(secondsFromGMT: 3 * 3600)!)
        XCTAssertEqual(r.brand, .googleHealth)
        let oct9 = try XCTUnwrap(r.days.first { $0.day == "2026-10-09" })
        XCTAssertEqual(oct9.steps, 10, "22:00 UTC is the next local day at +3")
        XCTAssertEqual(oct9.restingHr, 77)
        XCTAssertEqual(oct9.avgHrvMs, 29)
        XCTAssertNil(oct9.skinTempDevC, "a NaN baseline stays unknown")
        XCTAssertEqual(oct9.totalSleepMin, 100)
        XCTAssertEqual(oct9.deepMin, 30)
        XCTAssertEqual(oct9.maxHr, 80)
        XCTAssertEqual(r.heartRate.map(\.bpm), [65, 80])
        XCTAssertEqual(r.workouts.count, 1, "a 10 second accidental start is dropped")
        XCTAssertEqual(r.workouts.first?.distanceM, 2000)
        XCTAssertEqual(r.days.first { $0.day == "2026-10-08" }?.steps, 5)
        XCTAssertEqual(r.sleeps.first?.stages.first?.stage, "deep")
    }

    func testDetectionDoesNotMistakeItForOura() throws {
        let dir = try write(["UserSleepStages_1.csv": "x\n", "heart_rate_1.csv": "x\n"])
        XCTAssertEqual(try ImportCoordinator().detectKind(of: dir), .googleHealthImport)
    }
}

/// Runs on a real export when `NOOP_GOOGLE_EXPORT` points at one; never part of normal runs.
final class GoogleHealthRealExportTests: XCTestCase {
    func testRealExport() throws {
        guard let path = ProcessInfo.processInfo.environment["NOOP_GOOGLE_EXPORT"] else { throw XCTSkip("no export") }
        let t0 = Date()
        let r = try ImportCoordinator().importWearableExport(from: URL(fileURLWithPath: path))
        print("REAL brand=\(r.brand) days=\(r.days.count) sleeps=\(r.sleeps.count) workouts=\(r.workouts.count) hrMin=\(r.heartRate.count) secs=\(Int(Date().timeIntervalSince(t0)))")
        for d in r.days.suffix(4) {
            print("REAL \(d.day) steps=\(d.steps ?? -1) distM=\(Int(d.distanceM ?? -1)) kcal=\(Int(d.totalKcal ?? -1)) active=\(Int(d.activeKcal ?? -1)) rhr=\(d.restingHr ?? -1) hrv=\(d.avgHrvMs ?? -1) spo2=\(d.spo2Pct ?? -1) resp=\(d.respRateBpm ?? -1) sleep=\(Int(d.totalSleepMin ?? -1)) deep=\(Int(d.deepMin ?? -1)) rem=\(Int(d.remMin ?? -1)) hr=\(d.avgHr ?? -1)/\(d.maxHr ?? -1)")
        }
        for w in r.workouts { print("REAL workout \(w.sport) \(w.start) \(Int(w.end.timeIntervalSince(w.start)))s kcal=\(w.energyKcal ?? -1) hr=\(w.avgHr ?? -1)") }
    }
}

final class BrandExportReaderTests: XCTestCase {
    private func read(_ files: [String: String]) throws -> WearableImportResult {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, text) in files { try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        return try ImportCoordinator().importWearableExport(from: dir)
    }

    func testSamsung() throws {
        let r = try read([
            "com.samsung.shealth.step_daily_trend.2024.csv": "com.samsung.shealth.step_daily_trend,1,3\ncount,distance,calorie,day_time\n5000,3500,200,1704067200000\n4000,3000,150,1704067200000\n",
            "com.samsung.health.exercise.2024.csv": "com.samsung.health.exercise,1,3\ncom.samsung.health.exercise.start_time,com.samsung.health.exercise.end_time,com.samsung.health.exercise.calorie,com.samsung.health.exercise.mean_heart_rate\n2024-01-01 10:00:00.000,2024-01-01 10:30:00.000,250,130\n",
        ])
        XCTAssertEqual(r.brand, .samsung)
        XCTAssertEqual(r.days.first?.steps, 5000, "the combined row, not a sum of devices")
        XCTAssertEqual(r.workouts.first?.avgHr, 130)
    }

    func testWithings() throws {
        let r = try read([
            "aggregates_steps.csv": "date,value\n2024-01-01,7000\n",
            "weight.csv": "Date,Weight (kg)\n2024-01-01 07:00:00,80.5\n",
            "sleep.csv": "from,to,light (s),deep (s),rem (s),awake (s)\n2023-12-31T23:00:00+01:00,2024-01-01T07:00:00+01:00,14400,7200,3600,1800\n",
        ])
        XCTAssertEqual(r.brand, .withings)
        XCTAssertEqual(r.days.first?.steps, 7000)
        XCTAssertEqual(r.days.first?.weightKg, 80.5)
        XCTAssertEqual(r.days.first?.totalSleepMin, 420)
    }

    func testZepp() throws {
        let r = try read([
            "ACTIVITY_1.csv": "date,steps,distance,runDistance,calories\n2024-01-01,6000,4000,0,180\n",
            "SPORT_1.csv": "type,startTime,sportTime(s),distance(m),calories(kcal)\n1,2024-01-01 10:00:00+0000,1800,5000,300\n",
        ])
        XCTAssertEqual(r.brand, .zepp)
        XCTAssertEqual(r.days.first?.steps, 6000)
        XCTAssertEqual(r.workouts.first?.distanceM, 5000)
    }

    func testPolarAndStrava() throws {
        let polar = try read(["training-session-1.json": #"{"startTime":"2024-01-01T10:00:00.000","stopTime":"2024-01-01T10:45:00.000","name":"Run","kiloCalories":400,"distanceMeter":8000}"#])
        XCTAssertEqual(polar.brand, .polar)
        XCTAssertEqual(polar.workouts.first?.sport, "Run")
        let strava = try read(["activities.csv": "Activity ID,Activity Date,Activity Name,Activity Type,Elapsed Time,Distance,Average Heart Rate\n1,\"Jan 1, 2024, 10:00:00 AM\",Morning,Ride,3600,20000,140\n",
                               "profile.csv": "x\n"])
        XCTAssertEqual(strava.brand, .strava)
        XCTAssertEqual(strava.workouts.first?.sport, "Ride")
        XCTAssertEqual(strava.summary.countsByCategory["workouts"], 1)
    }
}

final class MiFitnessExportTests: XCTestCase {
    /// `zip -P pass123` of a.csv (200 lines of "hello,mi") and an empty file.
    private let lockedZip = Data(base64Encoded: "UEsDBBQACQAIACZhX127ophqJQAAAAgHAAAFABwAYS5jc3ZVVAkAA0i+5WpIvuVqdXgLAAEE9QEAAAQUAAAA3qeoaZ1c/R5UQqZmDpQePmV12FmWl2EaccTdiIC+L0VAyNjgX1BLBwi7ophqJQAAAAgHAABQSwMECgAJAAAAJmFfXQAAAAAMAAAAAAAAAAkAHABlbXB0eS5jc3ZVVAkAA0i+5WpIvuVqdXgLAAEE9QEAAAQUAAAAH/cG859pK4W4LiG9UEsHCAAAAAAMAAAAAAAAAFBLAQIeAxQACQAIACZhX127ophqJQAAAAgHAAAFABgAAAAAAAEAAACkgQAAAABhLmNzdlVUBQADSL7lanV4CwABBPUBAAAEFAAAAFBLAQIeAwoACQAAACZhX10AAAAADAAAAAAAAAAJABgAAAAAAAAAAACkgXQAAABlbXB0eS5jc3ZVVAUAA0i+5Wp1eAsAAQT1AQAABBQAAABQSwUGAAAAAAIAAgCaAAAA0wAAAAAA")!

    private func temp() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    func testSessionMinutesDecideDeepAndLight() {
        let items: [(state: Int, seconds: Int)] = [(2, 96 * 60), (3, 192 * 60), (4, 55 * 60)]
        XCTAssertEqual(XiaomiSleepStage.deepLightReversed(deepMin: 96, lightMin: 192, items: items), true)
        XCTAssertEqual(XiaomiSleepStage.deepLightReversed(deepMin: 192, lightMin: 96, items: items), false)
        XCTAssertNil(XiaomiSleepStage.deepLightReversed(deepMin: nil, lightMin: 192, items: items))
    }

    func testUnlocksWithTheRightPasswordOnly() throws {
        let zip = temp().appendingPathExtension("zip")
        try lockedZip.write(to: zip)
        XCTAssertTrue(LockedZip.isLocked(zip))
        XCTAssertThrowsError(try LockedZip.unlock(zip, password: "nope", into: temp())) {
            XCTAssertEqual($0 as? LockedZip.Failure, .wrongPassword)
        }
        let out = temp()
        XCTAssertEqual(try LockedZip.unlock(zip, password: "pass123", into: out), 2)
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("a.csv"), encoding: .utf8),
                       String(repeating: "hello,mi\n", count: 200))
    }

    func testSurvivesAMissingClosingIndex() throws {
        let zip = temp().appendingPathExtension("zip")
        let cut = lockedZip.range(of: Data([0x50, 0x4B, 0x01, 0x02]))!.lowerBound
        try lockedZip[..<cut].write(to: zip)
        XCTAssertEqual(try LockedZip.unlock(zip, password: "pass123", into: temp()), 2)
    }

    func testFoldsDaysSleepHeartAndWorkouts() throws {
        let dir = temp()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try """
        Uid,Sid,Key,Time,Value,UpdateTime
        1,2,heart_rate,1786818540,"{""time"":1786818540,""bpm"":76,""type"":0}",1
        1,2,heart_rate,1786818600,"{""time"":1786818600,""bpm"":900}",1
        1,2,resting_heart_rate,1786665600,"{""date_time"":1786665600,""bpm"":60}",1
        1,2,sleep,1786725540,"{""bedtime"":1786700760,""wake_up_time"":1786725540,""duration"":343,""sleep_deep_duration"":96,""sleep_light_duration"":192,""sleep_rem_duration"":55,""sleep_awake_duration"":70,""min_hr"":58,""avg_breath"":16,""timezone"":12,""items"":[{""state"":2,""start_time"":1786700760,""end_time"":1786704840},{""state"":3,""start_time"":1786704840,""end_time"":1786725540}]}",1

        """.write(to: dir.appendingPathComponent("x_MiFitness_hlth_center_fitness_data.csv"), atomically: true, encoding: .utf8)
        try """
        Uid,Sid,Tag,Key,Time,Value,UpdateTime
        1,2,daily_report,steps,1786665600,"{""steps"":944,""distance"":611,""calories"":94}",1
        1,2,daily_report,stress,1786665600,"{""avg_stress"":34}",1

        """.write(to: dir.appendingPathComponent("x_MiFitness_hlth_center_aggregated_fitness_data.csv"), atomically: true, encoding: .utf8)
        try """
        Uid,Sid,Key,Time,Category,Value,UpdateTime
        1,2,indoor_riding,1782346095,indoor_riding,"{""start_time"":1782346095,""end_time"":1782346261,""calories"":15,""avg_hrm"":99,""max_hrm"":116}",1

        """.write(to: dir.appendingPathComponent("x_MiFitness_hlth_center_sport_record.csv"), atomically: true, encoding: .utf8)

        let r = try ImportCoordinator().importWearableExport(from: dir)
        XCTAssertEqual(r.brand, .xiaomi)
        XCTAssertEqual(r.heartRate, [WearableHeartPoint(ts: 1786818540, bpm: 76)])
        let day = try XCTUnwrap(r.days.first { $0.day == "2026-08-14" })
        XCTAssertEqual(day.steps, 944)
        XCTAssertEqual(day.restingHr, 60)
        XCTAssertEqual(day.avgStress, 34)
        XCTAssertEqual(r.sleeps.first?.stages.map(\.stage), ["deep", "light"])
        XCTAssertEqual(r.sleeps.first?.totalSleepMin, 343)
        XCTAssertEqual(r.workouts.first?.sport, "Indoor Riding")
    }

    /// Runs on a real export when `NOOP_MI_EXPORT` and `NOOP_MI_PASSWORD` are set; never part of normal runs.
    func testRealExport() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["NOOP_MI_EXPORT"], let password = env["NOOP_MI_PASSWORD"] else { throw XCTSkip("no export") }
        let t0 = Date()
        let out = temp()
        let n = try LockedZip.unlock(URL(fileURLWithPath: path), password: password, into: out)
        defer { try? FileManager.default.removeItem(at: out) }
        let t1 = Date()
        let r = try ImportCoordinator().importWearableExport(from: out)
        print("REAL files=\(n) unlock=\(t1.timeIntervalSince(t0))s read=\(Date().timeIntervalSince(t1))s days=\(r.days.count) sleeps=\(r.sleeps.count) workouts=\(r.workouts.count) hr=\(r.heartRate.count)")
        for d in r.days.suffix(3) { print("REAL \(d.day) steps=\(d.steps ?? -1) kcal=\(d.activeKcal ?? -1) rhr=\(d.restingHr ?? -1) spo2=\(d.spo2Pct ?? -1) stress=\(d.avgStress ?? -1) sleep=\(d.totalSleepMin ?? -1) score=\(d.sleepScore ?? -1)") }
    }
}
