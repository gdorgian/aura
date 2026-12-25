import XCTest
import WhoopStore
import StrandImport
import StrandAnalytics
@testable import NOOP_Staging

/// The one writer for a Fitbit's days and nights (`FitbitStore`), fed by the Google Health API's whole record or,
/// without it, by Apple Health.
final class FitbitStoreTests: XCTestCase {
    func testGoogleNightsAndDaysBecomeTheFitbitsRows() async throws {
        let store = try await WhoopStore.inMemory()
        let wake = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 7)))
        let start = wake.addingTimeInterval(-8 * 3_600)
        let night = WearableSleepSession(
            start: start, end: wake, deepMin: 90, lightMin: 290, remMin: 90, awakeMin: 10, totalSleepMin: 470,
            efficiencyPct: 470.0 / 480 * 100,
            stages: [WearableSleepStageInterval(stage: "light", start: start, end: start.addingTimeInterval(3_600)),
                     WearableSleepStageInterval(stage: "deep", start: start.addingTimeInterval(3_600), end: wake)])
        let napStart = wake.addingTimeInterval(6 * 3_600)
        let nap = WearableSleepSession(start: napStart, end: napStart.addingTimeInterval(1_800), totalSleepMin: 25,
                                       efficiencyPct: 25.0 / 30 * 100,
                                       stages: [WearableSleepStageInterval(stage: "light", start: napStart,
                                                                           end: napStart.addingTimeInterval(1_800))])
        // An older copy of the night from Apple Health, cut five minutes earlier, gives way to Google's.
        _ = try await store.upsertSleepSessions([CachedSleepSession(startTs: Int(start.timeIntervalSince1970) - 300,
                                                                    endTs: Int(wake.timeIntervalSince1970), efficiency: 0.9,
                                                                    restingHr: nil, avgHrv: nil, stagesJSON: nil)],
                                                deviceId: "fitbit-health")
        let day = Repository.localDayKey(wake)
        let figures = FitbitStore.Day(restingHr: 58, spo2: 95.5, respRate: 14.2, steps: 8_000, activeKcal: 420, hrv: 41,
                                      skinTempDevC: 0.3, skinTempC: 33.4)
        func write(_ figures: FitbitStore.Day) async throws -> Bool {
            try await FitbitStore.store(days: [day: figures], mainNights: [day: night], nights: [night, nap],
                                        start: start.addingTimeInterval(-3_600), end: wake.addingTimeInterval(86_400),
                                        store: store)
        }
        let first = try await write(figures), again = try await write(figures)
        XCTAssertTrue(first)
        XCTAssertFalse(again, "the same read twice brings no news, so nothing is scored for it")

        let rows = try await store.dailyMetrics(deviceId: "fitbit-health", from: day, to: day)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.totalSleepMin, 470)
        XCTAssertEqual(try XCTUnwrap(row.efficiency), 470.0 / 480, accuracy: 1e-9, "a fraction, not a percent")
        XCTAssertEqual(row.deepMin, 90)
        XCTAssertEqual(row.avgHrv, 41)
        XCTAssertEqual(row.restingHr, 58)
        XCTAssertEqual(row.spo2Pct, 95.5)
        XCTAssertEqual(row.respRateBpm, 14.2)
        XCTAssertEqual(row.steps, 8_000)
        XCTAssertEqual(row.activeKcalEst, 420)
        XCTAssertEqual(row.skinTempDevC, 0.3)
        XCTAssertEqual(row.skinTempC, 33.4)

        let sessions = try await store.sleepSessions(deviceId: "fitbit-health", from: 0, to: Int(Int32.max), limit: 10)
            .sorted { $0.startTs < $1.startTs }
        XCTAssertEqual(sessions.map(\.startTs), [Int(start.timeIntervalSince1970), Int(napStart.timeIntervalSince1970)])
        XCTAssertEqual(sessions.first?.restingHr, 58, "the main night carries the day's resting HR")
        XCTAssertNil(sessions.last?.restingHr, "a nap does not")
        XCTAssertNotNil(sessions.first?.stagesJSON)
    }

    /// A sign-in stored before Aura asked for sleep and activity reads the health metrics only, so the Fitbit keeps
    /// coming through Apple Health until the user signs in again.
    @MainActor
    func testASignInFromBeforeTheNewPermissionsReadsTheMetricsOnly() {
        let old = GoogleHealthLink.Tokens(accessToken: "a", refreshToken: "r", expiresAt: Date(), scope: nil)
        XCTAssertEqual(old.granted, [.metrics])
        let all = GoogleHealthLink.Tokens(accessToken: "a", refreshToken: "r", expiresAt: Date(),
                                          scope: GoogleHealthLink.scopes)
        XCTAssertEqual(all.granted, Set(GoogleHealthSync.Scope.allCases))
    }

    // MARK: Workouts from Google

    private func session(_ type: String, _ start: Date, minutes: Double, kcal: Double = 0) throws -> GoogleHealthSync.Session {
        let f = ISO8601DateFormatter()
        let reply = """
        {"dataPoints":[{"exercise":{"interval":{"startTime":"\(f.string(from: start))",
          "endTime":"\(f.string(from: start.addingTimeInterval(minutes * 60)))"},"exerciseType":"\(type)",
          "metricsSummary":{"caloriesKcal":\(kcal),"distanceMillimeters":5230000,"steps":"5012","averageHeartRateBeatsPerMinute":"140"}}}]}
        """
        return try XCTUnwrap(GoogleHealthSync.workouts(Data(reply.utf8)).sessions.first)
    }

    func testGooglesWorkoutsAreTheFitbitsOwnRowsWithActiveEnergy() async throws {
        let store = try await WhoopStore.inMemory()
        let start = Date(timeIntervalSince1970: 1_795_000_000), end = start.addingTimeInterval(14 * 86_400)
        let profile = UserProfile(weightKg: 75, heightCm: 178, age: 30, sex: "male")
        // One the strap's app holds is never touched, and one before the window stays as it is.
        let strap = WorkoutRow(startTs: 1_795_100_000, endTs: 1_795_103_600, sport: "Running", source: "manual", durationS: 3_600,
                               energyKcal: 500, avgHr: 150, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil,
                               steps: nil, kcalTyped: nil, avgHrTyped: nil)
        _ = try await store.upsertWorkouts([strap], deviceId: "my-whoop")
        let run = try session("RUNNING", start.addingTimeInterval(86_400), minutes: 60, kcal: 400)
        let walk = try session("WALKING", start.addingTimeInterval(2 * 86_400), minutes: 30)
        let older = try session("HIKING", start.addingTimeInterval(-3_600), minutes: 30)
        func write(_ sessions: [GoogleHealthSync.Session]) async throws -> Bool {
            try await FitbitStore.storeWorkouts(sessions, start: start, end: end, profile: profile, store: store)
        }
        func stored(_ id: String) async throws -> [WorkoutRow] {
            try await store.workouts(deviceId: id, from: 0, to: Int(Int32.max), limit: 100)
        }
        let first = try await write([older, run, walk]), again = try await write([older, run, walk])
        XCTAssertTrue(first)
        XCTAssertFalse(again, "the same read twice brings no news")
        let rows = try await stored("fitbit-health")
        XCTAssertEqual(rows.map(\.sport), ["Running", "Walking"])
        XCTAssertEqual(rows.map(\.source), ["fitbit-health", "fitbit-health"])
        XCTAssertEqual(try XCTUnwrap(rows[0].energyKcal), Calories.netWorkoutKcal(grossKcal: 400, seconds: 3_600, profile: profile),
                       accuracy: 1e-9)
        XCTAssertLessThan(try XCTUnwrap(rows[0].energyKcal), 400, "the resting part is out")
        XCTAssertNil(rows[1].energyKcal)
        XCTAssertNil(rows[0].strain)

        let removed = try await write([run])
        XCTAssertTrue(removed)
        let left = try await stored("fitbit-health")
        XCTAssertEqual(left.map(\.sport), ["Running"], "one deleted at Google leaves too")
        // What Aura writes to Apple Health is read from the strap's ids alone, so none of these can go there.
        let own = try await stored("my-whoop")
        XCTAssertEqual(own, [strap])
    }

    /// The workouts are read last, on their own: their failure costs nothing else, and an existing sign-in gets the
    /// long read once.
    @MainActor
    func testAFailedWorkoutReadIsNoNewsAndTheLongReadHappensOnce() async throws {
        let name = "FitbitStoreTests.workouts"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let now = Date(timeIntervalSince1970: 1_795_000_000), from = now.addingTimeInterval(-2 * 86_400)
        var starts: [Date] = []
        func read(_ result: Result<Bool, Error>) async throws -> Bool {
            try await GoogleHealthLink.besideTheRecord(key: "done", from: from, now: now, defaults: defaults) {
                starts.append($0)
                return try result.get()
            }
        }
        let refused = try await read(.failure(GoogleHealthLink.LinkError.google("HTTP 400")))
        XCTAssertFalse(refused)
        XCTAssertFalse(defaults.bool(forKey: "done"))
        let long = try await read(.success(true)), short = try await read(.success(false))
        XCTAssertTrue(long)
        XCTAssertFalse(short)
        XCTAssertEqual(starts, [now.addingTimeInterval(-180 * 86_400), now.addingTimeInterval(-180 * 86_400), from])
        do {
            _ = try await read(.failure(GoogleHealthLink.LinkError.signInEnded))
            XCTFail("an ended sign-in must be told")
        } catch GoogleHealthLink.LinkError.signInEnded {}
    }
}
