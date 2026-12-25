#if os(iOS)
import Foundation
import Observation
import StrandAnalytics
import WhoopStore

/// Trends' measured record for the production shell: weekly means of the four lines, and the
/// twelve-week attendance grid, straight off the stored daily rows. The verdict wording is chosen
/// by the copy law's gates in `NoopTrendsScreen`, from these same numbers.
struct NoopTrendsRecord: Equatable {
    /// Weekly means, oldest → newest, for the last 52 weeks ending this week. Nil for a week with no value.
    var restingPulse: [Double?] = []
    var variability: [Double?] = []
    /// Hours asleep.
    var sleep: [Double?] = []
    /// ml/kg/min, from the stored VO₂max estimate.
    var capacity: [Double?] = []
    /// The last 84 days, oldest → newest: 0 nothing recorded · 1 slept, worn · 2 moved as well.
    var attendance: [Int] = []
    /// Monday of each week, aligned with the weekly series.
    var weekStarts: [Date] = []
    /// The need every sleep surface measures against (`SleepModel.debtNeedMin`), in minutes.
    var needMin: Double = 0
    /// Weekly mean of how far each night's onset sat from the wearer's own usual onset, in minutes.
    var drift: [Double?] = []
    /// Minutes asleep per recorded night, oldest → newest, for "nights over your need".
    var nights: [Night] = []
    struct Night: Equatable { let day: Date; let minutes: Double }
    var throughDay: Date?
    var loaded = false
    var readFailed = false

    static let weeks = 52

    static func build(days: [DailyMetric], capacityDays: [(day: String, value: Double)],
                      sessions: [CachedSleepSession] = [],
                      now: Date = Date(), calendar: Calendar = .current,
                      resolvedDaily: [String: [String: Double]]? = nil) -> NoopTrendsRecord {
        var cal = calendar
        cal.firstWeekday = 2
        let thisWeek = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? cal.startOfDay(for: now)
        let starts: [Date] = (0..<weeks).compactMap {
            cal.date(byAdding: .weekOfYear, value: $0 - (weeks - 1), to: thisWeek)
        }
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"

        func weekly(_ rows: [(String, Double)]) -> [Double?] {
            let samples = rows.compactMap { key, value -> DatedChartSeries.Sample? in
                guard value.isFinite, value > 0, let date = HistoryDateWindow.date(dayKey: key, timeZone: cal.timeZone) else { return nil }
                return .init(date: date, value: value)
            }
            return DatedChartSeries(samples: samples).weeklyAverages(startingOn: starts, through: now, calendar: cal)
        }

        var record = NoopTrendsRecord()
        record.weekStarts = starts
        record.restingPulse = weekly(resolvedDaily?["rhr"].map { $0.map { ($0.key, $0.value) } }
            ?? days.compactMap { d in d.restingHr.map { (d.day, Double($0)) } })
        record.variability = weekly(resolvedDaily?["hrv"].map { $0.map { ($0.key, $0.value) } }
            ?? days.compactMap { d in d.avgHrv.map { (d.day, $0) } })
        record.sleep = weekly(resolvedDaily?["sleep_total_min"].map { $0.map { ($0.key, $0.value / 60) } }
            ?? days.compactMap { d in d.totalSleepMin.map { (d.day, $0 / 60) } })
        record.capacity = weekly(capacityDays.map { ($0.day, $0.value) })

        let byDay = Dictionary(days.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
        let today = cal.startOfDay(for: now)
        record.attendance = (0..<84).map { offset in
            guard let date = cal.date(byAdding: .day, value: offset - 83, to: today),
                  let row = byDay[parser.string(from: date)],
                  (row.totalSleepMin ?? 0) > 0 else { return 0 }
            return (row.exerciseCount ?? 0) > 0 ? 2 : 1
        }
        record.needMin = SleepModel.debtNeedMin(days: days)
        record.nights = days.compactMap { d in
            guard let m = d.totalSleepMin, m > 0, let date = parser.date(from: d.day) else { return nil }
            return Night(day: date, minutes: m)
        }

        // Bedtime drift: each onset's circular distance from the usual onset (the circular mean of
        // every onset in the year), averaged per week.
        let onsets: [(date: Date, minute: Double)] = sessions.map { session in
            let d = Date(timeIntervalSince1970: TimeInterval(session.effectiveStartTs))
            let c = cal.dateComponents([.hour, .minute], from: d)
            return (d, Double((c.hour ?? 0) * 60 + (c.minute ?? 0)))
        }.filter { onset in starts.first.map { onset.date >= $0 } ?? false }
        if !onsets.isEmpty {
            let angles = onsets.map { $0.minute / 1440 * 2 * .pi }
            let usual = atan2(angles.map(sin).reduce(0, +), angles.map(cos).reduce(0, +)) / (2 * .pi) * 1440
            var sums = Array(repeating: 0.0, count: weeks), counts = Array(repeating: 0, count: weeks)
            for onset in onsets {
                guard let first = starts.first,
                      let index = cal.dateComponents([.weekOfYear], from: first, to: onset.date).weekOfYear,
                      (0..<weeks).contains(index) else { continue }
                var diff = abs(onset.minute - usual).truncatingRemainder(dividingBy: 1440)
                if diff > 720 { diff = 1440 - diff }
                sums[index] += diff; counts[index] += 1
            }
            record.drift = (0..<weeks).map { counts[$0] > 0 ? sums[$0] / Double(counts[$0]) : nil }
        } else {
            record.drift = Array(repeating: nil, count: weeks)
        }
        record.throughDay = today
        record.loaded = true
        return record
    }
}

/// Saved with the values Trends' first page and Rhythm draw; `nights` (one per recorded night) stays out.
extension NoopTrendsRecord: Codable {
    enum CodingKeys: String, CodingKey {
        case restingPulse, variability, sleep, capacity, weekStarts, needMin, drift
    }
}

/// Trends as last loaded, kept in Caches so a cold launch draws the page filled while the fresh load runs
/// (2 to 6 s after launch). One small file (6 to 7 KB with a full year), read off the main thread before the tabs are built
/// ahead, written off it only when the values changed. Used only in the week it was made for: Trends' lines
/// are weekly and body age is worked out once a week, so within that week they are what the page shows anyway.
struct NoopTrendsSnapshot: Codable {
    var deviceId: String
    /// `NoopAgesRecord.weekEnd` of the week it was made in, as a day key.
    var week: String
    var trends: NoopTrendsRecord
    var ages: NoopAgesRecord

    private static var url: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("trends-snapshot.json")
    }
    private static let writes = DispatchQueue(label: "aura.trends-snapshot.write", qos: .utility)

    /// Demo and sample data never reach the file, and a demo launch draws none of it.
    private static var off: Bool {
        #if DEBUG
        return AppleDemoSeeder.requested || CommandLine.arguments.contains("--noop-ages-sample")
            || UserDefaults.standard.bool(forKey: "noop.debug.agesSample")
        #else
        return false
        #endif
    }

    private static func week(_ now: Date = Date()) -> String { Repository.localDayKey(NoopAgesRecord.weekEnd(now)) }

    /// The saved snapshot, when it was made this week.
    @MainActor static func read() async -> NoopTrendsSnapshot? {
        guard !off, let url else { return nil }
        let saved = await Task.detached(priority: .userInitiated) {
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(NoopTrendsSnapshot.self, from: $0) }
        }.value
        return saved?.week == week() ? saved : nil
    }

    /// Saves both records once each is from a full load of this device's data.
    @MainActor static func save(deviceId: String, trends: NoopTrendsRecord, ages: NoopAgesRecord) {
        guard !off, let url, trends.loaded, !trends.readFailed, ages.loaded else { return }
        let snapshot = NoopTrendsSnapshot(deviceId: deviceId, week: week(), trends: trends, ages: ages)
        writes.async {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            guard let data = try? encoder.encode(snapshot), data != (try? Data(contentsOf: url)) else { return }
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// For a reset or a restore: what is saved no longer describes this phone's record.
    static func forget() {
        if let url { try? FileManager.default.removeItem(at: url) }
    }
}

@MainActor
@Observable
final class NoopTrendsStore {
    private(set) var record = NoopTrendsRecord() { didSet { revision &+= 1 } }
    /// Counts the record's changes: a hidden tab is redrawn only when this moves (`NoopHeldWhenHidden`).
    @ObservationIgnored private(set) var revision = 0
    @ObservationIgnored private var loadingDeviceId: String?
    @ObservationIgnored private var requestId = UUID()

    func record(for deviceId: String) -> NoopTrendsRecord { loadingDeviceId == deviceId ? record : NoopTrendsRecord() }

    /// The record last saved for `deviceId` (`NoopTrendsSnapshot`), drawn until the first load replaces it.
    func seed(_ saved: NoopTrendsRecord, deviceId: String) {
        guard loadingDeviceId == nil else { return }
        loadingDeviceId = deviceId
        record = saved
    }

    func load(from repo: Repository) async {
        guard repo.loaded else { return }
        let device = repo.deviceId
        if loadingDeviceId != device, record != NoopTrendsRecord() { record = NoopTrendsRecord() }
        loadingDeviceId = device
        let request = UUID()
        requestId = request
        let sequence = repo.refreshSeq
        // The verdict compares two halves of a window, so a device switch inside it must not read as a change.
        // HRV and resting HR keep one scale by matching; sleep minutes read the same on every
        // device, so a night from another device simply counts.
        let payload = await NoopTrendDailyHistory.loadWithSources(from: repo, oneDeviceKeys: ["hrv", "rhr"])
        let resolvedDaily = payload.values
        let capacity = (resolvedDaily["cap"] ?? [:]).map { (day: $0.key, value: $0.value) }
        let sessions = await repo.allSleepSessions()
        guard !Task.isCancelled, requestId == request, repo.deviceId == device, repo.refreshSeq == sequence else { return }
        // A failed refresh must not replace the same device's visible history with an empty chart.
        if payload.readFailed && resolvedDaily.values.allSatisfy(\.isEmpty) && record.loaded {
            if !record.readFailed { record.readFailed = true }
            return
        }
        var next = NoopTrendsRecord.build(days: repo.days, capacityDays: capacity,
                                        sessions: sessions.isEmpty ? repo.sleeps : sessions,
                                        resolvedDaily: resolvedDaily)
        next.readFailed = payload.readFailed
        if next != record { record = next }
    }
}
/// One source policy for the four metrics shared by Trends and the daily explorer.
@MainActor
enum NoopTrendDailyHistory {
    static func load(from repo: Repository) async -> [String: [String: Double]] {
        await loadWithSources(from: repo).values
    }
    static func sourceLabel(_ source: String) -> String {
        if source == Repository.appleHealthSource { return "Apple Health" }
        if source.hasSuffix("-noop") { return "Aura computed" }
        if source == Repository.whoopSource { return "WHOOP import" }
        if source == Repository.fitbitHealthSource { return Repository.fitbitHealthName }
        if Repository.wearableImportSources.contains(source) { return "Wearable import" }
        return "Recorded strap source"
    }
    /// Which device a resolved point came from (`Repository.deviceGroup`). The strap's own rows and a WHOOP import
    /// count as one, and so do a Fitbit's sources.
    static func deviceGroup(_ source: String) -> String {
        Repository.deviceGroup(source)
    }

    /// One device's readings only: the newest. Devices read these differently (Apple reports SDNN, most
    /// others RMSSD, and even RMSSD differs by sensor), so a line across two of them shows the switch, not
    /// the body. Older devices' rows stay stored and in backups; they are only left out of this line.
    static func currentDevicePoints(_ points: [ResolvedMetricPoint]) -> [ResolvedMetricPoint] {
        guard let newest = points.max(by: { $0.day < $1.day }) else { return points }
        return points.filter { deviceGroup($0.source) == deviceGroup(newest.source) }
    }

    static func loadWithSources(from repo: Repository, oneDeviceKeys: Set<String> = ["hrv"]) async -> (values: [String: [String: Double]], sources: [String: [String: String]], readFailed: Bool) {
        var sources: [String: [String: String]] = [:]
        var readFailed = false
        func series(_ key: String, alias: String? = nil, source: String = Repository.whoopSource) async -> [String: Double] {
            // HRV and resting HR are one line across devices, another device's nights matched onto the main
            // device's scale; a device not yet matched stays off a one-scale line.
            if source == Repository.whoopSource, DeviceMatch.kind(forKey: key) != nil {
                let combined = await repo.combinedSeries(key: key, fullHistory: true,
                                                         dropUnmatched: oneDeviceKeys.contains(key))
                readFailed = readFailed || combined.readFailed
                // A one-scale reading after a switch it cannot match keeps only the device worn now.
                var kept = combined.points
                if oneDeviceKeys.contains(key), kept.contains(where: \.ownScale),
                   let newest = kept.max(by: { $0.day < $1.day }) {
                    kept = kept.filter { deviceGroup($0.source) == deviceGroup(newest.source) }
                }
                sources[alias ?? key] = Dictionary(kept.map {
                    ($0.day, sourceLabel($0.source) + ($0.measured == nil ? "" : " · matched"))
                }, uniquingKeysWith: { _, last in last })
                return Dictionary(kept.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
            }
            let result = await repo.resolvedSeries(key: key, source: source, fullHistory: true)
            readFailed = readFailed || result.readFailed
            let kept = oneDeviceKeys.contains(key) ? currentDevicePoints(result.points) : result.points
            sources[alias ?? key] = Dictionary(kept.map { ($0.day, sourceLabel($0.source)) }, uniquingKeysWith: { _, last in last })
            return Dictionary(kept.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        }
        var result: [String: [String: Double]] = [:]
        for key in ["rhr", "hrv", "sleep_total_min"] { result[key] = await series(key) }
        result["cap"] = await series("vo2max_est", alias: "cap")
        if result["cap"]?.isEmpty != false {
            result["cap"] = await series("vo2max", alias: "cap", source: Repository.appleHealthSource)
        }
        return (result, sources, readFailed)
    }
}
#endif
