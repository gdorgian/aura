import Foundation
import ZIPFoundation

// MARK: - Samsung Health, Withings, Zepp/Amazfit, Polar and Strava exports
//
// BEST EFFORT: these layouts come from public descriptions of each brand's export, not from a file checked
// here. Columns are matched leniently, an unknown column stays nil, and a file with nothing usable is
// refused rather than guessed at. When a real export disagrees, fix the mapping here.
//
// Workouts and day totals only where the export has them. Intraday heart rate is skipped: these brands
// write it in many shapes, and none of it reaches a score. STAY OFFLINE; every byte is untrusted.

struct BrandExportReader {

    static let maxEntryBytes = 128 << 20
    static let maxTotalBytes = 1 << 30

    /// Which brand a set of lowercased base file names belongs to, if any.
    static func brand(names: Set<String>) -> WearableBrand? {
        if names.contains(where: { $0.hasPrefix("com.samsung.") }) { return .samsung }
        if names.contains("aggregates_steps.csv") || names.contains(where: { $0.hasPrefix("raw_hr") }) { return .withings }
        if names.contains(where: { $0.hasPrefix("training-session-") }) { return .polar }
        if names.contains(where: { $0.hasPrefix("activity_") }),
           names.contains(where: { $0.hasPrefix("sleep_") || $0.hasPrefix("sport_") }) { return .zepp }
        if names.contains("activities.csv"),
           names.count == 1 || !names.isDisjoint(with: ["profile.csv", "bikes.csv", "shoes.csv", "clubs.csv", "routes.csv"]) {
            return .strava
        }
        return nil
    }

    static func brand(of url: URL) -> WearableBrand? {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return nil }
        if isDir.boolValue {
            guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil,
                                                         options: [.skipsHiddenFiles]) else { return nil }
            var names = Set<String>()
            for case let u as URL in e { names.insert(u.lastPathComponent.lowercased()) }
            return brand(names: names)
        }
        if let names = try? ZipPeek.filenames(in: url) { return brand(names: names) }
        return brand(names: [url.lastPathComponent.lowercased()])
    }

    func read(from url: URL, brand: WearableBrand) throws -> WearableImportResult {
        let files = try load(url)
        var state = Fold()
        switch brand {
        case .samsung: state.samsung(files)
        case .withings: state.withings(files)
        case .zepp: state.zepp(files)
        case .polar: state.polar(files)
        case .strava: state.strava(files)
        case .oura, .fitbit, .garmin, .googleHealth, .xiaomi: break
        }
        let days = state.rows.values.sorted { $0.day < $1.day }
        let sleeps = state.sleeps.sorted { $0.start < $1.start }
        let workouts = state.workouts.sorted { $0.start < $1.start }
        guard !days.isEmpty || !sleeps.isEmpty || !workouts.isEmpty else {
            throw ImportError.emptyExport("\(brand.displayName) export held nothing Aura could read")
        }
        var summary = WearableExportImporter.summarize(brand: brand, days: days, sleeps: sleeps)
        summary.recordCount += workouts.count
        summary.countsByCategory["workouts"] = workouts.count
        if summary.earliest == nil { summary.earliest = workouts.first?.start }
        if summary.latest == nil { summary.latest = workouts.last?.end }
        return WearableImportResult(brand: brand, days: days, sleeps: sleeps, summary: summary, workouts: workouts)
    }

    // MARK: Loading

    private func load(_ url: URL) throws -> [String: Data] {
        var out: [String: Data] = [:]
        var total = 0
        func wanted(_ base: String) -> Bool {
            (base.hasSuffix(".csv") || base.hasSuffix(".json"))
                && !base.contains("heart_rate") && !base.hasPrefix("raw_") && !base.hasPrefix("heartrate")
        }
        func keep(_ base: String, _ data: Data) {
            guard total + data.count <= Self.maxTotalBytes, out[base] == nil else { return }
            out[base] = data
            total += data.count
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw ImportError.fileNotFound(url.path)
        }
        if isDir.boolValue {
            guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey],
                                                         options: [.skipsHiddenFiles]) else { return out }
            for case let u as URL in e {
                try ImportControl.check()
                let base = u.lastPathComponent.lowercased()
                let size = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard wanted(base), size <= Self.maxEntryBytes, let data = try? Data(contentsOf: u) else { continue }
                keep(base, data)
            }
        } else if let archive = try? Archive(url: url, accessMode: .read) {
            for entry in archive where entry.type == .file {
                try ImportControl.check()
                let base = (entry.path as NSString).lastPathComponent.lowercased()
                guard wanted(base), entry.uncompressedSize <= UInt64(Self.maxEntryBytes) else { continue }
                var data = Data()
                guard (try? archive.extract(entry) { data.append($0) }) != nil else { continue }
                keep(base, data)
            }
        } else if let data = try? Data(contentsOf: url) {
            keep(url.lastPathComponent.lowercased(), data)
        }
        return out
    }

    // MARK: Folding

    private struct Fold {
        var rows: [String: WearableDailyRow] = [:]
        var sleeps: [WearableSleepSession] = []
        var workouts: [WearableWorkout] = []

        mutating func update(_ day: String, _ change: (inout WearableDailyRow) -> Void) {
            var row = rows[day] ?? WearableDailyRow(day: day)
            change(&row)
            rows[day] = row
        }

        mutating func addNight(_ s: WearableSleepSession, day: String) {
            sleeps.append(s)
            update(day) { row in
                guard (s.totalSleepMin ?? 0) > (row.totalSleepMin ?? 0) else { return }
                row.totalSleepMin = s.totalSleepMin; row.deepMin = s.deepMin; row.lightMin = s.lightMin
                row.remMin = s.remMin; row.awakeMin = s.awakeMin
            }
        }

        // MARK: Samsung Health

        mutating func samsung(_ files: [String: Data]) {
            var stages: [String: [WearableSleepStageInterval]] = [:]
            for (name, data) in files where name.contains(".sleep_stage.") {
                for row in Lenient.table(data, skipFirstLineIf: "com.samsung") {
                    guard let id = Lenient.text(row, "sleep_id"),
                          let start = Lenient.date(row, "start_time"), let end = Lenient.date(row, "end_time"), end > start else { continue }
                    let stage: String
                    switch Lenient.number(row, "stage") {
                    case 40003: stage = "deep"
                    case 40004: stage = "rem"
                    case 40002: stage = "light"
                    default: stage = "wake"
                    }
                    stages[id, default: []].append(WearableSleepStageInterval(stage: stage, start: start, end: end))
                }
            }
            for (name, data) in files {
                let rows = name.hasPrefix("com.samsung") ? Lenient.table(data, skipFirstLineIf: "com.samsung") : []
                if name.contains("step_daily_trend") {
                    for row in rows {
                        guard let ms = Lenient.number(row, "day_time"), let count = Lenient.number(row, "count"), count > 0 else { continue }
                        let day = WearableExportImporter.dayString(Date(timeIntervalSince1970: ms / 1000))
                        // One row per device plus a combined one: the largest is the combined total.
                        update(day) { r in
                            if Int(count) > (r.steps ?? 0) {
                                r.steps = Int(count)
                                r.distanceM = Lenient.number(row, "distance")
                                r.activeKcal = Lenient.number(row, "calorie")
                            }
                        }
                    }
                } else if name.contains("health.sleep.") {
                    for row in rows {
                        guard let start = Lenient.date(row, "start_time"), let end = Lenient.date(row, "end_time"), end > start else { continue }
                        let segs = (Lenient.text(row, "datauuid").flatMap { stages[$0] } ?? []).sorted { $0.start < $1.start }
                        let minutes = { (s: String) -> Double? in
                            let m = segs.filter { $0.stage == s }
                            return m.isEmpty ? nil : m.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } / 60
                        }
                        let awake = minutes("wake")
                        let total = end.timeIntervalSince(start) / 60 - (awake ?? 0)
                        addNight(WearableSleepSession(start: start, end: end, deepMin: minutes("deep"), lightMin: minutes("light"),
                                                      remMin: minutes("rem"), awakeMin: awake, totalSleepMin: total, stages: segs),
                                 day: Lenient.localDay(end, offset: Lenient.text(row, "time_offset")))
                    }
                } else if name.contains("health.exercise.") {
                    for row in rows {
                        guard let start = Lenient.date(row, "start_time"), let end = Lenient.date(row, "end_time") else { continue }
                        addWorkout("Workout", start, end, row, kcal: "calorie", avg: "mean_heart_rate", max: "max_heart_rate", dist: "distance")
                    }
                } else if name.contains("health.weight.") {
                    for row in rows {
                        guard let at = Lenient.date(row, "start_time"), let kg = Lenient.number(row, "weight"), kg > 0 else { continue }
                        update(WearableExportImporter.dayString(at)) { $0.weightKg = kg }
                    }
                }
            }
        }

        // MARK: Withings

        mutating func withings(_ files: [String: Data]) {
            func daily(_ file: String, _ apply: (inout WearableDailyRow, Double) -> Void) {
                guard let data = files[file] else { return }
                for row in Lenient.table(data) {
                    guard let d = Lenient.text(row, "date"), d.count >= 10, let v = Lenient.number(row, "value"), v > 0 else { continue }
                    update(String(d.prefix(10))) { apply(&$0, v) }
                }
            }
            daily("aggregates_steps.csv") { $0.steps = Int($1) }
            daily("aggregates_distance.csv") { $0.distanceM = $1 }
            daily("aggregates_calories_earned.csv") { $0.activeKcal = $1 }
            if let data = files["sleep.csv"] {
                for row in Lenient.table(data) {
                    guard let start = Lenient.date(row, "from"), let end = Lenient.date(row, "to"), end > start else { continue }
                    let secs = { (k: String) in Lenient.number(row, k).map { $0 / 60 } }
                    let deep = secs("deep_s"), light = secs("light_s"), rem = secs("rem_s"), awake = secs("awake_s")
                    let parts = [deep, light, rem].compactMap { $0 }
                    addNight(WearableSleepSession(start: start, end: end, deepMin: deep, lightMin: light, remMin: rem, awakeMin: awake,
                                                  totalSleepMin: parts.isEmpty ? nil : parts.reduce(0, +)),
                             day: String((Lenient.text(row, "to") ?? "").prefix(10)))
                }
            }
            if let data = files["weight.csv"] {
                for row in Lenient.table(data) {
                    guard let d = Lenient.text(row, "date"), d.count >= 10, let kg = Lenient.number(row, "weight_kg"), kg > 0 else { continue }
                    update(String(d.prefix(10))) { $0.weightKg = kg }
                }
            }
            if let data = files["activities.csv"] {
                for row in Lenient.table(data) {
                    guard let start = Lenient.date(row, "from"), let end = Lenient.date(row, "to") else { continue }
                    let extra = Lenient.text(row, "data").flatMap { $0.data(using: .utf8) }
                        .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                    guard end.timeIntervalSince(start) >= 60 else { continue }
                    workouts.append(WearableWorkout(sport: Lenient.text(row, "activity_type") ?? "Workout", start: start, end: end,
                                                    energyKcal: (extra["calories"] as? NSNumber)?.doubleValue,
                                                    avgHr: (extra["hr_average"] as? NSNumber)?.intValue,
                                                    maxHr: (extra["hr_max"] as? NSNumber)?.intValue,
                                                    distanceM: (extra["distance"] as? NSNumber)?.doubleValue, steps: nil))
                }
            }
        }

        // MARK: Zepp / Amazfit

        mutating func zepp(_ files: [String: Data]) {
            for (name, data) in files where name.hasSuffix(".csv") {
                if name.hasPrefix("activity_") {
                    for row in Lenient.table(data) {
                        guard let d = Lenient.text(row, "date"), d.count >= 10 else { continue }
                        update(String(d.prefix(10))) { r in
                            r.steps = Lenient.number(row, "steps").map { Int($0) }
                            r.distanceM = Lenient.number(row, "distance")
                            r.activeKcal = Lenient.number(row, "calories")
                        }
                    }
                } else if name.hasPrefix("sleep_") {
                    for row in Lenient.table(data) {
                        guard let d = Lenient.text(row, "date"), d.count >= 10,
                              let start = Lenient.date(row, "start"), let end = Lenient.date(row, "stop"), end > start else { continue }
                        let deep = Lenient.number(row, "deepsleeptime"), light = Lenient.number(row, "shallowsleeptime")
                        let rem = Lenient.number(row, "remtime")
                        let total = [deep, light, rem].compactMap { $0 }.reduce(0, +)
                        guard total > 0 else { continue }
                        addNight(WearableSleepSession(start: start, end: end, deepMin: deep, lightMin: light, remMin: rem,
                                                      awakeMin: Lenient.number(row, "waketime"), totalSleepMin: total),
                                 day: String(d.prefix(10)))
                    }
                } else if name.hasPrefix("sport_") {
                    for row in Lenient.table(data) {
                        guard let start = Lenient.date(row, "starttime"), let secs = Lenient.number(row, "sporttime_s") else { continue }
                        addWorkout("Workout", start, start.addingTimeInterval(secs), row, kcal: "calories_kcal", avg: "avg_hr", max: "max_hr", dist: "distance_m")
                    }
                } else if name.hasPrefix("body_") {
                    for row in Lenient.table(data) {
                        guard let at = Lenient.date(row, "time"), let kg = Lenient.number(row, "weight"), kg > 0 else { continue }
                        update(WearableExportImporter.dayString(at)) { $0.weightKg = kg }
                    }
                }
            }
        }

        // MARK: Polar

        mutating func polar(_ files: [String: Data]) {
            for (name, data) in files where name.hasPrefix("training-session-") {
                guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let startRaw = o["startTime"] as? String, let endRaw = o["stopTime"] as? String,
                      let start = Lenient.parse(startRaw), let end = Lenient.parse(endRaw),
                      end.timeIntervalSince(start) >= 60 else { continue }
                let hr = o["hrAvg"] as? NSNumber ?? (o["heartRate"] as? [String: Any])?["avg"] as? NSNumber
                let hrMax = o["hrMax"] as? NSNumber ?? (o["heartRate"] as? [String: Any])?["max"] as? NSNumber
                workouts.append(WearableWorkout(sport: (o["name"] as? String) ?? "Workout", start: start, end: end,
                                                energyKcal: (o["kiloCalories"] as? NSNumber)?.doubleValue,
                                                avgHr: hr?.intValue, maxHr: hrMax?.intValue,
                                                distanceM: (o["distanceMeter"] as? NSNumber)?.doubleValue, steps: nil))
            }
        }

        // MARK: Strava

        mutating func strava(_ files: [String: Data]) {
            guard let data = files["activities.csv"] else { return }
            for row in Lenient.table(data) {
                guard let start = Lenient.date(row, "activity_date"),
                      let secs = Lenient.number(row, "elapsed_time") else { continue }
                addWorkout(Lenient.text(row, "activity_type") ?? "Workout", start, start.addingTimeInterval(secs), row,
                           kcal: "calories", avg: "average_heart_rate", max: "max_heart_rate", dist: "distance")
            }
        }

        private mutating func addWorkout(_ sport: String, _ start: Date, _ end: Date, _ row: [String: String],
                                         kcal: String, avg: String, max: String, dist: String) {
            guard end.timeIntervalSince(start) >= 60 else { return }
            workouts.append(WearableWorkout(sport: sport, start: start, end: end,
                                            energyKcal: Lenient.number(row, kcal),
                                            avgHr: Lenient.number(row, avg).map { Int($0) },
                                            maxHr: Lenient.number(row, max).map { Int($0) },
                                            distanceM: Lenient.number(row, dist), steps: nil))
        }
    }
}

// MARK: - Lenient cells

/// Column lookup by suffix, because Samsung prefixes every header with its record type.
enum Lenient {
    static func table(_ data: Data, skipFirstLineIf prefix: String? = nil) -> [[String: String]] {
        var text = String(decoding: data, as: UTF8.self)
        if let prefix, text.hasPrefix(prefix), let newline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: newline)...])
        }
        return CSVTable(text: text).rows
    }

    static func text(_ row: [String: String], _ key: String) -> String? {
        let v = row[key] ?? row.first { $0.key.hasSuffix("_" + key) }?.value
        let t = v?.trimmingCharacters(in: .whitespaces)
        return t?.isEmpty == false ? t : nil
    }

    static func number(_ row: [String: String], _ key: String) -> Double? {
        guard let raw = text(row, key), let v = Double(raw), v.isFinite, v >= 0 else { return nil }
        return v
    }

    static func date(_ row: [String: String], _ key: String) -> Date? { text(row, key).flatMap(parse) }

    private static let formatters: [DateFormatter] = [
        "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX", "yyyy-MM-dd HH:mm:ssZ", "yyyy-MM-dd HH:mm:ssXXXXX",
        "yyyy-MM-dd HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss",
        "MMM d, yyyy, h:mm:ss a",
    ].map { pattern in
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = pattern
        return f
    }

    static func parse(_ raw: String) -> Date? {
        let t = raw.replacingOccurrences(of: "\u{202F}", with: " ")
        if let ms = Double(t), ms > 1e11 { return Date(timeIntervalSince1970: ms / 1000) }
        for f in formatters { if let d = f.date(from: t) { return d } }
        return nil
    }

    /// Local day of an instant, from Samsung's `UTC+0300` offset when given.
    static func localDay(_ date: Date, offset: String?) -> String {
        var secs = 0
        if let o = offset?.uppercased().replacingOccurrences(of: "UTC", with: ""), o.count == 5,
           let v = Int(o.dropFirst()) {
            secs = (v / 100 * 3600 + v % 100 * 60) * (o.hasPrefix("-") ? -1 : 1)
        }
        return WearableExportImporter.dayString(date.addingTimeInterval(TimeInterval(secs)))
    }
}
