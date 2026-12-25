import Foundation

// MARK: - OpenGym training history (CSV)
//
// OpenGym (an open-source gym tracker) exports its history as one row per completed set, with these
// columns (Settings › Data › Export as CSV, read from its published format; no OpenGym code here):
//
//   date, start_time, end_time, workout, workout_note, exercise, exercise_id, body_part, superset_id,
//   set, set_type, side, weight, unit, reps, rpe, rir, distance_km, seconds, incline, note, set_note
//
// - Times are zoneless local wall clock ("2026-11-10 18:30"), read in the device zone like Hevy's.
// - `weight` is in `unit` ("kg" or "lb"), per row.
// - `set_type` is warmup, normal, failure or drop; a drop-set's drops follow as rows of their own under
//   the same set number.
// - A per-side set is two rows, `side` L and R, under one set number. Aura logs a set once, so the two
//   become one set: the heavier side, then the one with more reps (the heaviest-set rule Aura uses).
// - A timed hold has `seconds` and no reps; a cardio row has `distance_km` / `seconds` and no weight or
//   reps. Aura's lift sets have no duration, so a hold keeps no time and a cardio row is skipped.
// - `exercise_id` is an ExerciseDB number, the ids Aura's catalogue is keyed by (`exdb:<id>`), so the
//   app can file the set under its own exercise; the English `exercise` name is the fallback.

public enum OpenGymExport {

    /// Whether `data` is an OpenGym history CSV: its header names the columns only OpenGym writes together.
    public static func isHistoryCSV(_ data: Data) -> Bool {
        let head = String(decoding: BOM.stripUTF8(data).prefix(2048), as: UTF8.self)
        let first = head.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let keys = Set(first.split(separator: ",").map { HeaderNorm.normalize(String($0)) })
        return ["workout", "exercise_id", "set_type", "unit", "seconds"].allSatisfy(keys.contains)
    }

    /// Every OpenGym workout with its sets, oldest first, in the shape the Hevy CSV import stores.
    public static func workouts(data: Data, zone: TimeZone = .current) -> (workouts: [HevyCSVWorkout], skipped: Int) {
        let table = CSVTable(data: data)
        var order: [String] = []
        var byKey: [String: HevyCSVWorkout] = [:]
        /// One set number of one exercise in one workout, while its rows are read.
        var sides: [String: Int] = [:]   // "workout|exercise|set number" → where its first side went
        var skipped = 0

        for row in table.rows {
            guard let startRaw = row.cell("start_time"),
                  let start = LiftingImporter.parseDate(startRaw, zone: zone) else { skipped += 1; continue }
            let title = text(row.cell("workout"))
            let key = "\(title ?? "")|\(startRaw)"
            if byKey[key] == nil {
                byKey[key] = HevyCSVWorkout(title: title, start: start, end: start, sets: [])
                order.append(key)
            }
            if let endRaw = row.cell("end_time"), let end = LiftingImporter.parseDate(endRaw, zone: zone), end > start {
                byKey[key]?.end = end
            }
            guard let exercise = text(row.cell("exercise")) else { skipped += 1; continue }
            let reps = LiftingImporter.boundedReps(row.double("reps"))
            let weight = row.double("weight").flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            let isLift = (reps ?? 0) > 0 || (weight ?? 0) > 0 || (row.double("seconds") ?? 0) > 0
            let isCardio = (row.double("distance_km") ?? 0) > 0 && (reps ?? 0) == 0
            guard isLift, !isCardio else { skipped += 1; continue }

            let pounds = row.cell("unit")?.lowercased().hasPrefix("lb") == true
            let type = (row.cell("set_type") ?? "normal").lowercased()
            let set = HevyCSVSet(
                exercise: exercise,
                weightKg: weight.map { pounds ? $0 * LiftingImporter.lbToKg : $0 },
                reps: (reps ?? 0) > 0 ? reps : nil,
                rpe: row.double("rpe").flatMap { $0.isFinite && $0 > 0 && $0 <= 10 ? $0 : nil },
                isWarmup: type == "warmup",
                // Hevy's tokens, so the import files a drop and a failure as it does Hevy's.
                setType: type == "drop" ? "dropset" : type,
                note: text(row.cell("note")),
                exerciseId: row.cell("exercise_id"))

            let side = row.cell("side")?.uppercased()
            if type != "drop", side == "L" || side == "R" {
                let setKey = "\(key)|\(row.cell("exercise_id") ?? exercise)|\(row.cell("set") ?? "")"
                if let index = sides.removeValue(forKey: setKey), let first = byKey[key]?.sets[index] {
                    if heavier(set, than: first) {
                        var merged = set
                        merged.note = first.note ?? set.note
                        byKey[key]?.sets[index] = merged
                    }
                    continue
                }
                sides[setKey] = byKey[key]?.sets.count ?? 0
            }
            byKey[key]?.sets.append(set)
        }
        let out = order.compactMap { byKey[$0] }.filter { !$0.sets.isEmpty }.sorted { $0.start < $1.start }
        return (out, skipped)
    }

    /// The import summary for the file: one session per workout, volume load from its working sets.
    public static func parse(data: Data, zone: TimeZone = .current) -> LiftingImportResult {
        let read = workouts(data: data, zone: zone)
        let sessions = read.workouts.map { w -> LiftingSession in
            let acc = LiftingImporter.HevyAccumulator(start: w.start, title: w.title, zone: zone)
            for s in w.sets {
                acc.add(exercise: s.exercise, setType: s.isWarmup ? "warmup" : s.setType, weightKg: s.weightKg, reps: s.reps)
            }
            var session = acc.session ?? LiftingSession(start: w.start, end: w.end, volumeLoadKg: 0, setCount: 0,
                                                        exerciseCount: 0, totalReps: 0, topSetKg: nil, title: w.title)
            session.end = w.end
            return session
        }.filter { $0.setCount > 0 }
        return LiftingImportResult(sessions: sessions, skipped: read.skipped,
                                   earliest: sessions.first?.start, latest: sessions.last?.start)
    }

    /// More weight wins; at equal weight, more reps.
    private static func heavier(_ a: HevyCSVSet, than b: HevyCSVSet) -> Bool {
        let (wa, wb) = (a.weightKg ?? -1, b.weightKg ?? -1)
        return wa != wb ? wa > wb : (a.reps ?? -1) > (b.reps ?? -1)
    }

    /// A text cell without the apostrophe OpenGym puts before a leading = + - @ (so a spreadsheet does not
    /// read it as a formula); nil when blank.
    private static func text(_ raw: String?) -> String? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if s.hasPrefix("'"), let next = s.dropFirst().first, "=+-@".contains(next) { s.removeFirst() }
        return s
    }
}
