import Foundation

// MARK: - Strong and FitNotes training history (CSV)
//
// Both apps export one row per set. Read from their published export formats; no code from either app.
//
// Strong (Settings › Export data):
//   Date, Workout Name, Duration, Exercise Name, Set Order, Weight, Reps, Distance, Seconds, Notes,
//   Workout Notes, RPE
//   - `Date` is the workout's zoneless local start ("2026-11-10 18:30:00"); `Duration` reads "1h 5m".
//   - `Weight` carries no unit: it is in the unit Strong was set to, which the caller passes in.
//   - `Set Order` is the set number, or "W" for a warm-up, "D" for a drop set and "F" for a failure set.
//   - Some locales write the file with `;` between fields and `,` as the decimal mark.
//
// FitNotes (Settings › Spreadsheet export):
//   Date, Exercise, Category, Weight (kgs) or Weight (lbs), Reps, Distance, Distance Unit, Time, Comment
//   - `Date` is a day with no time, so a day's sets are one workout, placed at noon local.
//   - The weight's unit is in its column name.
//
// Aura's lift sets have no duration, so a timed hold keeps no time, and a cardio row (distance, no
// reps or weight) is skipped, as the openGym import does.

public enum StrongFitNotesExport {
    public enum Format: Sendable, Equatable { case strong, fitNotes }

    /// Which of the two `data` is, from the columns only that app writes together; nil for neither.
    public static func detect(_ data: Data) -> Format? {
        let keys = Set(CSVTable(data: data).normalizedHeaders)
        if keys.contains("set_order"), keys.contains("exercise_name"), keys.contains("workout_name") { return .strong }
        if keys.contains("exercise"), keys.contains("category"), keys.contains("date"),
           keys.contains("weight_kgs") || keys.contains("weight_lbs") || keys.contains("weight") { return .fitNotes }
        return nil
    }

    /// Every workout in the file with its sets, oldest first, in the shape the Hevy CSV import stores.
    /// `strongWeightsInPounds` says which unit Strong's unitless `Weight` column is in.
    public static func workouts(data: Data, strongWeightsInPounds: Bool = false,
                                zone: TimeZone = .current) -> (workouts: [HevyCSVWorkout], skipped: Int) {
        switch detect(data) {
        case .strong: return strong(CSVTable(data: data), pounds: strongWeightsInPounds, zone: zone)
        case .fitNotes: return fitNotes(CSVTable(data: data), zone: zone)
        case nil: return ([], 0)
        }
    }

    /// The import summary: one session per workout, volume load from its working sets.
    public static func parse(data: Data, strongWeightsInPounds: Bool = false,
                             zone: TimeZone = .current) -> LiftingImportResult {
        let read = workouts(data: data, strongWeightsInPounds: strongWeightsInPounds, zone: zone)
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

    // MARK: Strong

    private static func strong(_ table: CSVTable, pounds: Bool, zone: TimeZone) -> ([HevyCSVWorkout], Int) {
        var order: [String] = []
        var byKey: [String: HevyCSVWorkout] = [:]
        var skipped = 0
        for row in table.rows {
            guard let startRaw = row.cell("date"), let start = LiftingImporter.parseDate(startRaw, zone: zone),
                  let exercise = row.cell("exercise_name") else { skipped += 1; continue }
            let title = row.cell("workout_name")
            let key = "\(title ?? "")|\(startRaw)"
            if byKey[key] == nil {
                let minutes = row.cell("duration").map(durationMinutes) ?? 0
                byKey[key] = HevyCSVWorkout(title: title, start: start,
                                            end: start.addingTimeInterval(Double(max(0, minutes)) * 60), sets: [])
                order.append(key)
            }
            let reps = LiftingImporter.boundedReps(number(row["reps"]))
            let weight = number(row["weight"]).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            guard (reps ?? 0) > 0 || (weight ?? 0) > 0 || (number(row["seconds"]) ?? 0) > 0,
                  !((number(row["distance"]) ?? 0) > 0 && (reps ?? 0) == 0) else { skipped += 1; continue }
            let marker = (row.cell("set_order") ?? "").uppercased()
            byKey[key]?.sets.append(HevyCSVSet(
                exercise: exercise,
                weightKg: weight.map { pounds ? $0 * LiftingImporter.lbToKg : $0 },
                reps: (reps ?? 0) > 0 ? reps : nil,
                rpe: number(row["rpe"]).flatMap { $0.isFinite && $0 > 0 && $0 <= 10 ? $0 : nil },
                isWarmup: marker == "W",
                setType: marker == "W" ? "warmup" : marker == "D" ? "dropset" : marker == "F" ? "failure" : "normal",
                note: row.cell("notes"),
                exerciseId: nil))
        }
        return finish(order, byKey, skipped)
    }

    /// "1h 5m", "45m", "50s" → whole minutes.
    static func durationMinutes(_ raw: String) -> Int {
        var minutes = 0.0
        for part in raw.lowercased().split(separator: " ") {
            let value = Double(part.filter { $0.isNumber || $0 == "." }) ?? 0
            if part.hasSuffix("h") { minutes += value * 60 } else if part.hasSuffix("m") { minutes += value }
            else if part.hasSuffix("s") { minutes += value / 60 }
        }
        return Int(minutes.rounded())
    }

    // MARK: FitNotes

    private static func fitNotes(_ table: CSVTable, zone: TimeZone) -> ([HevyCSVWorkout], Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.calendar = calendar
        day.timeZone = zone
        let pounds = table.normalizedHeaders.contains("weight_lbs")
        var order: [String] = []
        var byKey: [String: HevyCSVWorkout] = [:]
        var skipped = 0
        for row in table.rows {
            guard let dayRaw = row.cell("date"), let exercise = row.cell("exercise"),
                  let date = ["yyyy-MM-dd", "dd/MM/yyyy", "MM/dd/yyyy"].lazy.compactMap({ format -> Date? in
                      day.dateFormat = format; return day.date(from: dayRaw)
                  }).first,
                  let start = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) else { skipped += 1; continue }
            if byKey[dayRaw] == nil {
                byKey[dayRaw] = HevyCSVWorkout(title: nil, start: start, end: start, sets: [])
                order.append(dayRaw)
            }
            let reps = LiftingImporter.boundedReps(number(row["reps"]))
            let weight = number(row["weight_kgs"] ?? row["weight_lbs"] ?? row["weight"]).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            guard (reps ?? 0) > 0 || (weight ?? 0) > 0 else { skipped += 1; continue }
            byKey[dayRaw]?.sets.append(HevyCSVSet(
                exercise: exercise,
                weightKg: weight.map { pounds ? $0 * LiftingImporter.lbToKg : $0 },
                reps: (reps ?? 0) > 0 ? reps : nil,
                rpe: nil, isWarmup: false, setType: "normal",
                note: row.cell("comment"), exerciseId: nil))
            // No times in the file: about 90 s a set, so the workout spans what was done.
            if let w = byKey[dayRaw] { byKey[dayRaw]?.end = w.start.addingTimeInterval(Double(w.sets.count) * 90) }
        }
        return finish(order, byKey, skipped)
    }

    // MARK: Shared

    private static func finish(_ order: [String], _ byKey: [String: HevyCSVWorkout], _ skipped: Int) -> ([HevyCSVWorkout], Int) {
        let out = order.compactMap { byKey[$0] }.filter { !$0.sets.isEmpty }.map { w -> HevyCSVWorkout in
            var w = w
            if w.end <= w.start { w.end = w.start.addingTimeInterval(Double(w.sets.count) * 90) }
            return w
        }
        return (out.sorted { $0.start < $1.start }, skipped)
    }

    /// A number written with `.` or with `,` as the decimal mark ("62,5"); a thousands comma beside a
    /// point ("1,234.5") is dropped.
    static func number(_ raw: String?) -> Double? {
        guard var t = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        if t.contains(".") { t = t.replacingOccurrences(of: ",", with: "") } else { t = t.replacingOccurrences(of: ",", with: ".") }
        return Double(t)
    }
}
