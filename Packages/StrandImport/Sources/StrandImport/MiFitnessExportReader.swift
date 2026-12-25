import Foundation
import ZIPFoundation

// MARK: - Xiaomi's official Mi Fitness data copy
//
// The CSV set Xiaomi emails on request, checked against a real Smart Band 9 export. Each row is
// `Uid,Sid,Key,Time,<json>,UpdateTime`, except the aggregated table, which adds a Tag.
//
//   hlth_center_fitness_data             heart_rate (per minute), resting_heart_rate, sleep, weight
//   hlth_center_aggregated_fitness_data  daily_report: steps, calories, heart_rate, spo2, stress, sleep
//   hlth_center_sport_record             one row per workout
//
// Sleep `state` codes here are 2 deep, 3 light, 4 REM, 5 awake: that mapping matched the session's own
// stage minutes exactly on 300 nights. Each session's minutes still decide, in case a band differs. Day rows are stamped at
// UTC midnight of the local date, so their day key is read in UTC.
//
// STAY OFFLINE; every byte is untrusted. Xiaomi's sleep score is stored as a reference only.

struct MiFitnessExportReader {

    static let fitnessSuffix = "hlth_center_fitness_data.csv"
    static let aggregatedSuffix = "hlth_center_aggregated_fitness_data.csv"
    static let sportSuffix = "hlth_center_sport_record.csv"
    static let maxEntryBytes = 256 << 20
    static let shortestWorkout: TimeInterval = 60

    static func recognises(url: URL) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return false }
        if isDir.boolValue {
            guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil,
                                                         options: [.skipsHiddenFiles]) else { return false }
            for case let u as URL in e where u.lastPathComponent.lowercased().hasSuffix(fitnessSuffix) { return true }
            return false
        }
        guard let names = try? ZipPeek.filenames(in: url) else { return false }
        return names.contains { $0.hasSuffix(fitnessSuffix) }
    }

    func read(from url: URL) throws -> WearableImportResult {
        let folder = try gather(url)
        defer { if folder.temporary { try? FileManager.default.removeItem(at: folder.url) } }

        var state = Fold()
        for file in try FileManager.default.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: nil) {
            let base = file.lastPathComponent.lowercased()
            if base.hasSuffix(Self.aggregatedSuffix) {
                try Self.forEachRow(file) { state.aggregated($0) }
            } else if base.hasSuffix(Self.fitnessSuffix) {
                try Self.forEachRow(file) { state.fitness($0) }
            } else if base.hasSuffix(Self.sportSuffix) {
                try Self.forEachRow(file) { state.sport($0) }
            }
        }

        let days = state.rows.values.sorted { $0.day < $1.day }
        let sleeps = state.sleeps.values.sorted { $0.start < $1.start }
        let workouts = state.workouts.sorted { $0.start < $1.start }
        guard !days.isEmpty || !sleeps.isEmpty || !workouts.isEmpty else {
            throw ImportError.emptyExport("Mi Fitness export held nothing Aura could read")
        }
        var summary = WearableExportImporter.summarize(brand: .xiaomi, days: days, sleeps: sleeps)
        summary.recordCount += workouts.count + state.heart.count
        summary.countsByCategory["workouts"] = workouts.count
        summary.countsByCategory["heartRate"] = state.heart.count
        return WearableImportResult(brand: .xiaomi, days: days, sleeps: sleeps, summary: summary,
                                    workouts: workouts, heartRate: state.heart)
    }

    // MARK: Files

    private func gather(_ url: URL) throws -> (url: URL, temporary: Bool) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw ImportError.fileNotFound(url.path)
        }
        if isDir.boolValue {
            if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for case let u as URL in e where u.lastPathComponent.lowercased().hasSuffix(Self.fitnessSuffix) {
                    return (u.deletingLastPathComponent(), false)
                }
            }
            return (url, false)
        }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("mi-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let archive: Archive
        do { archive = try Archive(url: url, accessMode: .read) } catch { throw ImportError.notAZipOrFolder(url.path) }
        for entry in archive where entry.type == .file && entry.uncompressedSize <= UInt64(Self.maxEntryBytes) {
            let base = (entry.path as NSString).lastPathComponent.lowercased()
            guard base.hasSuffix(Self.aggregatedSuffix) || base.hasSuffix(Self.fitnessSuffix) || base.hasSuffix(Self.sportSuffix) else { continue }
            _ = try? archive.extract(entry, to: scratch.appendingPathComponent(base))
        }
        return (scratch, true)
    }

    /// One CSV row reduced to the columns the fold reads. Rows have no embedded newlines.
    struct Row {
        let tag: Substring?
        let key: Substring
        let time: Int
        let json: Substring
    }

    static func forEachRow(_ file: URL, _ body: (Row) -> Void) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var pending = Data()
        var columns: [String: Int]?
        func consume(_ bytes: Data) {
            let text = String(decoding: bytes, as: UTF8.self)
            guard let columns else { return }
            if let row = parse(text, columns: columns) { body(row) }
        }
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            pending.append(chunk)
            var start = pending.startIndex
            while let newline = pending[start...].firstIndex(of: 0x0A) {
                let line = pending[start..<newline]
                if columns == nil {
                    let names = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ",")
                    columns = Dictionary(names.enumerated().map { ($1.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
                } else {
                    consume(line)
                }
                start = pending.index(after: newline)
            }
            pending = Data(pending[start...])
        }
        if !pending.isEmpty, columns != nil { consume(pending) }
    }

    private static func parse(_ line: String, columns: [String: Int]) -> Row? {
        guard let keyColumn = columns["key"], let timeColumn = columns["time"], let valueColumn = columns["value"] else { return nil }
        // Every column before Value is plain, and Value is the only quoted one.
        var head: [Substring] = []
        var rest = Substring(line)
        for _ in 0..<valueColumn {
            guard let comma = rest.firstIndex(of: ",") else { return nil }
            head.append(rest[..<comma])
            rest = rest[rest.index(after: comma)...]
        }
        guard keyColumn < head.count, timeColumn < head.count, let time = Int(head[timeColumn]) else { return nil }
        let json: Substring
        if rest.hasPrefix("\"") {
            guard let close = rest.range(of: "\",", options: .backwards) ?? rest.range(of: "\"", options: .backwards),
                  close.lowerBound > rest.startIndex else { return nil }
            json = rest[rest.index(after: rest.startIndex)..<close.lowerBound]
        } else {
            return nil
        }
        return Row(tag: columns["tag"].flatMap { $0 < head.count ? head[$0] : nil }, key: head[keyColumn], time: time, json: json)
    }

    // MARK: Fold

    private struct Fold {
        var rows: [String: WearableDailyRow] = [:]
        var sleeps: [Int: WearableSleepSession] = [:]
        var workouts: [WearableWorkout] = []
        var heart: [WearableHeartPoint] = []
        var breathByDay: [String: (minutes: Double, rate: Double)] = [:]

        private static let dayFormat: DateFormatter = {
            let f = DateFormatter()
            f.calendar = Calendar(identifier: .gregorian)
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyy-MM-dd"
            return f
        }()

        private func day(_ ts: Int) -> String { Self.dayFormat.string(from: Date(timeIntervalSince1970: TimeInterval(ts))) }

        private mutating func edit(_ key: String, _ change: (inout WearableDailyRow) -> Void) {
            var row = rows[key] ?? WearableDailyRow(day: key)
            change(&row)
            rows[key] = row
        }

        private func object(_ json: Substring) -> [String: Any]? {
            let plain = json.replacingOccurrences(of: "\"\"", with: "\"")
            return (try? JSONSerialization.jsonObject(with: Data(plain.utf8))) as? [String: Any]
        }

        private static func number(_ o: [String: Any], _ key: String) -> Double? {
            guard let v = (o[key] as? NSNumber)?.doubleValue, v.isFinite else { return nil }
            return v
        }

        /// A zero means no reading in this format.
        private static func positive(_ o: [String: Any], _ key: String) -> Double? {
            Self.number(o, key).flatMap { $0 > 0 ? $0 : nil }
        }

        private static func int(_ v: Double?) -> Int? {
            guard let v, abs(v) < 1e12 else { return nil }
            return Int(v)
        }

        mutating func aggregated(_ row: Row) {
            guard row.tag == "daily_report", let o = object(row.json) else { return }
            let key = day(row.time)
            switch row.key {
            case "steps":
                edit(key) {
                    $0.steps = Self.int(Self.positive(o, "steps"))
                    $0.distanceM = Self.positive(o, "distance")
                }
            case "calories":
                edit(key) { $0.activeKcal = Self.positive(o, "calories") }
            case "heart_rate":
                edit(key) {
                    $0.avgHr = Self.int(Self.positive(o, "avg_hr"))
                    $0.maxHr = Self.int(Self.positive(o, "max_hr"))
                    if $0.restingHr == nil { $0.restingHr = Self.int(Self.positive(o, "avg_rhr")) }
                }
            case "spo2":
                edit(key) { $0.spo2Pct = Self.positive(o, "avg_spo2") }
            case "stress":
                edit(key) { $0.avgStress = Self.int(Self.positive(o, "avg_stress")) }
            case "sleep":
                edit(key) {
                    let deep = Self.positive(o, "sleep_deep_duration")
                    let light = Self.positive(o, "sleep_light_duration")
                    let rem = Self.positive(o, "sleep_rem_duration")
                    let awake = Self.positive(o, "sleep_awake_duration")
                    let total = Self.positive(o, "total_duration") ?? Self.positive(o, "total_long_duration")
                    $0.totalSleepMin = total
                    $0.deepMin = deep
                    $0.lightMin = light
                    $0.remMin = rem
                    $0.awakeMin = awake
                    $0.sleepScore = Self.int(Self.positive(o, "sleep_score"))
                }
            default:
                break
            }
        }

        mutating func fitness(_ row: Row) {
            switch row.key {
            case "heart_rate", "single_heart_rate":
                guard let o = object(row.json), let bpm = Self.int(Self.number(o, "bpm")), (25...240).contains(bpm),
                      let ts = Self.int(Self.number(o, "time")) else { return }
                heart.append(WearableHeartPoint(ts: ts, bpm: bpm))
            case "resting_heart_rate":
                guard let o = object(row.json), let bpm = Self.int(Self.positive(o, "bpm")) else { return }
                edit(day(Self.int(Self.number(o, "date_time")) ?? row.time)) { $0.restingHr = bpm }
            case "weight":
                guard let o = object(row.json), let kg = Self.positive(o, "weight") else { return }
                edit(day(row.time)) { $0.weightKg = kg }
            case "sleep":
                guard let o = object(row.json) else { return }
                sleep(o)
            default:
                break
            }
        }

        private mutating func sleep(_ o: [String: Any]) {
            guard let bed = Self.int(Self.positive(o, "bedtime")), let wake = Self.int(Self.positive(o, "wake_up_time")), wake > bed else { return }
            let items = o["items"] as? [[String: Any]] ?? []
            let spans = items.compactMap { item -> (state: Int, seconds: Int)? in
                guard let start = Self.int(Self.number(item, "start_time")), let end = Self.int(Self.number(item, "end_time")),
                      end > start, let state = Self.int(Self.number(item, "state")) else { return nil }
                return (state, end - start)
            }
            let reversed = XiaomiSleepStage.deepLightReversed(deepMin: Self.number(o, "sleep_deep_duration"),
                                                              lightMin: Self.number(o, "sleep_light_duration"),
                                                              items: spans) ?? true
            var stages: [WearableSleepStageInterval] = []
            for item in items {
                guard let start = Self.int(Self.number(item, "start_time")), let end = Self.int(Self.number(item, "end_time")), end > start,
                      let name = Self.stage(Self.int(Self.number(item, "state")), reversed: reversed) else { continue }
                stages.append(WearableSleepStageInterval(stage: name, start: Date(timeIntervalSince1970: TimeInterval(start)),
                                                         end: Date(timeIntervalSince1970: TimeInterval(end))))
            }
            let asleep = Self.positive(o, "duration")
            let awake = Self.number(o, "sleep_awake_duration") ?? 0
            var session = WearableSleepSession(start: Date(timeIntervalSince1970: TimeInterval(bed)),
                                               end: Date(timeIntervalSince1970: TimeInterval(wake)))
            session.deepMin = Self.positive(o, "sleep_deep_duration")
            session.lightMin = Self.positive(o, "sleep_light_duration")
            session.remMin = Self.positive(o, "sleep_rem_duration")
            session.awakeMin = awake
            session.totalSleepMin = asleep
            session.efficiencyPct = asleep.map { min(100, $0 / max(1, $0 + awake) * 100) }
            session.avgHr = Self.int(Self.positive(o, "avg_hr"))
            session.lowestHr = Self.int(Self.positive(o, "min_hr"))
            session.respRateBpm = Self.positive(o, "avg_breath")
            session.stages = stages
            sleeps[bed] = session

            // The longest session of a local day speaks for that day's breathing.
            if let rate = session.respRateBpm, let minutes = asleep {
                let zone = Self.int(Self.number(o, "timezone")) ?? 0
                let key = day(wake + zone * 900)
                if minutes > breathByDay[key]?.minutes ?? 0 {
                    breathByDay[key] = (minutes, rate)
                    edit(key) { $0.respRateBpm = rate }
                }
            }
        }

        private static func stage(_ state: Int?, reversed: Bool) -> String? {
            switch state {
            case 2: return reversed ? "deep" : "light"
            case 3: return reversed ? "light" : "deep"
            case 4: return "rem"
            case 1, 5: return "wake"
            default: return nil
            }
        }

        mutating func sport(_ row: Row) {
            guard let o = object(row.json), let start = Self.int(Self.positive(o, "start_time")), let end = Self.int(Self.positive(o, "end_time")),
                  TimeInterval(end - start) >= MiFitnessExportReader.shortestWorkout else { return }
            let name = row.key.replacingOccurrences(of: "_", with: " ").capitalized
            workouts.append(WearableWorkout(sport: name,
                                            start: Date(timeIntervalSince1970: TimeInterval(start)),
                                            end: Date(timeIntervalSince1970: TimeInterval(end)),
                                            energyKcal: Self.positive(o, "calories"),
                                            avgHr: Self.int(Self.positive(o, "avg_hrm")),
                                            maxHr: Self.int(Self.positive(o, "max_hrm")),
                                            distanceM: Self.positive(o, "distance"),
                                            steps: Self.int(Self.positive(o, "steps"))))
        }
    }
}
