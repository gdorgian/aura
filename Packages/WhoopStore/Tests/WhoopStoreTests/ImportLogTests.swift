import XCTest
import GRDB
@testable import WhoopStore

/// Every import is written down, and undo removes exactly what it added: never a row the record already
/// had, never a row the strap wrote at the same moment.
final class ImportLogTests: XCTestCase {
    private var paths: [String] = []

    override func tearDown() {
        for path in paths { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + s) } }
        paths = []
    }

    private func makeStore(_ sql: String) async throws -> String {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("noop-log-\(UUID().uuidString).sqlite").path
        paths.append(path)
        _ = try await WhoopStore(path: path)
        if !sql.isEmpty { try write(path) { try $0.execute(sql: sql) } }
        return path
    }

    private static func utcDay(_ day: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"
        return f.date(from: day)!
    }

    private func value<T: DatabaseValueConvertible>(_ sql: String, at path: String) throws -> T? {
        try DatabaseQueue(path: path).read { try T.fetchOne($0, sql: sql) }
    }

    // Plain functions, so GRDB's synchronous calls are the ones chosen.
    private func write<T>(_ path: String, _ block: (Database) throws -> T) throws -> T {
        try DatabaseQueue(path: path).write(block)
    }

    private func read<T>(_ path: String, _ block: (Database) throws -> T) throws -> T {
        try DatabaseQueue(path: path).read(block)
    }

    func testUndoRemovesOnlyTheImportsRowsNotTheStrapsOrEarlierOnes() async throws {
        let path = try await makeStore("""
            INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('garmin-import', 1, 50), ('my-whoop', 2, 60);
            """)
        let batch = try write(path) { db -> ImportLog.Batch in
            let before = try ImportLog.watermarks(db)
            // The import's rows, with a strap sample landing between them.
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('garmin-import', 10, 70)")
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', 11, 61)")
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('garmin-import', 12, 72)")
            try db.execute(sql: "INSERT INTO dailyMetric (deviceId, day, restingHr) VALUES ('garmin-import', '2026-11-01', 55)")
            return try ImportLog.record(db, kind: .file, source: "Garmin", fileName: "garmin.zip",
                                        before: before, deviceIds: ["garmin-import"])
        }
        XCTAssertEqual(batch.counts.heartRate, 2, "the strap's sample is not the import's")
        XCTAssertEqual(batch.counts.days, 1)

        let removed = try write(path) { try ImportLog.undo($0, batchId: batch.id) }

        XCTAssertEqual(removed, 3)
        XCTAssertEqual(try value("SELECT group_concat(ts) FROM hrSample WHERE deviceId = 'garmin-import'", at: path), "1",
                       "the Garmin sample from before the import stays")
        XCTAssertEqual(try value("SELECT group_concat(ts) FROM hrSample WHERE deviceId = 'my-whoop' ORDER BY ts", at: path), "2,11",
                       "every strap sample stays, including the one written during the import")
        let undoneAt = try read(path) { try ImportLog.batches($0) }.first?.undoneAt
        XCTAssertNotNil(undoneAt)
        let again = try write(path) { try ImportLog.undo($0, batchId: batch.id) }
        XCTAssertEqual(again, 0, "undo runs once")
    }

    func testAFileThatRepeatsEarlierDaysCountsThemAsRefreshed() async throws {
        let path = try await makeStore("""
            INSERT INTO dailyMetric (deviceId, day, restingHr) VALUES ('garmin-import', '2026-11-01', 55);
            """)
        let batch = try write(path) { db -> ImportLog.Batch in
            let before = try ImportLog.watermarks(db)
            // The importer upserts: the earlier day is updated in place, the new day is a new row.
            try db.execute(sql: """
                INSERT INTO dailyMetric (deviceId, day, restingHr) VALUES ('garmin-import', '2026-11-01', 57), ('garmin-import', '2026-11-02', 58)
                ON CONFLICT(deviceId, day) DO UPDATE SET restingHr = excluded.restingHr
                """)
            let file = Self.utcDay("2026-11-01")...Self.utcDay("2026-11-02").addingTimeInterval(86_399)
            return try ImportLog.record(db, kind: .file, source: "Garmin", fileName: nil, before: before,
                                        deviceIds: ["garmin-import"], fileSpan: file)
        }
        XCTAssertEqual(batch.counts.days, 1, "only the new day was added")
        XCTAssertEqual(batch.alreadyHere, 1, "the day an earlier Garmin import had is counted as refreshed")
    }

    func testAnImportUnderTheStrapsIdClaimsOnlyItsSummaryTables() async throws {
        let path = try await makeStore("")
        let batch = try write(path) { db -> ImportLog.Batch in
            let before = try ImportLog.watermarks(db)
            try db.execute(sql: "INSERT INTO dailyMetric (deviceId, day, recovery) VALUES ('my-whoop', '2026-10-01', 70)")
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', 5, 58)")   // the strap, live
            return try ImportLog.record(db, kind: .file, source: "WHOOP export", fileName: nil, before: before,
                                        deviceIds: ["my-whoop"], onlyTables: ImportLog.summaryTables)
        }
        _ = try write(path) { try ImportLog.undo($0, batchId: batch.id) }
        XCTAssertEqual(try value("SELECT COUNT(*) FROM dailyMetric WHERE deviceId = 'my-whoop'", at: path), 0)
        XCTAssertEqual(try value("SELECT COUNT(*) FROM hrSample WHERE deviceId = 'my-whoop'", at: path), 1)
    }

    func testABackupMergeIsLoggedWithWhatWasAlreadyHereAndWhatHadNoPlace() async throws {
        let store = try await makeStore("INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', 1, 60);")
        let backup = try await makeStore("""
            INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', 1, 99), ('my-whoop', 3, 63);
            CREATE TABLE foodLogEntry (id TEXT PRIMARY KEY); INSERT INTO foodLogEntry VALUES ('f');
            CREATE TABLE internalCache (id TEXT PRIMARY KEY); INSERT INTO internalCache VALUES ('x');
            """)

        let summary = try BackupMerge.merge(into: store, from: backup, source: "Forge backup", fileName: "b.noopbak")

        let batch = try XCTUnwrap(summary.batch)
        XCTAssertEqual(batch.source, "Forge backup")
        XCTAssertEqual(batch.counts.heartRate, 1)
        XCTAssertGreaterThanOrEqual(batch.alreadyHere, 1, "the shared sample was kept, not replaced")
        XCTAssertEqual(batch.skipped, ["Food log"], "only tables a person would recognise are named")
        let logged = try read(store) { try ImportLog.batches($0) }.count
        XCTAssertEqual(logged, 1)

        _ = try write(store) { try ImportLog.undo($0, batchId: batch.id) }
        XCTAssertEqual(try value("SELECT group_concat(ts) FROM hrSample", at: store), "1", "only the record's own sample is left")
    }

    func testForgeFoodAndWeightsBecomeAuraMealsAndWeighIns() async throws {
        let store = try await makeStore("")
        // Forge's own tables, as its migrations create them.
        let backup = try await makeStore("""
            CREATE TABLE foodLogEntry (id TEXT NOT NULL PRIMARY KEY, loggedAt INTEGER NOT NULL, day TEXT NOT NULL, meal TEXT,
                foodId TEXT, name TEXT NOT NULL, brand TEXT, grams DOUBLE, portionLabel TEXT, per100g TEXT, totals TEXT NOT NULL,
                origin TEXT NOT NULL, recipeId TEXT, healthId TEXT, createdAt INTEGER NOT NULL, updatedAt INTEGER NOT NULL, estimatedKeys TEXT);
            INSERT INTO foodLogEntry (id, loggedAt, day, name, grams, portionLabel, totals, origin, createdAt, updatedAt)
                VALUES ('e1', 1764400000, '2026-11-29', 'Greek yogurt', 170, '1 cup',
                        '{"energy_kcal":146,"protein_g":20,"carbs_g":8,"fat_g":4,"vitamin_b12_ug":1.3}', 'search', 0, 0);
            CREATE TABLE bodyWeightEntry (id TEXT PRIMARY KEY, deviceId TEXT NOT NULL, day TEXT NOT NULL, takenAt INTEGER NOT NULL,
                weightKg DOUBLE NOT NULL, source TEXT NOT NULL, note TEXT);
            INSERT INTO bodyWeightEntry VALUES ('w1', 'my-whoop', '2026-11-29', 1764390000, 82.4, 'manual', NULL);
            """)

        let summary = try BackupMerge.merge(into: store, from: backup, source: "Forge backup")

        XCTAssertFalse(summary.skipped.contains("Food log"))
        XCTAssertFalse(summary.skipped.contains("Weight entries"))
        XCTAssertEqual(try value("SELECT amount FROM logEntry WHERE item = 'food' AND day = '2026-11-29'", at: store), 146.0)
        let nutrients: String? = try value("SELECT nutrients FROM foodLog WHERE name = 'Greek yogurt'", at: store)
        let food = Nutrients(json: nutrients)
        XCTAssertEqual(food[.protein], 20)
        XCTAssertEqual(food[.vitaminB12], 1.3)
        XCTAssertEqual(try value("SELECT value FROM bodyMeasurement WHERE kind = 'weight'", at: store), 82.4)
        XCTAssertEqual(try value("SELECT deviceId FROM bodyMeasurement WHERE kind = 'weight'", at: store), "my-whoop",
                       "weigh-ins live under the active device, where Aura's weight screens read them")

        let again = try BackupMerge.merge(into: store, from: backup, source: "Forge backup")
        XCTAssertEqual(again.batch?.counts.total, 0, "the same backup twice adds nothing")
    }

    func testForgeWorkoutsBecomeAuraLiftSessionsAndPlansStayListed() async throws {
        let store = try await makeStore("")
        let backup = try await makeStore("""
            CREATE TABLE trainingWorkoutNative (id TEXT PRIMARY KEY, title TEXT NOT NULL, startedAtTs INTEGER NOT NULL,
                endedAtTs INTEGER NOT NULL, plannedDay TEXT NOT NULL, routineIdsJSON TEXT NOT NULL, trackerJSON TEXT,
                sessionRPE DOUBLE, note TEXT, source TEXT NOT NULL);
            CREATE TABLE trainingWorkoutExercise (id TEXT PRIMARY KEY, workoutId TEXT NOT NULL, idx INTEGER NOT NULL,
                exerciseId TEXT NOT NULL, routineId TEXT, restSeconds INTEGER NOT NULL, supersetId TEXT,
                excludeFromProgression BOOLEAN NOT NULL, note TEXT);
            CREATE TABLE trainingWorkoutSet (id TEXT PRIMARY KEY, workoutExerciseId TEXT NOT NULL, idx INTEGER NOT NULL,
                phase TEXT NOT NULL, intensifier TEXT NOT NULL, weightKg DOUBLE, reps INTEGER, leftReps INTEGER,
                rightReps INTEGER, durationS INTEGER, distanceM DOUBLE, effortScale TEXT, effortValue DOUBLE,
                isCompleted BOOLEAN NOT NULL);
            CREATE TABLE trainingExerciseDefinition (id TEXT PRIMARY KEY, title TEXT NOT NULL, mode TEXT NOT NULL,
                primaryMuscleId TEXT, secondaryMuscleIdsJSON TEXT NOT NULL, equipmentIdsJSON TEXT NOT NULL,
                instructionsJSON TEXT NOT NULL, isUnilateral BOOLEAN NOT NULL, source TEXT NOT NULL, sourceId TEXT,
                mediaId TEXT, updatedAtTs INTEGER NOT NULL);
            CREATE TABLE trainingProgram (id TEXT PRIMARY KEY); INSERT INTO trainingProgram VALUES ('p');
            INSERT INTO trainingExerciseDefinition VALUES ('squat', 'Back Squat', 'weight', 'quads', '[]', '[]', '[]', 0, 'built-in', NULL, NULL, 0);
            INSERT INTO trainingWorkoutNative VALUES ('w1', 'Leg day', 1764400000, 1764403600, '2026-11-29', '[]', NULL, 8, NULL, 'forge');
            INSERT INTO trainingWorkoutExercise VALUES ('e1', 'w1', 0, 'squat', NULL, 120, NULL, 0, NULL);
            INSERT INTO trainingWorkoutSet VALUES ('s0', 'e1', 0, 'warmup', 'normal', 60, 8, NULL, NULL, NULL, NULL, NULL, NULL, 1);
            INSERT INTO trainingWorkoutSet VALUES ('s1', 'e1', 1, 'working', 'normal', 100, 5, NULL, NULL, NULL, NULL, 'rpe', 8.5, 1);
            INSERT INTO trainingWorkoutSet VALUES ('s2', 'e1', 2, 'working', 'normal', 100, 5, NULL, NULL, NULL, NULL, NULL, NULL, 0);
            """)

        let summary = try BackupMerge.merge(into: store, from: backup, source: "Forge backup")

        XCTAssertFalse(summary.skipped.contains("Workouts"))
        XCTAssertTrue(summary.skipped.contains("Training plans"), "plans have no place in Aura's log yet")
        XCTAssertEqual(try value("SELECT programName FROM liftSession", at: store), "Leg day")
        XCTAssertEqual(try value("SELECT COUNT(*) FROM liftSet", at: store), 2, "only completed sets")
        XCTAssertEqual(try value("SELECT rpe FROM liftSet WHERE isWarmup = 0", at: store), 8.5)
        XCTAssertEqual(try value("SELECT exercise FROM liftSet LIMIT 1", at: store), "Back Squat")
        XCTAssertEqual(try value("SELECT notes FROM workout WHERE deviceId = 'lifting'", at: store),
                       "Leg day: Strength · 1 set · 1 exercise")
    }

    func testForgeRoutinesBecomeAuraProgramsWithTheirTargetsAndDays() async throws {
        let store = try await makeStore("")
        let backup = try await makeStore("""
            CREATE TABLE trainingRoutineNative (id TEXT PRIMARY KEY, title TEXT NOT NULL, notes TEXT,
                defaultProgressionJSON TEXT NOT NULL, excludeFromProgression BOOLEAN NOT NULL,
                createdAtTs INTEGER NOT NULL, updatedAtTs INTEGER NOT NULL);
            CREATE TABLE trainingRoutineExercise (id TEXT PRIMARY KEY, routineId TEXT NOT NULL, idx INTEGER NOT NULL,
                exerciseId TEXT NOT NULL, restSeconds INTEGER NOT NULL, supersetId TEXT, progressionJSON TEXT,
                barWeightKg DOUBLE, note TEXT);
            CREATE TABLE trainingRoutineSetPlan (id TEXT PRIMARY KEY, routineExerciseId TEXT NOT NULL, idx INTEGER NOT NULL,
                phase TEXT NOT NULL, intensifier TEXT NOT NULL, targetWeightKg DOUBLE, repsMin INTEGER, repsMax INTEGER,
                targetDurationS INTEGER, targetDistanceM DOUBLE);
            CREATE TABLE trainingExerciseDefinition (id TEXT PRIMARY KEY, title TEXT NOT NULL);
            CREATE TABLE trainingProgram (id TEXT PRIMARY KEY, title TEXT NOT NULL);
            CREATE TABLE trainingSchedule (programId TEXT NOT NULL, weekday INTEGER NOT NULL, idx INTEGER NOT NULL,
                routineId TEXT NOT NULL, PRIMARY KEY (programId, weekday, idx));
            INSERT INTO trainingExerciseDefinition VALUES ('bench', 'Bench Press');
            INSERT INTO trainingRoutineNative VALUES ('r1', 'Push A', NULL, '{}', 0, 100, 200);
            INSERT INTO trainingRoutineExercise VALUES ('re1', 'r1', 0, 'bench', 150, NULL, NULL, 20, 'pause at chest');
            INSERT INTO trainingRoutineSetPlan VALUES ('p0', 're1', 0, 'warmup', 'normal', 40, 10, 10, NULL, NULL);
            INSERT INTO trainingRoutineSetPlan VALUES ('p1', 're1', 1, 'working', 'normal', 80, 6, 8, NULL, NULL);
            INSERT INTO trainingRoutineSetPlan VALUES ('p2', 're1', 2, 'working', 'normal', 80, 6, 8, NULL, NULL);
            INSERT INTO trainingProgram VALUES ('pr', 'Strength Block');
            INSERT INTO trainingSchedule VALUES ('pr', 2, 0, 'r1'), ('pr', 5, 0, 'r1');
            """)

        let summary = try BackupMerge.merge(into: store, from: backup, source: "Forge backup")

        XCTAssertFalse(summary.skipped.contains("Training plans"))
        XCTAssertEqual(try value("SELECT name FROM liftProgram", at: store), "Push A")
        XCTAssertEqual(try value("SELECT note FROM liftProgram", at: store), "Part of Strength Block · Mon, Thu")
        XCTAssertEqual(try value("SELECT exercise FROM liftProgramItem", at: store), "Bench Press")
        XCTAssertEqual(try value("SELECT targetSets FROM liftProgramItem", at: store), 2, "warm-ups are not target sets")
        XCTAssertEqual(try value("SELECT targetRepsLow || '-' || targetRepsHigh FROM liftProgramItem", at: store), "6-8")
        XCTAssertEqual(try value("SELECT targetWeightKg FROM liftProgramItem", at: store), 80.0)
        XCTAssertEqual(try value("SELECT restSec FROM liftProgramItem", at: store), 150)
    }

    func testForgeEcgReadingsMergeWithTheirTraceAndLeaveWithUndo() async throws {
        let store = try await makeStore("")
        // Forge keeps the same two tables (its v77), so a backup carries them as Aura's own.
        let backup = try await makeStore("""
            INSERT INTO ecgReading (id, deviceId, wrist, startTs, endTs, resultCode, category, averageHr,
                unreadableMask, interruptions, sampleCount, missingSegments, status)
            VALUES ('e1', 'my-whoop', 'left', 1795950000, 1795950030, 1, 'sinusRhythm', 64, 0, 0, 4, 1, 'completed');
            INSERT INTO ecgReadingPacket (readingId, position, sequence, isPlaceholder, samples) VALUES
                ('e1', 0, 10, 0, X'0A00F6FF'), ('e1', 1, 11, 1, X''), ('e1', 2, 13, 0, X'64009CFF');
            """)

        let summary = try BackupMerge.merge(into: store, from: backup, source: "Forge backup")

        let st = try await WhoopStore(path: store)
        let readings = try await st.ecgReadings()
        XCTAssertEqual(readings.map(\.category), ["sinusRhythm"])
        let trace = try await st.ecgTrace(readingId: "e1")
        XCTAssertEqual(trace, [[10, -10], [100, -100]], "the missing packet stays a gap")

        _ = try write(store) { try ImportLog.undo($0, batchId: summary.batch!.id) }
        XCTAssertEqual(try value("SELECT COUNT(*) FROM ecgReading", at: store), 0)
        XCTAssertEqual(try value("SELECT COUNT(*) FROM ecgReadingPacket", at: store), 0, "the trace goes with its reading")
    }

    func testTheLogNeverTravelsInABackup() async throws {
        let store = try await makeStore("")
        let backup = try await makeStore("""
            INSERT INTO importBatch (id, kind, source, createdAt, deviceIds, counts) VALUES ('old', 'file', 'Garmin', 0, '[]', '{}');
            """)
        _ = try BackupMerge.merge(into: store, from: backup)
        let sources = try read(store) { try ImportLog.batches($0) }.map(\.source)
        XCTAssertEqual(sources, ["Noop backup"], "the backup's own log stays behind; its rowids mean nothing here")
    }
}
