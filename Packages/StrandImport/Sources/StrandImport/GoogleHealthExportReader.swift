import Foundation
import ZIPFoundation

// MARK: - Google Takeout → Google Health (the CSV export that replaced Fitbit's JSON)
//
// A Takeout is mostly classifier internals: `UserActivityProbabilities`, `UserSensorCompressionToken` and
// `Micro Motion` are over a gigabyte of model state with no health meaning. This reader goes by file name
// and streams each time-series file, so the size of an export never decides whether it can be read.
//
// What it reads:
//   Time series (UTC, one row per second or minute): steps, distance (m), active energy, calories,
//     heart rate. Summed or averaged into local days; heart rate is also kept as minute averages.
//   Daily files (the date already local): resting HR, HRV, SpO2, breathing rate, sleeping temperature.
//   Records carrying their own UTC offset: sleep sessions, sleep stages, sleep scores and exercises.
//
// HONEST DATA: Google's readiness and sleep scores go under reference fields only, never a Noop score.
// STAY OFFLINE: nothing here touches the network. Every byte is untrusted, so entries are size-capped.

struct GoogleHealthExportReader {

    /// Largest single entry read. A year of one-second heart rate stays well under this.
    static let maxEntryBytes: UInt64 = 2 << 30
    /// Largest record file (sleep, exercises) held in memory whole.
    static let maxRecordFileBytes = 256 << 20
    /// A workout shorter than this is an accidental start, which auto-detection logs often.
    static let minWorkoutSeconds = 60

    /// True when a list of base file names (lowercased) can only be a Google Health export.
    static func recognises(names: Set<String>) -> Bool {
        names.contains { name in
            name.hasPrefix("usersleepstages_") || name.hasPrefix("userexercises_")
                || name == "daily_resting_heart_rate.csv" || name == "daily_heart_rate_variability.csv"
                || name.hasPrefix("active_energy_burned_") || name == "daily_readiness.csv"
        }
    }

    /// True when the url is a folder or zip holding a Google Health export. Never reads file contents.
    static func recognises(url: URL) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return false }
        if isDir.boolValue {
            guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil,
                                                         options: [.skipsHiddenFiles]) else { return false }
            var names = Set<String>()
            for case let u as URL in e { names.insert(u.lastPathComponent.lowercased()) }
            return recognises(names: names)
        }
        guard let names = try? ZipPeek.filenames(in: url) else { return false }
        return recognises(names: names)
    }

    func read(from url: URL, timeZone: TimeZone = .current) throws -> WearableImportResult {
        var state = State(timeZone: timeZone)
        try forEachEntry(of: url) { base, source in
            try state.consume(base: base, source: source)
        }
        return try state.finish()
    }

    // MARK: - Walking a zip or folder

    /// One file's bytes, delivered in chunks so a time series is never held whole.
    typealias ChunkReader = (_ onChunk: @escaping (Data) throws -> Void) throws -> Void

    private func forEachEntry(of url: URL, _ body: (String, ChunkReader) throws -> Void) throws {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw ImportError.fileNotFound(url.path)
        }
        if isDir.boolValue {
            guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey],
                                                         options: [.skipsHiddenFiles]) else {
                throw ImportError.fileNotFound(url.path)
            }
            for case let u as URL in e where u.pathExtension.lowercased() == "csv" {
                let size = UInt64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                guard size <= Self.maxEntryBytes else { continue }
                try body(u.lastPathComponent.lowercased()) { onChunk in
                    let handle = try FileHandle(forReadingFrom: u)
                    defer { try? handle.close() }
                    while let chunk = try handle.read(upToCount: 1 << 18), !chunk.isEmpty {
                        try ImportControl.check()
                        try onChunk(chunk)
                    }
                }
            }
            return
        }
        let archive: Archive
        do { archive = try Archive(url: url, accessMode: .read) }
        catch { throw ImportError.notAZipOrFolder(url.path) }
        for entry in archive where entry.type == .file {
            let base = (entry.path as NSString).lastPathComponent.lowercased()
            guard base.hasSuffix(".csv"), entry.uncompressedSize <= Self.maxEntryBytes else { continue }
            try body(base) { onChunk in
                _ = try archive.extract(entry, bufferSize: 1 << 18) { chunk in
                    try ImportControl.check()
                    try onChunk(chunk)
                }
            }
        }
    }

    // MARK: - Folding

    private struct Sleep {
        var id: String
        var start: Date
        var end: Date
        var asleep: Double?
        var awake: Double?
    }

    private struct State {
        let timeZone: TimeZone
        var rows: [String: WearableDailyRow] = [:]
        var sleeps: [Sleep] = []
        var stages: [String: [WearableSleepStageInterval]] = [:]
        var scores: [String: (score: Int?, restingHr: Int?)] = [:]
        var workouts: [WearableWorkout] = []
        var heart: [WearableHeartPoint] = []
        var heartDays: [String: (sum: Double, count: Int, max: Int)] = [:]
        var dayCache: [Int: String] = [:]

        init(timeZone: TimeZone) { self.timeZone = timeZone }

        mutating func update(_ day: String, _ change: (inout WearableDailyRow) -> Void) {
            var row = rows[day] ?? WearableDailyRow(day: day)
            change(&row)
            rows[day] = row
        }

        /// The local day of an instant. Cached by quarter hour: this runs once per row on big files.
        mutating func localDay(_ ts: Int) -> String {
            let bucket = ts / 900
            if let hit = dayCache[bucket] { return hit }
            let offset = timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(ts)))
            let day = WearableExportImporter.dayString(Date(timeIntervalSince1970: TimeInterval(ts + offset)))
            dayCache[bucket] = day
            return day
        }

        mutating func consume(base: String, source: ChunkReader) throws {
            if base.hasPrefix("heart_rate_") && !base.contains("variability") && !base.contains("zone") {
                try consumeHeartRate(source)
            } else if base.hasPrefix("steps_") {
                try sumSeries(source) { row, v in row.steps = (row.steps ?? 0) + Int(v) }
            } else if base.hasPrefix("distance_") {
                try sumSeries(source) { row, v in row.distanceM = (row.distanceM ?? 0) + v }
            } else if base.hasPrefix("active_energy_burned_") {
                try sumSeries(source) { row, v in row.activeKcal = (row.activeKcal ?? 0) + v }
            } else if base.hasPrefix("calories_") && !base.contains("zone") {
                try sumSeries(source) { row, v in row.totalKcal = (row.totalKcal ?? 0) + v }
            } else if let table = try recordTable(base, source) {
                consumeRecords(base, table)
            }
        }

        private func recordTable(_ base: String, _ source: ChunkReader) throws -> CSVTable? {
            let wanted = base == "daily_resting_heart_rate.csv" || base == "daily_heart_rate_variability.csv"
                || base == "daily_oxygen_saturation.csv" || base == "daily_respiratory_rate.csv"
                || base == "daily_sleep_temperature_derivations.csv" || base == "daily_readiness.csv"
                || base == "weight.csv" || base.hasPrefix("usersleeps_") || base.hasPrefix("usersleepstages_")
                || base.hasPrefix("usersleepscores_") || base.hasPrefix("userexercises_")
            guard wanted else { return nil }
            var data = Data()
            do {
                try source { chunk in
                    data.append(chunk)
                    if data.count > GoogleHealthExportReader.maxRecordFileBytes { throw CancellationError() }
                }
            } catch is CancellationError { return nil }
            return CSVTable(text: String(decoding: data, as: UTF8.self))
        }

        // MARK: Time series

        /// Calls `line` for each data row's first two comma fields. These files carry no quoted cells.
        private func forEachSeriesRow(_ source: ChunkReader, _ line: @escaping (Substring, Substring) -> Void) throws {
            var pending = Data()
            var isHeader = true
            func emit(_ bytes: Data) {
                let text = String(decoding: bytes, as: UTF8.self)
                let fields = text.split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false)
                if fields.count >= 2 { line(fields[0], fields[1]) }
            }
            try source { chunk in
                pending.append(chunk)
                var start = pending.startIndex
                while let newline = pending[start...].firstIndex(of: 0x0A) {
                    if isHeader { isHeader = false } else { emit(pending[start..<newline]) }
                    start = pending.index(after: newline)
                }
                pending = Data(pending[start...])
            }
            if !pending.isEmpty, !isHeader { emit(pending) }
        }

        private mutating func sumSeries(_ source: ChunkReader,
                                        _ apply: (inout WearableDailyRow, Double) -> Void) throws {
            var totals: [String: Double] = [:]
            var me = self
            try forEachSeriesRow(source) { stamp, value in
                guard let ts = GoogleHealthTime.epoch(stamp), let v = Double(value), v.isFinite, v >= 0 else { return }
                totals[me.localDay(ts), default: 0] += v
            }
            self = me
            for (day, total) in totals where total > 0 {
                update(day) { apply(&$0, total) }
            }
        }

        private mutating func consumeHeartRate(_ source: ChunkReader) throws {
            var me = self
            var minute = -1, sum = 0.0, count = 0
            func flush(_ me: inout State) {
                guard count > 0 else { return }
                me.heart.append(WearableHeartPoint(ts: minute * 60, bpm: Int((sum / Double(count)).rounded())))
            }
            try forEachSeriesRow(source) { stamp, value in
                guard let ts = GoogleHealthTime.epoch(stamp), let v = Double(value), v >= 25, v <= 250 else { return }
                let m = ts / 60
                if m != minute { flush(&me); minute = m; sum = 0; count = 0 }
                sum += v; count += 1
                let day = me.localDay(ts)
                var d = me.heartDays[day] ?? (0, 0, 0)
                d.sum += v; d.count += 1; d.max = max(d.max, Int(v))
                me.heartDays[day] = d
            }
            flush(&me)
            self = me
        }

        // MARK: Records

        private mutating func consumeRecords(_ base: String, _ table: CSVTable) {
            func cell(_ row: [String: String], _ key: String) -> String? {
                let v = row[HeaderNorm.normalize(key)]?.trimmingCharacters(in: .whitespaces)
                return v?.isEmpty == false ? v : nil
            }
            func number(_ row: [String: String], _ key: String) -> Double? {
                guard let raw = cell(row, key), let v = Double(raw), v.isFinite else { return nil }
                return v
            }
            func day(_ row: [String: String]) -> String? {
                guard let t = cell(row, "timestamp"), t.count >= 10 else { return nil }
                return String(t.prefix(10))
            }

            for row in table.rows {
                switch base {
                case "daily_resting_heart_rate.csv":
                    guard let d = day(row), let v = number(row, "beats per minute"), v > 0 else { continue }
                    update(d) { $0.restingHr = Int(v.rounded()) }
                case "daily_heart_rate_variability.csv":
                    guard let d = day(row), let v = number(row, "average heart rate variability milliseconds"), v > 0 else { continue }
                    update(d) { $0.avgHrvMs = v }
                case "daily_oxygen_saturation.csv":
                    guard let d = day(row), let v = number(row, "average percentage"), v > 0 else { continue }
                    update(d) { $0.spo2Pct = v }
                case "daily_respiratory_rate.csv":
                    guard let d = day(row), let v = number(row, "breaths per minute"), v > 0 else { continue }
                    update(d) { $0.respRateBpm = v }
                case "daily_sleep_temperature_derivations.csv":
                    // The deviation only exists once Google has a baseline; early rows carry NaN.
                    guard let d = day(row), let night = number(row, "nightly temperature celsius"),
                          let base = number(row, "baseline temperature celsius") else { continue }
                    update(d) { $0.skinTempDevC = night - base }
                case "daily_readiness.csv":
                    guard let d = day(row), let v = number(row, "score"), v >= 0 else { continue }
                    update(d) { $0.readinessScore = Int(v.rounded()) }
                case "weight.csv":
                    guard let t = cell(row, "timestamp"), let ts = GoogleHealthTime.epoch(Substring(t)),
                          let grams = number(row, "weight grams"), grams > 0 else { continue }
                    let d = localDay(ts)
                    update(d) { $0.weightKg = grams / 1000 }
                default:
                    if base.hasPrefix("usersleeps_") {
                        guard let id = cell(row, "sleep_id"),
                              let start = cell(row, "sleep_start").flatMap({ GoogleHealthTime.date(Substring($0)) }),
                              let end = cell(row, "sleep_end").flatMap({ GoogleHealthTime.date(Substring($0)) }),
                              end > start else { continue }
                        sleeps.append(Sleep(id: id, start: start, end: end,
                                            asleep: number(row, "minutes_asleep"),
                                            awake: number(row, "minutes_awake")))
                    } else if base.hasPrefix("usersleepstages_") {
                        guard let id = cell(row, "sleep_id"), let kind = cell(row, "sleep_stage_type"),
                              let start = cell(row, "sleep_stage_start").flatMap({ GoogleHealthTime.date(Substring($0)) }),
                              let end = cell(row, "sleep_stage_end").flatMap({ GoogleHealthTime.date(Substring($0)) }),
                              end > start else { continue }
                        stages[id, default: []].append(
                            WearableSleepStageInterval(stage: GoogleHealthTime.stage(kind), start: start, end: end))
                    } else if base.hasPrefix("usersleepscores_") {
                        guard let id = cell(row, "sleep_id") else { continue }
                        scores[id] = (number(row, "overall_score").map { Int($0.rounded()) },
                                      number(row, "resting_heart_rate").map { Int($0.rounded()) })
                    } else if base.hasPrefix("userexercises_") {
                        guard let start = cell(row, "exercise_start").flatMap({ GoogleHealthTime.date(Substring($0)) }),
                              let end = cell(row, "exercise_end").flatMap({ GoogleHealthTime.date(Substring($0)) }),
                              end.timeIntervalSince(start) >= Double(GoogleHealthExportReader.minWorkoutSeconds) else { continue }
                        workouts.append(WearableWorkout(
                            sport: cell(row, "activity_name") ?? "Activity",
                            start: start, end: end,
                            energyKcal: positive(number(row, "tracker_total_calories")) ?? positive(number(row, "summary_calories_kcal")),
                            avgHr: (positive(number(row, "tracker_avg_heart_rate")) ?? positive(number(row, "summary_avg_heart_rate"))).map { Int($0.rounded()) },
                            maxHr: positive(number(row, "tracker_peak_heart_rate")).map { Int($0.rounded()) },
                            distanceM: positive(number(row, "tracker_total_distance_mm")).map { $0 / 1000 },
                            steps: positive(number(row, "tracker_total_steps")).map { Int($0.rounded()) }))
                    }
                }
            }
        }

        private func positive(_ v: Double?) -> Double? { v.flatMap { $0 > 0 ? $0 : nil } }

        // MARK: Finish

        mutating func finish() throws -> WearableImportResult {
            for (day, h) in heartDays where h.count > 0 {
                update(day) { $0.avgHr = Int((h.sum / Double(h.count)).rounded()); $0.maxHr = h.max }
            }

            var sessions: [WearableSleepSession] = []
            var mainNight: [String: WearableSleepSession] = [:]
            for s in sleeps {
                let segs = (stages[s.id] ?? []).sorted { $0.start < $1.start }
                func minutes(_ stage: String) -> Double? {
                    let matching = segs.filter { $0.stage == stage }
                    guard !matching.isEmpty else { return nil }
                    return matching.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } / 60
                }
                let asleep = s.asleep
                let awake = s.awake ?? minutes("wake")
                let inBed = (asleep ?? 0) + (awake ?? 0)
                let session = WearableSleepSession(
                    start: s.start, end: s.end,
                    deepMin: minutes("deep"), lightMin: minutes("light"), remMin: minutes("rem"),
                    awakeMin: awake, totalSleepMin: asleep,
                    efficiencyPct: inBed > 0 && asleep != nil ? min(100, asleep! / inBed * 100) : nil,
                    lowestHr: scores[s.id]?.restingHr,
                    sleepScore: scores[s.id]?.score,
                    stages: segs)
                sessions.append(session)
                let key = localDay(Int(s.end.timeIntervalSince1970))
                if (session.totalSleepMin ?? 0) > (mainNight[key]?.totalSleepMin ?? -1) { mainNight[key] = session }
            }
            for (day, s) in mainNight {
                update(day) {
                    $0.totalSleepMin = s.totalSleepMin; $0.deepMin = s.deepMin; $0.lightMin = s.lightMin
                    $0.remMin = s.remMin; $0.awakeMin = s.awakeMin; $0.efficiencyPct = s.efficiencyPct
                    $0.sleepScore = s.sleepScore
                }
            }

            let days = rows.values.sorted { $0.day < $1.day }
            let sorted = sessions.sorted { $0.start < $1.start }
            guard !days.isEmpty || !sorted.isEmpty else {
                throw ImportError.emptyExport("Google Health export held no health data")
            }
            // Auto-detected workouts carry no heart rate of their own; the day's readings cover them.
            let readings = heart.sorted { $0.ts < $1.ts }
            let kept: [WearableWorkout] = workouts.sorted { $0.start < $1.start }.map { w in
                guard w.avgHr == nil || w.maxHr == nil else { return w }
                let lo = Int(w.start.timeIntervalSince1970), hi = Int(w.end.timeIntervalSince1970)
                var low = 0, high = readings.count
                while low < high {
                    let mid = (low + high) / 2
                    if readings[mid].ts < lo - 59 { low = mid + 1 } else { high = mid }
                }
                let inside = readings[low...].prefix { $0.ts <= hi }.map(\.bpm)
                guard !inside.isEmpty else { return w }
                var filled = w
                filled.avgHr = w.avgHr ?? inside.reduce(0, +) / inside.count
                filled.maxHr = w.maxHr ?? inside.max()
                return filled
            }
            var summary = WearableExportImporter.summarize(brand: .googleHealth, days: days, sleeps: sorted)
            summary.recordCount += kept.count
            summary.countsByCategory["workouts"] = kept.count
            summary.countsByCategory["heartRateMinutes"] = heart.count
            return WearableImportResult(brand: .googleHealth, days: days, sleeps: sorted, summary: summary,
                                        workouts: kept, heartRate: readings)
        }
    }
}

// MARK: - Fast, exact parsing of `yyyy-MM-ddTHH:mm:ss[.fff]Z`

enum GoogleHealthTime {
    /// Unix seconds for a UTC stamp. A formatter is far too slow at one row per second for years.
    static func epoch(_ s: Substring) -> Int? {
        let u = Array(s.utf8.prefix(19))
        guard u.count == 19, u[4] == 0x2D, u[7] == 0x2D, u[10] == 0x54, u[13] == 0x3A, u[16] == 0x3A else { return nil }
        func n(_ a: Int, _ b: Int) -> Int? {
            var v = 0
            for i in a..<b {
                guard u[i] >= 0x30, u[i] <= 0x39 else { return nil }
                v = v * 10 + Int(u[i] - 0x30)
            }
            return v
        }
        guard let y = n(0, 4), let mo = n(5, 7), let d = n(8, 10), let h = n(11, 13), let mi = n(14, 16), let se = n(17, 19),
              (1...12).contains(mo), (1...31).contains(d), h < 24, mi < 60, se < 61 else { return nil }
        // Days from civil (Howard Hinnant's algorithm).
        let yy = mo <= 2 ? y - 1 : y
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400
        let doy = (153 * (mo + (mo > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return (era * 146_097 + doe - 719_468) * 86_400 + h * 3_600 + mi * 60 + se
    }

    static func date(_ s: Substring) -> Date? { epoch(s).map { Date(timeIntervalSince1970: TimeInterval($0)) } }

    static func stage(_ raw: String) -> String {
        switch raw.uppercased() {
        case "DEEP": return "deep"
        case "REM": return "rem"
        case "LIGHT", "ASLEEP": return "light"
        default: return "wake"
        }
    }
}
