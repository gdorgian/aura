import Foundation

// Pure readers for the Strava and Withings web APIs: the JSON a connection fetched, turned into the same
// `WearableImportResult` an export file of that brand gives, so a live connection and a file write the same
// rows under the same source. No networking here; the app's connection fetches and hands the bytes over.

public enum StravaReader {
    /// `GET /api/v3/athlete/activities` pages: each activity becomes a workout.
    public static func workouts(from data: Data) throws -> [WearableWorkout] {
        guard let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw ImportError.emptyExport("Strava sent no activity list")
        }
        let iso = ISO8601DateFormatter()
        return list.compactMap { a in
            guard let startText = a["start_date"] as? String, let start = iso.date(from: startText),
                  let elapsed = number(a["elapsed_time"]), elapsed > 0 else { return nil }
            let kind = (a["sport_type"] as? String) ?? (a["type"] as? String) ?? "Workout"
            return WearableWorkout(sport: spaced(kind), start: start, end: start.addingTimeInterval(elapsed),
                                   energyKcal: number(a["calories"]),
                                   avgHr: number(a["average_heartrate"]).map { Int($0.rounded()) },
                                   maxHr: number(a["max_heartrate"]).map { Int($0.rounded()) },
                                   distanceM: number(a["distance"]).flatMap { $0 > 0 ? $0 : nil }, steps: nil)
        }
    }

    public static func result(_ workouts: [WearableWorkout]) -> WearableImportResult {
        WearableImportResult(brand: .strava, days: [], sleeps: [],
                             summary: summary(.stravaImport, count: workouts.count, dates: workouts.map(\.start),
                                              counts: ["workouts": workouts.count]),
                             workouts: workouts)
    }

    /// "TrailRun" → "Trail Run".
    static func spaced(_ kind: String) -> String {
        var out = ""
        for (i, c) in kind.enumerated() {
            if i > 0, c.isUppercase { out.append(" ") }
            out.append(c)
        }
        return out
    }
}

public enum WithingsReader {
    /// Withings wraps every answer as `{"status": 0, "body": {...}}`; anything but 0 is an error.
    public static func body(_ data: Data) throws -> [String: Any] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ImportError.emptyExport("Withings sent something that is not JSON")
        }
        let status = number(obj["status"]) ?? -1
        guard status == 0, let body = obj["body"] as? [String: Any] else {
            throw ImportError.emptyExport("Withings answered with status \(Int(status))")
        }
        return body
    }

    /// `measure getmeas`: weight (type 1) per day, the last reading of the day.
    public static func weights(_ body: [String: Any], calendar: Calendar = .current) -> [String: Double] {
        var byDay: [String: (Int, Double)] = [:]
        for group in body["measuregrps"] as? [[String: Any]] ?? [] {
            guard let date = number(group["date"]).map(Int.init) else { continue }
            for m in group["measures"] as? [[String: Any]] ?? [] where number(m["type"]) == 1 {
                guard let value = number(m["value"]), let unit = number(m["unit"]) else { continue }
                let kg = value * pow(10, unit)
                let day = dayKey(Date(timeIntervalSince1970: TimeInterval(date)), calendar)
                if (byDay[day]?.0 ?? .min) < date { byDay[day] = (date, kg) }
            }
        }
        return byDay.mapValues(\.1)
    }

    /// `v2/sleep getsummary`: one session per night, durations in seconds.
    public static func sleeps(_ body: [String: Any]) -> [WearableSleepSession] {
        (body["series"] as? [[String: Any]] ?? []).compactMap { night in
            guard let start = number(night["startdate"]), let end = number(night["enddate"]), end > start else { return nil }
            let d = night["data"] as? [String: Any] ?? [:]
            let minutes = { (key: String) in number(d[key]).map { $0 / 60 } }
            return WearableSleepSession(
                start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end),
                deepMin: minutes("deepsleepduration"), lightMin: minutes("lightsleepduration"),
                remMin: minutes("remsleepduration"), awakeMin: minutes("wakeupduration"),
                totalSleepMin: minutes("total_sleep_time"),
                efficiencyPct: number(d["sleep_efficiency"]).map { $0 <= 1 ? $0 * 100 : $0 },
                avgHr: number(d["hr_average"]).map { Int($0.rounded()) },
                lowestHr: number(d["hr_min"]).map { Int($0.rounded()) },
                respRateBpm: number(d["rr_average"]),
                sleepScore: number(d["sleep_score"]).map { Int($0.rounded()) })
        }
    }

    /// `v2/measure getactivity`: steps, distance and calories per day.
    public static func activity(_ body: [String: Any]) -> [WearableDailyRow] {
        (body["activities"] as? [[String: Any]] ?? []).compactMap { a in
            guard let day = a["date"] as? String else { return nil }
            var row = WearableDailyRow(day: day)
            row.steps = number(a["steps"]).map { Int($0.rounded()) }
            row.distanceM = number(a["distance"])
            row.activeKcal = number(a["calories"])
            row.totalKcal = number(a["totalcalories"])
            row.avgHr = number(a["hr_average"]).map { Int($0.rounded()) }
            row.maxHr = number(a["hr_max"]).map { Int($0.rounded()) }
            return row
        }
    }

    /// Days from activity, weights and nights folded into one result.
    public static func result(weights: [String: Double], sleeps: [WearableSleepSession], activity: [WearableDailyRow],
                              calendar: Calendar = .current) -> WearableImportResult {
        var days = Dictionary(uniqueKeysWithValues: activity.map { ($0.day, $0) })
        for (day, kg) in weights { days[day, default: WearableDailyRow(day: day)].weightKg = kg }
        for night in sleeps {
            let day = dayKey(night.end, calendar)
            var row = days[day, default: WearableDailyRow(day: day)]
            row.totalSleepMin = night.totalSleepMin; row.deepMin = night.deepMin; row.lightMin = night.lightMin
            row.remMin = night.remMin; row.awakeMin = night.awakeMin; row.efficiencyPct = night.efficiencyPct
            row.restingHr = night.lowestHr; row.respRateBpm = night.respRateBpm; row.sleepScore = night.sleepScore
            days[day] = row
        }
        let rows = days.values.sorted { $0.day < $1.day }
        let dates = rows.compactMap { day -> Date? in
            let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = "yyyy-MM-dd"
            return f.date(from: day.day)
        }
        return WearableImportResult(brand: .withings, days: rows, sleeps: sleeps,
                                    summary: summary(.withingsImport, count: rows.count + sleeps.count, dates: dates,
                                                     counts: ["days": rows.count, "sleeps": sleeps.count]))
    }

    static func dayKey(_ date: Date, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}

private func number(_ value: Any?) -> Double? {
    switch value {
    case let n as NSNumber: return n.doubleValue
    case let s as String: return Double(s)
    default: return nil
    }
}

private func summary(_ kind: DataSourceKind, count: Int, dates: [Date], counts: [String: Int]) -> ImportSummary {
    ImportSummary(sourceKind: kind, recordCount: count, earliest: dates.min(), latest: dates.max(), countsByCategory: counts)
}
