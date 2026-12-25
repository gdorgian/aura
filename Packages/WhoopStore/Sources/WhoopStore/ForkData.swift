import Foundation
import GRDB

/// Data another Noop app keeps in its own tables, carried into Aura's: Forge's food log becomes Aura meals
/// (a day-log row and what it held, the way Aura logs food itself) and its weight entries become weigh-ins.
/// Runs inside a merge with the backup attached as `bak`; every id is prefixed, so bringing the same backup
/// in twice adds nothing.
enum ForkData {
    /// The source Aura's day log and logged food are kept under (`LogBook.deviceId`).
    static let logDevice = "noop-log"

    /// Forge's nutrient keys, in Aura's names. Units match (µg is Aura's mcg; a gram of water is a millilitre).
    static let nutrients: [String: Nutrient] = [
        "energy_kcal": .energy, "protein_g": .protein, "carbs_g": .carbs, "fat_g": .fat, "fiber_g": .fiber,
        "sugar_g": .sugar, "sat_fat_g": .saturatedFat, "mono_fat_g": .monoFat, "poly_fat_g": .polyFat,
        "alcohol_g": .alcohol, "water_g": .water, "cholesterol_mg": .cholesterol, "sodium_mg": .sodium,
        "potassium_mg": .potassium, "calcium_mg": .calcium, "magnesium_mg": .magnesium, "phosphorus_mg": .phosphorus,
        "iron_mg": .iron, "zinc_mg": .zinc, "iodine_ug": .iodine, "copper_mg": .copper, "manganese_mg": .manganese,
        "vitamin_a_ug": .vitaminA, "vitamin_d_ug": .vitaminD, "vitamin_e_mg": .vitaminE, "vitamin_k_ug": .vitaminK,
        "thiamin_mg": .thiamin, "riboflavin_mg": .riboflavin, "niacin_mg": .niacin, "vitamin_b6_mg": .vitaminB6,
        "folate_ug": .folate, "vitamin_b12_ug": .vitaminB12, "vitamin_c_mg": .vitaminC,
        "pantothenic_mg": .pantothenicAcid, "biotin_ug": .biotin,
    ]

    /// Carries what it can and returns the labels (as in `BackupMerge.skippedLabels`) it carried.
    static func translate(_ db: Database) throws -> Set<String> {
        var carried = Set<String>()
        if try carryFood(db) { carried.insert("Food log") }
        if try carryWeights(db) { carried.insert("Weight entries") }
        if try carryTraining(db) { carried.insert("Workouts") }
        if try carryPlans(db) { carried.insert("Training plans") }
        return carried
    }

    private static func exists(_ table: String, in schema: String, _ db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT 1 FROM \(schema).sqlite_master WHERE type = 'table' AND name = ?",
                          arguments: [table]) ?? false
    }

    /// Whether the backup's table has every column this carry reads. If the other app reshapes a table,
    /// it is left out and listed as not brought in, instead of failing the whole import.
    private static func backupTable(_ table: String, has columns: Set<String>, _ db: Database) throws -> Bool {
        guard try exists(table, in: "bak", db) else { return false }
        let found = Set(try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info(?, 'bak')", arguments: [table]))
        return columns.isSubset(of: found)
    }

    private static func carryFood(_ db: Database) throws -> Bool {
        guard try backupTable("foodLogEntry", has: ["id", "loggedAt", "day", "name", "brand", "grams", "portionLabel", "totals"], db),
              try exists("foodLog", in: "main", db),
              try exists("logEntry", in: "main", db) else { return false }
        let now = Int(Date().timeIntervalSince1970)
        let rows = try Row.fetchAll(db, sql: """
            SELECT id, loggedAt, day, name, brand, grams, portionLabel, totals FROM bak.foodLogEntry
            """)
        for row in rows {
            let id = "m-food-forge-" + (row["id"] as String)
            let name: String = row["name"]
            var values: [Nutrient: Double] = [:]
            if let json: String = row["totals"], let raw = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] {
                for (key, value) in raw {
                    if let n = nutrients[key], let number = (value as? NSNumber)?.doubleValue { values[n] = number }
                }
            }
            let food = Nutrients(values)
            try db.execute(sql: """
                INSERT OR IGNORE INTO main.logEntry (id, deviceId, item, day, start, amount, unit, source, note, createdAt)
                VALUES (?, ?, 'food', ?, ?, ?, 'kcal', 'migration', ?, ?)
                """, arguments: [id, logDevice, row["day"] as String, row["loggedAt"] as Int,
                                 (food[.energy] ?? 0).rounded(), name, now])
            try db.execute(sql: """
                INSERT OR IGNORE INTO main.foodLog (id, deviceId, name, brand, serving, servings, grams, source, nutrients, createdAt)
                VALUES (?, ?, ?, ?, ?, 1, ?, 'copy', ?, ?)
                """, arguments: [id, logDevice, name, row["brand"] as String?, row["portionLabel"] as String?,
                                 row["grams"] as Double?, food.json, row["loggedAt"] as Int])
        }
        return !rows.isEmpty
    }

    /// The record's active device, under which Aura keeps its own weigh-ins and lift sessions (`repo.deviceId`).
    private static func activeDevice(_ db: Database) throws -> String {
        try String.fetchOne(db, sql: DeviceRegistryStore.activeDeviceIdSQL.replacingOccurrences(
            of: "FROM pairedDevice", with: "FROM main.pairedDevice")) ?? DeviceRegistryStore.legacyWhoopId
    }

    /// The summary row Fitness lists for a strength session, as `LiftingImporter` and Hevy write it.
    static let liftingSource = "lifting"
    static let liftingSport = "Strength Training"

    /// Forge's own workout log (its "native training") as Aura lift sessions: each finished workout with its
    /// completed sets, named by the exercise, and the strength row Fitness shows. Plans and schedules have no
    /// place in Aura's log and stay behind.
    private static func carryTraining(_ db: Database) throws -> Bool {
        guard try backupTable("trainingWorkoutNative", has: ["id", "title", "startedAtTs", "endedAtTs", "sessionRPE", "note"], db),
              try backupTable("trainingWorkoutExercise", has: ["id", "workoutId", "idx", "exerciseId", "restSeconds"], db),
              try backupTable("trainingWorkoutSet", has: ["id", "workoutExerciseId", "idx", "phase", "weightKg", "reps",
                                                          "effortScale", "effortValue", "isCompleted"], db),
              try exists("liftSession", in: "main", db), try exists("liftSet", in: "main", db) else { return false }
        let device = try activeDevice(db)
        let hasDefinitions = try backupTable("trainingExerciseDefinition", has: ["id", "title", "primaryMuscleId"], db)
        let workouts = try Row.fetchAll(db, sql: """
            SELECT id, title, startedAtTs, endedAtTs, sessionRPE, note FROM bak.trainingWorkoutNative
            WHERE endedAtTs > startedAtTs
            """)
        for w in workouts {
            let sessionId = "forge-tw-" + (w["id"] as String)
            let title: String = w["title"]
            let start: Int = w["startedAtTs"], end: Int = w["endedAtTs"]
            let sets = try Row.fetchAll(db, sql: """
                SELECT s.id, s.idx AS setIdx, s.phase, s.weightKg, s.reps, s.effortScale, s.effortValue,
                       e.idx AS exIdx, e.exerciseId, e.restSeconds\(hasDefinitions ? ", d.title AS name, d.primaryMuscleId AS muscle" : "")
                FROM bak.trainingWorkoutSet s
                JOIN bak.trainingWorkoutExercise e ON e.id = s.workoutExerciseId
                \(hasDefinitions ? "LEFT JOIN bak.trainingExerciseDefinition d ON d.id = e.exerciseId" : "")
                WHERE e.workoutId = ? AND s.isCompleted = 1
                ORDER BY e.idx, s.idx
                """, arguments: [w["id"] as String])
            guard !sets.isEmpty else { continue }
            try db.execute(sql: """
                INSERT OR IGNORE INTO main.liftSession (id, deviceId, startTs, endTs, sport, programName, sessionRpe, note)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [sessionId, device, start, end, liftingSport, title, w["sessionRPE"] as Double?,
                                 (["From Forge", w["note"] as String?].compactMap { $0 }).joined(separator: " · ")])
            var exercises = Set<String>()
            for set in sets {
                let name = (set["name"] as String?) ?? (set["exerciseId"] as String)
                exercises.insert(name)
                let rpe: Double? = (set["effortScale"] as String?)?.lowercased() == "rpe" ? set["effortValue"] : nil
                try db.execute(sql: """
                    INSERT OR IGNORE INTO main.liftSet (id, deviceId, sessionId, ord, exercise, primaryMuscle, setIndex,
                                                        weightKg, reps, rpe, isWarmup, restSec)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, arguments: ["forge-ts-" + (set["id"] as String), device, sessionId, set["exIdx"] as Int, name,
                                     set["muscle"] as String?, set["setIdx"] as Int, set["weightKg"] as Double?,
                                     set["reps"] as Int?, rpe, (set["phase"] as String) == "warmup",
                                     set["restSeconds"] as Int?])
            }
            let working = sets.filter { ($0["phase"] as String) != "warmup" }.count
            let note = "\(title): Strength · \(working) set\(working == 1 ? "" : "s") · \(exercises.count) exercise\(exercises.count == 1 ? "" : "s")"
            try db.execute(sql: """
                INSERT OR IGNORE INTO main.workout (deviceId, startTs, endTs, sport, source, durationS, notes)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """, arguments: [liftingSource, start, end, liftingSport, liftingSource, Double(end - start), note])
        }
        return !workouts.isEmpty
    }

    /// Forge's routines as Aura programs: each exercise with its target sets, rep range, weight and rest, read
    /// from Forge's per-set plan. Aura has no multi-week block or weekly schedule, so a Forge program's name and
    /// its training days are written into the note of each routine it schedules.
    private static func carryPlans(_ db: Database) throws -> Bool {
        guard try backupTable("trainingRoutineNative", has: ["id", "title", "notes", "createdAtTs", "updatedAtTs"], db),
              try backupTable("trainingRoutineExercise", has: ["id", "routineId", "idx", "exerciseId", "restSeconds", "note"], db),
              try exists("liftProgram", in: "main", db), try exists("liftProgramItem", in: "main", db) else { return false }
        let device = try activeDevice(db)
        let hasDefinitions = try backupTable("trainingExerciseDefinition", has: ["id", "title"], db)
        let hasSetPlans = try backupTable("trainingRoutineSetPlan",
                                          has: ["routineExerciseId", "phase", "targetWeightKg", "repsMin", "repsMax"], db)
        // Which program schedules a routine, and on which weekdays (Forge counts 1 = Sunday, as Calendar does).
        var scheduled: [String: (program: String, days: Set<Int>)] = [:]
        if try backupTable("trainingProgram", has: ["id", "title"], db),
           try backupTable("trainingSchedule", has: ["programId", "weekday", "routineId"], db) {
            for row in try Row.fetchAll(db, sql: """
                SELECT s.routineId, s.weekday, p.title FROM bak.trainingSchedule s
                JOIN bak.trainingProgram p ON p.id = s.programId
                """) {
                let id: String = row["routineId"]
                var entry = scheduled[id] ?? (row["title"] as String, [])
                entry.days.insert(row["weekday"] as Int)
                scheduled[id] = entry
            }
        }
        let weekdayNames = Calendar(identifier: .gregorian).shortWeekdaySymbols
        let routines = try Row.fetchAll(db, sql: "SELECT id, title, notes, createdAtTs, updatedAtTs FROM bak.trainingRoutineNative")
        for r in routines {
            let routineId: String = r["id"]
            let programId = "forge-tr-" + routineId
            var note = (r["notes"] as String?).flatMap { $0.isEmpty ? nil : $0 }
            if let plan = scheduled[routineId] {
                let days = plan.days.sorted().compactMap { (1...7).contains($0) ? weekdayNames[$0 - 1] : nil }
                let line = "Part of \(plan.program)" + (days.isEmpty ? "" : " · " + days.joined(separator: ", "))
                note = [note, line].compactMap { $0 }.joined(separator: "\n")
            }
            try db.execute(sql: """
                INSERT OR IGNORE INTO main.liftProgram (id, deviceId, name, note, createdAt, updatedAt)
                VALUES (?, ?, ?, ?, ?, ?)
                """, arguments: [programId, device, r["title"] as String, note, r["createdAtTs"] as Int, r["updatedAtTs"] as Int])
            let exercises = try Row.fetchAll(db, sql: """
                SELECT e.id, e.idx, e.exerciseId, e.restSeconds, e.note\(hasDefinitions ? ", d.title AS name" : "")
                FROM bak.trainingRoutineExercise e
                \(hasDefinitions ? "LEFT JOIN bak.trainingExerciseDefinition d ON d.id = e.exerciseId" : "")
                WHERE e.routineId = ? ORDER BY e.idx
                """, arguments: [routineId])
            for e in exercises {
                let exerciseRowId: String = e["id"]
                var sets: Int?, low: Int?, high: Int?, weight: Double?
                if hasSetPlans {
                    let plan = try Row.fetchOne(db, sql: """
                        SELECT COUNT(*) AS n, MIN(repsMin) AS lo, MAX(repsMax) AS hi, MAX(targetWeightKg) AS kg
                        FROM bak.trainingRoutineSetPlan WHERE routineExerciseId = ? AND phase <> 'warmup'
                        """, arguments: [exerciseRowId])
                    sets = (plan?["n"] as Int?).flatMap { $0 > 0 ? $0 : nil }
                    low = plan?["lo"]; high = plan?["hi"]; weight = plan?["kg"]
                }
                try db.execute(sql: """
                    INSERT OR IGNORE INTO main.liftProgramItem (id, deviceId, programId, ord, exercise, targetSets,
                                                                targetRepsLow, targetRepsHigh, targetWeightKg, restSec, note)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, arguments: ["forge-tre-" + exerciseRowId, device, programId, e["idx"] as Int,
                                     (e["name"] as String?) ?? (e["exerciseId"] as String), sets, low ?? high, high ?? low,
                                     weight, e["restSeconds"] as Int?, e["note"] as String?])
            }
        }
        return !routines.isEmpty
    }

    private static func carryWeights(_ db: Database) throws -> Bool {
        guard try backupTable("bodyWeightEntry", has: ["id", "takenAt", "weightKg", "note"], db),
              try exists("bodyMeasurement", in: "main", db) else { return false }
        let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM bak.bodyWeightEntry") ?? 0
        // Weigh-ins are read under the record's active device (`repo.deviceId`), as Aura saves its own.
        let device = try activeDevice(db)
        try db.execute(sql: """
            INSERT OR IGNORE INTO main.bodyMeasurement (id, deviceId, ts, kind, value, note)
            SELECT 'forge-weight-' || id, ?, takenAt, 'weight', weightKg, note FROM bak.bodyWeightEntry
            WHERE weightKg > 0
            """, arguments: [device])
        return count > 0
    }
}
