import XCTest
import WhoopStore
@testable import NOOP_Staging

/// The 12.3.1 audit fixes that are not day-log changes (those are in `LogBookTests`).
final class Audit1231Tests: XCTestCase {

    // MARK: B01 reset removes the record's files

    @MainActor
    func testResetRemovesLabAndFoodFiles() {
        let folders = NoopLocalReset.recordFolders.map(\.lastPathComponent)
        for name in ["ProgressPhotos", "LabReports", "LabPending", "FoodPhotos", "NightModel", "NightLabels"] {
            XCTAssertTrue(folders.contains(name), name)
        }
    }

    /// Delete my account also removes the report pages a Replace restore set aside.
    @MainActor
    func testResetRemovesSetAsideLabReports() throws {
        let aside = NoopLabReports.root.deletingLastPathComponent()
            .appending(path: "LabReports-replaced-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: aside) }
        XCTAssertTrue(NoopLocalReset.recordFolders.map(\.lastPathComponent).contains(aside.lastPathComponent))
    }

    /// Delete my account removes every copy of the database beside the live one, with its side files, and keeps
    /// the live store (emptied row by row) and its other files.
    @MainActor
    func testResetRemovesEveryDatabaseCopy() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "reset-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir.appending(path: "strap-log"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let copies = ["whoop-replaced-20261101.sqlite", "whoop-replaced-20261101.sqlite-wal", "whoop-replaced-20261101.sqlite-shm",
                      "whoop-merging-A.sqlite", "whoop-importing-B.sqlite-journal",
                      "whoop.sqlite.incompatible-2026", "whoop.sqlite.unopenable-2026", "whoop.sqlite.unopenable-2026-wal"]
        let kept = ["whoop.sqlite", "whoop.sqlite-wal", "whoop.sqlite-shm", "store-recovery.json"]
        for name in copies + kept { try Data("x".utf8).write(to: dir.appending(path: name)) }
        let found = NoopLocalReset.databaseCopies(beside: dir.appending(path: "whoop.sqlite").path)
        XCTAssertEqual(Set(found.map(\.lastPathComponent)), Set(copies))
    }

    // MARK: B04 deleting a session takes its route

    @MainActor
    func testDeletingTheLastOwnerRemovesTheRoute() async throws {
        let store = try await WhoopStore.inMemory()
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        let start = 1_500_000_017, sport = "Running"
        defer { RouteStore.remove(startTs: start, sport: sport) }
        let row = WorkoutRow(startTs: start, endTs: start + 600, sport: sport, source: "manual", durationS: 600,
                             energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: 200, zonesJSON: nil,
                             notes: nil, steps: nil, kcalTyped: nil, avgHrTyped: nil)
        try await store.upsertWorkouts([row], deviceId: "my-whoop")
        let route = WorkoutRoute(polyline: RouteMath.encode([.init(51.5, -0.12), .init(51.501, -0.12)]), distanceM: 111,
                                 points: [WorkoutRoutePoint(lat: 51.5, lon: -0.12, accuracyM: 5, tMs: Int64(start) * 1000),
                                          WorkoutRoutePoint(lat: 51.501, lon: -0.12, accuracyM: 5, tMs: Int64(start + 60) * 1000)])
        RouteStore.store(route, startTs: start, sport: sport)

        // An imported copy of the same session still owns the route.
        try await store.upsertWorkouts([row], deviceId: "strava")
        let first = await repo.deleteWorkout(row)
        XCTAssertTrue(first)
        XCTAssertNotNil(RouteStore.load(startTs: start, sport: sport), "the Strava copy still owns it")

        try await store.deleteWorkouts(deviceId: "strava", sport: sport, from: start, to: start)
        try await store.upsertWorkouts([row], deviceId: "my-whoop")
        let second = await repo.deleteWorkout(row)
        XCTAssertTrue(second)
        XCTAssertNil(RouteStore.load(startTs: start, sport: sport))
        XCTAssertNil(RouteStore.loadWithPoints(startTs: start, sport: sport)?.points)
    }

    // MARK: B09 a skipped wake is not a heard ring

    func testSkippedWakeLeavesTheRingLog() {
        let key = "alarm.wakeLog"
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)

        let night = Date(timeIntervalSince1970: 1_800_000_000)
        let seven = night.addingTimeInterval(8 * 3600)
        WakeSchedules.logPlanned(.init(alarm: seven, buzz: nil, phone: seven), at: night)
        // Skip next: tomorrow's 07:00 is armed instead.
        let tomorrow = seven.addingTimeInterval(86_400)
        WakeSchedules.logPlanned(.init(alarm: tomorrow, buzz: nil, phone: tomorrow), at: night)
        let heard = AlarmRings.heard(strapFired: [], log: WakeSchedules.wakeLog, from: 0, to: Int.max,
                                     now: seven.addingTimeInterval(3600))
        XCTAssertEqual(heard, [], "the skipped 07:00 never rang")

        // A wake that rang stays when the next one is armed.
        WakeSchedules.logPlanned(.init(alarm: tomorrow.addingTimeInterval(86_400), buzz: nil, phone: tomorrow.addingTimeInterval(86_400)),
                                 at: tomorrow.addingTimeInterval(600))
        XCTAssertEqual(AlarmRings.heard(strapFired: [], log: WakeSchedules.wakeLog, from: 0, to: Int.max,
                                        now: tomorrow.addingTimeInterval(700)),
                       [Int(tomorrow.timeIntervalSince1970)])

        // Alarm turned off: what is still ahead leaves too.
        WakeSchedules.dropUnstarted(at: tomorrow.addingTimeInterval(700))
        XCTAssertEqual(WakeSchedules.wakeLog.map(\.alarm), [tomorrow])
    }

    // MARK: B03, B08, B09 alarms (recheck)

    /// The one-off that rang is gone from the schedules when the tap comes; the firing still answers it.
    func testADoubleTapAfterTheOnlyAlarmFiredAnswersIt() {
        let fired = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(AppModel.tapAnswersAlarm(firedAt: fired, now: fired.addingTimeInterval(10), window: 360))
        XCTAssertFalse(AppModel.tapAnswersAlarm(firedAt: fired, now: fired.addingTimeInterval(400), window: 360))
        XCTAssertFalse(AppModel.tapAnswersAlarm(firedAt: nil, now: fired, window: 360))
    }

    /// A snooze is stored, so a relaunch before it rings still has it.
    func testASnoozeOutlivesARelaunch() {
        let saved = WakeSchedules.snoozedUntil
        defer { WakeSchedules.snoozedUntil = saved }
        let until = Date(timeIntervalSince1970: 1_800_000_910)
        WakeSchedules.snoozedUntil = until
        XCTAssertEqual(WakeSchedules.snoozedUntil, until)
        WakeSchedules.snoozedUntil = nil
        XCTAssertNil(WakeSchedules.snoozedUntil)
    }

    /// The main alarm and a one-off both at 07:00: Skip next quiets 07:00, not just the one-off.
    func testSkipQuietsEveryScheduleAtThatTime() throws {
        let (oneOff, skipped) = (WakeSchedules.oneOff, WakeSchedules.skipped)
        defer { WakeSchedules.oneOff = oneOff; WakeSchedules.skipped = skipped }
        let cal = Calendar.current
        let night = try XCTUnwrap(cal.date(bySettingHour: 22, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_800_000_000)))
        let seven = try XCTUnwrap(cal.date(byAdding: .hour, value: 9, to: night))
        func next() -> Date? {
            WakeSchedules.next(main: (7 * 60, Set(1...7), [:]), extras: [], oneOff: WakeSchedules.oneOff,
                               skipped: WakeSchedules.skipped, from: night)
        }
        WakeSchedules.oneOff = seven
        WakeSchedules.skipped = nil
        XCTAssertEqual(next(), seven)
        WakeSchedules.skip(seven, nextWake: next)
        XCTAssertNil(WakeSchedules.oneOff)
        XCTAssertNotEqual(next(), seven)
    }

    /// A phone alarm the system refused never rang: it is not a heard ring, and the backup notification stays on.
    func testARefusedPhoneAlarmIsNotAHeardRing() {
        let key = "alarm.wakeLog"
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        let night = Date(timeIntervalSince1970: 1_800_000_000)
        let wake = night.addingTimeInterval(7 * 3600)
        WakeSchedules.logPlanned(AppModel.plannedLog(.init(alarm: wake, buzz: nil, phone: wake), booked: false), at: night)
        XCTAssertEqual(AlarmRings.heard(strapFired: [], log: WakeSchedules.wakeLog, from: 0, to: Int.max,
                                        now: wake.addingTimeInterval(1800)), [])
        XCTAssertTrue(AppModel.schedulesBackup(alarmAuthorized: false, phoneRings: true, buzzes: false))
    }

    /// The backup's permission answer can come after a newer re-arm or cancel; it then adds nothing.
    @MainActor
    func testALateBackupAnswerIsOutOfDate() {
        let generation = AppModel.nextBackupGeneration()
        XCTAssertTrue(AppModel.isCurrentBackup(generation))
        AppModel.cancelSmartAlarmBackupNotification()
        XCTAssertFalse(AppModel.isCurrentBackup(generation))
    }

    // MARK: B10 My foods keeps one serving's grams

    func testSavedFoodKeepsOneServingsWeight() {
        for servings in [0.5, 1, 2] {
            var item = FoodAI.Item(name: "Bar", serving: "1 bar", grams: 50, nutrients: Nutrients([.energy: 200]))
            item = item.scaled(to: servings)
            XCTAssertEqual(item.gramsPerServing ?? 0, 50, accuracy: 0.001, "\(servings)")
            XCTAssertEqual(item.nutrients.scaled(by: 1 / item.servings).kcal, 200, accuracy: 0.001)
        }
    }

    // MARK: B12 movement while paused is not distance

    func testTheLegAcrossAPauseIsLeftOut() {
        // 100 m, then 500 m moved while paused, then 100 m.
        let m = 1 / 111_195.0
        let points: [RouteMath.LatLng] = [.init(0, 0), .init(100 * m, 0), .init(600 * m, 0), .init(700 * m, 0)]
        XCTAssertEqual(RouteMath.totalMeters(points), 700, accuracy: 1)
        XCTAssertEqual(RouteMath.totalMeters(points, breaks: [2]), 200, accuracy: 1)
    }

    /// 1 km in 10 min, a 5 min pause that moved 500 m, then 1 km in 10 min: splits and a restored session keep
    /// 2 km in 20 min.
    private func pausedRun() -> [WorkoutRoutePoint] {
        let m = 1 / 111_195.0, t0: Int64 = 1_800_000_000_000
        let first = (0...10).map { WorkoutRoutePoint(lat: Double($0) * 100 * m, lon: 0, accuracyM: 5, tMs: t0 + Int64($0) * 60_000) }
        let second = (0...10).map { i -> WorkoutRoutePoint in
            var p = WorkoutRoutePoint(lat: (1_500 + Double(i) * 100) * m, lon: 0, accuracyM: 5, tMs: t0 + 900_000 + Int64(i) * 60_000)
            if i == 0 { p.afterPause = true }
            return p
        }
        return first + second
    }

    func testSplitsLeaveOutThePause() {
        let splits = RouteSplits.splits(pausedRun())
        XCTAssertEqual(splits.reduce(0) { $0 + $1.meters }, 2_000, accuracy: 1)
        XCTAssertEqual(splits.reduce(0) { $0 + $1.seconds }, 1_200, accuracy: 1)
    }

    @MainActor
    func testARestoredSessionKeepsItsPause() {
        ActiveRouteStore.clear()
        defer { ActiveRouteStore.clear() }
        ActiveRouteStore.append(pausedRun())
        let recorder = GpsWorkoutRecorder()
        recorder.restore(startMs: 1_800_000_000_000, sport: "Running", pausedAtMs: nil, pausedDurationMs: 300_000)
        XCTAssertEqual(recorder.distanceM, 2_000, accuracy: 1)
        XCTAssertEqual(recorder.capturedRoute()?.distanceM ?? 0, 2_000, accuracy: 1)
        recorder.stop()
    }

    // MARK: B13 a fast ride keeps its route

    private func ride(_ filter: TrackFilter, mps: Double, seconds: Int = 120) -> Int {
        (0...seconds).filter { t in
            filter.accept(RawFix(lat: Double(t) * mps / 111_195.0, lon: 0, accuracyM: 5, tMs: Int64(t) * 1000)) != nil
        }.count
    }

    func testAFastRideKeepsItsFixes() {
        XCTAssertEqual(ride(TrackFilter(maxSpeedMps: TrackFilter.maxSpeedMps(sport: "Cycling")), mps: 13), 121)
        XCTAssertEqual(ride(TrackFilter(maxSpeedMps: TrackFilter.maxSpeedMps(sport: "Cycling")), mps: 10), 121)
        // A run keeps the old gate, and a jump is still dropped on a ride.
        XCTAssertEqual(ride(TrackFilter(maxSpeedMps: TrackFilter.maxSpeedMps(sport: "Running")), mps: 13), 1)
        let f = TrackFilter(maxSpeedMps: TrackFilter.maxSpeedMps(sport: "Cycling"))
        XCTAssertNotNil(f.accept(RawFix(lat: 0, lon: 0, accuracyM: 5, tMs: 0)))
        XCTAssertNil(f.accept(RawFix(lat: 450 / 111_195.0, lon: 0, accuracyM: 5, tMs: 1000)))
    }

    func testAFixAfterAPauseIsNotJudgedAgainstThePointBeforeIt() {
        let f = TrackFilter()
        XCTAssertNotNil(f.accept(RawFix(lat: 0, lon: 0, accuracyM: 5, tMs: 0)))
        // A 5 km lift in 60 s while paused, then running again.
        f.restart()
        XCTAssertNotNil(f.accept(RawFix(lat: 5_000 / 111_195.0, lon: 0, accuracyM: 5, tMs: 60_000)))
        XCTAssertNotNil(f.accept(RawFix(lat: 5_003 / 111_195.0, lon: 0, accuracyM: 5, tMs: 61_000)))
    }

    // MARK: B18 the export shortcut finds a recorded route

    func testExportFindsTheNewestRouteWithItsPoints() throws {
        let name = "audit-routes-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let start = 1_800_000_000
        let route = WorkoutRoute(polyline: RouteMath.encode([.init(51.5, -0.12), .init(51.501, -0.12)]), distanceM: 111,
                                 points: [WorkoutRoutePoint(lat: 51.5, lon: -0.12, accuracyM: 5, tMs: Int64(start) * 1000),
                                          WorkoutRoutePoint(lat: 51.501, lon: -0.12, accuracyM: 5, tMs: Int64(start + 60) * 1000)])
        RouteStore.store(route, startTs: start, sport: "Running", into: defaults)
        let found = ExportWorkoutRouteIntent.newestExportableRoute(from: defaults)
        XCTAssertEqual(found?.startTs, start)
        XCTAssertEqual(found?.points.count, 2)
        XCTAssertEqual(found?.endTs, start + 60)
    }

    /// A route whose session no longer exists (an older orphan from before B04) is not exported, by the shortcut
    /// or in a backup.
    func testAnOrphanedRouteIsNotExported() throws {
        let name = "audit-orphan-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let kept = 1_800_000_000, orphan = 1_800_100_000
        for start in [kept, orphan] {
            let route = WorkoutRoute(polyline: RouteMath.encode([.init(51.5, -0.12), .init(51.6, -0.12)]), distanceM: 11_000,
                                     points: [WorkoutRoutePoint(lat: 51.5, lon: -0.12, accuracyM: 5, tMs: Int64(start) * 1000),
                                              WorkoutRoutePoint(lat: 51.6, lon: -0.12, accuracyM: 5, tMs: Int64(start + 3600) * 1000)])
            RouteStore.store(route, startTs: start, sport: "Running", into: defaults)
        }
        let owned: Set<String> = [RouteStore.key(startTs: kept, sport: "Running")]
        defaults.set(try JSONEncoder().encode([RouteStore.key(startTs: kept, sport: "Running"): RouteTrophyStore.Summary(climbM: 1, squares: [1]),
                                               RouteStore.key(startTs: orphan, sport: "Running"): RouteTrophyStore.Summary(climbM: 2, squares: [2])]),
                     forKey: RouteTrophyStore.defaultsKey)
        XCTAssertEqual(ExportWorkoutRouteIntent.newestExportableRoute(from: defaults, owned: owned)?.startTs, kept)

        let backup = try XCTUnwrap(BackupRoutes.encode(from: defaults, owned: owned))
        let restoredName = "audit-orphan-restored-\(UUID().uuidString)"
        let restored = try XCTUnwrap(UserDefaults(suiteName: restoredName))
        defer { restored.removePersistentDomain(forName: restoredName) }
        BackupRoutes.apply(backup, to: restored)
        XCTAssertEqual(Set(RouteStore.decodeMap(restored.data(forKey: RouteStore.defaultsKey)).keys), owned)
        XCTAssertNil(RoutePointStore.load(for: RouteStore.key(startTs: orphan, sport: "Running"), from: restored))
        XCTAssertEqual(Set(RouteTrophyStore.load(from: restored).keys), owned)
    }

    /// When Route Privacy hides every point, the shortcut fails instead of reporting an empty file as exported.
    @MainActor
    func testExportFailsWhenPrivacyHidesEveryPoint() {
        let start = 1_800_000_000
        // Two points 111 m apart: both inside the hidden ends (400 m by default).
        let route = ExportWorkoutRouteIntent.Resolved(
            startTs: start, endTs: start + 60, sport: "Running", distanceM: 111,
            points: [WorkoutRoutePoint(lat: 51.5, lon: -0.12, accuracyM: 5, tMs: Int64(start) * 1000),
                     WorkoutRoutePoint(lat: 51.501, lon: -0.12, accuracyM: 5, tMs: Int64(start + 60) * 1000)])
        XCTAssertThrowsError(try ExportWorkoutRouteIntent.shareable(route))
    }

    // MARK: B05 same-day reports keep their own results

    /// Two reports of one date: each marker links to the report that lists it, not the first of its date; a
    /// result no report lists goes to the date's legacy report.
    @MainActor
    func testEachResultLinksToItsOwnReport() {
        let blood = NoopLabReports.Report(day: "2026-12-01", folder: UUID().uuidString, pages: [], markers: ["hb-1", "ferritin-1"])
        let ecg = NoopLabReports.Report(day: "2026-12-01", folder: UUID().uuidString, pages: [], markers: ["qtc-1"])
        let legacy = NoopLabReports.Report(day: "2026-12-01", folder: LabReportFolders.legacyId, pages: [], markers: nil)
        let owners = NoopLabReports.Owners([ecg, blood, legacy])
        XCTAssertEqual(owners.report(id: "hb-1", day: "2026-12-01")?.id, blood.id)
        XCTAssertEqual(owners.report(id: "qtc-1", day: "2026-12-01")?.id, ecg.id)
        XCTAssertEqual(owners.report(id: "old-1", day: "2026-12-01")?.id, legacy.id)
        XCTAssertNil(NoopLabReports.Owners([ecg, blood]).report(id: "old-1", day: "2026-12-01"))
    }

    // MARK: Find Food takes the amount on screen

    func testTheTypedAmountPicksTheServings() {
        XCTAssertEqual(MealReader.servings(said: "2 bars", gramsPerServing: 50), 2)
        XCTAssertEqual(MealReader.servings(said: "100g bar", gramsPerServing: 50), 2)
        XCTAssertNil(MealReader.servings(said: "bar", gramsPerServing: 50))
    }
}
