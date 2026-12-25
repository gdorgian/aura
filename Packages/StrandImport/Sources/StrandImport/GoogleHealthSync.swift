import Foundation

/// The rest of a Fitbit's record from the Google Health API, beside `GoogleHealthDaily`'s daily values: its
/// nights (`sleep`), its heart rate (`heart-rate`, one value a minute), its day totals (steps, active energy),
/// its workouts (`exercise`) and the paired tracker (battery, model, last sync). Kept free of networking and sign-in so it
/// runs in the package tests; the app makes the requests. Reference: developers.google.com/health.
public enum GoogleHealthSync {
    public static let base = GoogleHealthDaily.base
    /// Only what the user's Google wearables measured, not the phone's step counter or another app.
    public static let wearables = "users/me/dataSourceFamilies/google-wearables"
    public static let pairedDevicesURL = URL(string: "https://health.googleapis.com/v4/users/me/pairedDevices")!
    /// Google answers at most this many days of heart rate per rollup.
    public static let heartRateWindowDays = 14
    /// And at most this many days of a day total.
    public static let dayTotalWindowDays = 90

    /// The sign-in permissions Aura asks for, all read-only.
    public enum Scope: String, CaseIterable, Sendable {
        case metrics = "https://www.googleapis.com/auth/googlehealth.health_metrics_and_measurements.readonly"
        case sleep = "https://www.googleapis.com/auth/googlehealth.sleep.readonly"
        case activity = "https://www.googleapis.com/auth/googlehealth.activity_and_fitness.readonly"
        /// The paired tracker: battery, model, last sync.
        case settings = "https://www.googleapis.com/auth/googlehealth.settings.readonly"
    }

    /// The day totals Aura reads (`dailyRollUp`).
    public static let dayTotalTypes = ["steps", "active-energy-burned"]

    // MARK: Requests

    /// One page of nights ending on `fromDay` (`yyyy-MM-dd`, the user's calendar) or later, one per sleep with
    /// Google's main night marked (`reconcile`; Google allows 25 a page and filters sleep by its end only).
    public static func sleepURL(fromDay: String, pageToken: String? = nil) -> URL {
        var query = [("filter", "sleep.interval.civil_end_time >= \"\(fromDay)\""), ("pageSize", "25"),
                     ("dataSourceFamily", wearables)]
        if let pageToken { query.append(("pageToken", pageToken)) }
        return URL(string: "\(base)/sleep/dataPoints:reconcile?" + encoded(query))!
    }

    /// One page of workouts that began on `fromDay` (the user's calendar) or later; Google allows 25 a page.
    public static func exerciseURL(fromDay: String, pageToken: String? = nil) -> URL {
        var query = [("filter", "exercise.interval.civil_start_time >= \"\(fromDay)\""), ("pageSize", "25"),
                     ("dataSourceFamily", wearables)]
        if let pageToken { query.append(("pageToken", pageToken)) }
        return URL(string: "\(base)/exercise/dataPoints:reconcile?" + encoded(query))!
    }

    /// A minute-by-minute heart rate rollup for `from..<to`, at most `heartRateWindowDays` long (POST).
    public static let heartRateURL = URL(string: "\(base)/heart-rate/dataPoints:rollUp")!

    public static func heartRateBody(from: Date, to: Date, pageToken: String? = nil) -> Data {
        var body: [String: Any] = ["range": ["startTime": rfc3339(from), "endTime": rfc3339(to)],
                                   "windowSize": "60s", "pageSize": 10_000, "dataSourceFamily": wearables]
        if let pageToken { body["pageToken"] = pageToken }
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
    }

    /// Day totals of `type` (one of `dayTotalTypes`) (POST).
    public static func dayTotalURL(_ type: String) -> URL {
        URL(string: "\(base)/\(type)/dataPoints:dailyRollUp")!
    }

    /// The days `fromDay` through `toDay`, at most `dayTotalWindowDays` of them.
    public static func dayTotalBody(fromDay: String, toDay: String, pageToken: String? = nil) -> Data {
        guard let start = civil(fromDay), let lastDay = date(day: toDay),
              let end = civil(dayString(lastDay.addingTimeInterval(36 * 3_600))) else { return Data() }
        var body: [String: Any] = ["range": ["start": start, "end": end], "windowSizeDays": 1, "pageSize": 1_000,
                                   "dataSourceFamily": wearables]
        if let pageToken { body["pageToken"] = pageToken }
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
    }

    // MARK: Responses

    /// A night or nap as Google recorded it.
    public struct Night: Equatable, Sendable {
        public var session: WearableSleepSession
        /// Google's main sleep of the day (the rest are naps).
        public var isMain: Bool
    }

    /// The nights in one `sleepURL` page, and the next page token.
    public static func nights(_ data: Data) throws -> (nights: [Night], next: String?) {
        let root = try object(data)
        var out: [Night] = []
        for point in root["dataPoints"] as? [[String: Any]] ?? [] {
            guard let sleep = point["sleep"] as? [String: Any],
                  let interval = sleep["interval"] as? [String: Any],
                  let start = date(rfc: interval["startTime"]), let end = date(rfc: interval["endTime"]),
                  end > start else { continue }
            let stages: [WearableSleepStageInterval] = (sleep["stages"] as? [[String: Any]] ?? []).compactMap { s -> WearableSleepStageInterval? in
                guard let name = stageName(s["type"]), let a = date(rfc: s["startTime"]), let b = date(rfc: s["endTime"]),
                      b > a else { return nil }
                return WearableSleepStageInterval(stage: name, start: a, end: b)
            }.sorted { $0.start < $1.start }
            let summary = sleep["summary"] as? [String: Any] ?? [:]
            func minutes(_ names: Set<String>) -> Double? {
                let total = stages.filter { names.contains($0.stage) }.reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) }
                return stages.isEmpty ? nil : total / 60
            }
            let asleep = GoogleHealthDaily.number(summary["minutesAsleep"]) ?? minutes(["light", "deep", "rem"])
            let inPeriod = GoogleHealthDaily.number(summary["minutesInSleepPeriod"]) ?? end.timeIntervalSince(start) / 60
            let meta = sleep["metadata"] as? [String: Any] ?? [:]
            let session = WearableSleepSession(
                start: start, end: end, deepMin: minutes(["deep"]), lightMin: minutes(["light"]), remMin: minutes(["rem"]),
                awakeMin: GoogleHealthDaily.number(summary["minutesAwake"]) ?? minutes(["wake"]),
                totalSleepMin: asleep,
                efficiencyPct: asleep.flatMap { inPeriod > 0 ? min(100, $0 / inPeriod * 100) : nil },
                stages: stages)
            out.append(Night(session: session, isMain: meta["mainSleep"] as? Bool ?? false))
        }
        return (out.sorted { $0.session.start < $1.session.start }, nextToken(root))
    }

    /// A workout as Google recorded it. Its energy is the whole the body burned in that time, resting included.
    public struct Session: Equatable, Sendable {
        public var workout: WearableWorkout
        /// Its length without the pauses, where Google gives one.
        public var activeSeconds: Double?
    }

    /// The workouts in one `exerciseURL` page, and the next page token. One under a minute is left out, and a
    /// figure of zero is one the tracker did not measure.
    public static func workouts(_ data: Data) throws -> (sessions: [Session], next: String?) {
        let root = try object(data)
        func positive(_ any: Any?) -> Double? { GoogleHealthDaily.number(any).flatMap { $0 > 0 ? $0 : nil } }
        let sessions = (root["dataPoints"] as? [[String: Any]] ?? []).compactMap { point -> Session? in
            guard let exercise = point["exercise"] as? [String: Any], let interval = exercise["interval"] as? [String: Any],
                  let start = date(rfc: interval["startTime"]), let end = date(rfc: interval["endTime"]),
                  end.timeIntervalSince(start) >= 60 else { return nil }
            let summary = exercise["metricsSummary"] as? [String: Any] ?? [:]
            return Session(
                workout: WearableWorkout(sport: sportName(exercise["exerciseType"]), start: start, end: end,
                                         energyKcal: positive(summary["caloriesKcal"]),
                                         avgHr: positive(summary["averageHeartRateBeatsPerMinute"]).map { Int($0.rounded()) },
                                         maxHr: nil, distanceM: positive(summary["distanceMillimeters"]).map { $0 / 1_000 },
                                         steps: positive(summary["steps"]).map { Int($0.rounded()) }),
                activeSeconds: (exercise["activeDuration"] as? String).flatMap { positive(String($0.dropLast())) })
        }
        return (sessions.sorted { $0.workout.start < $1.workout.start }, nextToken(root))
    }

    /// The minute values in one heart rate rollup page, stamped at each minute's start, and the next page token.
    public static func heartRate(_ data: Data) throws -> (points: [WearableHeartPoint], next: String?) {
        let root = try object(data)
        let points: [WearableHeartPoint] = (root["rollupDataPoints"] as? [[String: Any]] ?? []).compactMap { p -> WearableHeartPoint? in
            guard let start = date(rfc: p["startTime"]), let hr = p["heartRate"] as? [String: Any],
                  let bpm = GoogleHealthDaily.number(hr["beatsPerMinuteAvg"]), bpm > 0 else { return nil }
            return WearableHeartPoint(ts: Int(start.timeIntervalSince1970), bpm: Int(bpm.rounded()))
        }
        return (points.sorted { $0.ts < $1.ts }, nextToken(root))
    }

    /// Adds one day total page of `type` to `days` (keyed `yyyy-MM-dd`) and returns the next page token.
    public static func dayTotals(_ data: Data, type: String, into days: inout [String: GoogleHealthDay]) throws -> String? {
        let root = try object(data)
        for p in root["rollupDataPoints"] as? [[String: Any]] ?? [] {
            guard let civil = p["civilStartTime"] as? [String: Any], let day = GoogleHealthDaily.dayKey(civil["date"])
            else { continue }
            var entry = days[day] ?? GoogleHealthDay()
            switch type {
            case "steps":
                entry.steps = (p["steps"] as? [String: Any]).flatMap { GoogleHealthDaily.number($0["countSum"]) }
                    .map { Int($0.rounded()) }
            case "active-energy-burned":
                entry.activeKcal = (p["activeEnergyBurned"] as? [String: Any]).flatMap { GoogleHealthDaily.number($0["kcalSum"]) }
            default:
                continue
            }
            days[day] = entry
        }
        return nextToken(root)
    }

    /// A tracker or scale paired to the user's Google account.
    public struct Device: Equatable, Sendable {
        public var model: String?
        /// 0-100.
        public var batteryLevel: Int?
        /// Google's word for it: High, Medium, Low or Empty.
        public var batteryStatus: String?
        /// When the tracker last synced with the Google Health app.
        public var lastSync: Date?
        public var isTracker: Bool
    }

    public static func devices(_ data: Data) throws -> [Device] {
        let root = try object(data)
        return (root["pairedDevices"] as? [[String: Any]] ?? []).map { d -> Device in
            Device(model: (d["deviceVersion"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                   batteryLevel: GoogleHealthDaily.number(d["batteryLevel"]).map { Int($0.rounded()) },
                   batteryStatus: (d["batteryStatus"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                   lastSync: date(rfc: d["lastSyncTime"]), isTracker: d["deviceType"] as? String == "TRACKER")
        }
    }

    // MARK: Helpers

    /// Google's stage words in the stage names the hypnogram reads; a classic log's restless minutes count as wake.
    static func stageName(_ any: Any?) -> String? {
        switch (any as? String)?.uppercased() {
        case "LIGHT", "ASLEEP": return "light"
        case "DEEP": return "deep"
        case "REM": return "rem"
        case "AWAKE", "RESTLESS": return "wake"
        default: return nil
        }
    }

    /// Google's activity type in the names Aura gives an Apple Health workout, so both copies of one session match.
    static func sportName(_ type: Any?) -> String {
        switch (type as? String)?.uppercased() {
        case "RUNNING", "TREADMILL", "TRAIL_RUN", "TRACK_RUN", "INCLINE_RUN", "STROLLER_RUN", "ULTRA_RUNNING", "SKYRUNNING":
            return "Running"
        case "WALKING", "TREADMILL_WALK", "INCLINE_WALK", "POWER_WALKING", "RACE_WALKING", "NORDIC_WALKING", "DOG_WALKING",
             "STROLLER_WALK", "WALK_WITH_WEIGHTS":
            return "Walking"
        case "HIKING", "BACKPACKING", "RUCKING": return "Hiking"
        case "BIKING", "OUTDOOR_BIKE", "STATIONARY_BIKE", "MOUNTAIN_BIKE", "ELECTRIC_BIKE", "GRAVEL_BIKING", "BIKEPACKING",
             "BMX", "CYCLOCROSS", "TRACK_CYCLING", "HAND_CYCLING", "SPINNING", "SOULCYCLE", "ASSAULT_BIKE":
            return "Cycling"
        case "WEIGHTS", "WEIGHTLIFTING", "OLYMPIC_WEIGHTLIFTING", "POWERLIFTING", "FREE_WEIGHTS", "WEIGHT_MACHINES",
             "STRENGTH_TRAINING", "FUNCTIONAL_STRENGTH_TRAINING", "BODY_WEIGHT", "CALISTHENICS", "RESISTANCE_BANDS", "TRX":
            return LiftingImporter.sport
        case "HIIT", "INTERVAL_WORKOUT", "TABATA_WORKOUT", "CIRCUIT_TRAINING", "BOOTCAMP": return "HIIT"
        case "CORE_TRAINING": return "Core training"
        case "YOGA", "YOGA_ACRO", "YOGA_AERIAL", "YOGA_ASHTANGA", "YOGA_BIKRAM", "YOGA_HATHA", "YOGA_KUNDALINI", "YOGA_POWER",
             "YOGA_RESTORATIVE", "YOGA_VINYASA", "YOGA_YIN", "COREPOWER_YOGA":
            return "Yoga"
        case "PILATES", "MAT_PILATES", "PILATES_REFORMER", "CLUB_PILATES": return "Pilates"
        case "ROWING", "ROWING_MACHINE", "ROW_HOUSE": return "Rowing"
        case "ELLIPTICAL": return "Elliptical"
        case "STAIRCLIMBER": return "Stairs"
        case "JUMPING_ROPE": return "Jump rope"
        case "BOXING", "KICKBOXING", "CARDIO_KICKBOXING": return "Boxing"
        case "BASKETBALL": return "Basketball"
        case "SOCCER", "FUTSAL": return "Soccer"
        case "FOOTBALL_AMERICAN", "FLAG_FOOTBALL": return "Football"
        case "BASEBALL": return "Baseball"
        case "BADMINTON": return "Badminton"
        case "TENNIS": return "Tennis"
        case "TABLE_TENNIS": return "Table tennis"
        case "VOLLEYBALL", "VOLLEYBALL_BEACH": return "Volleyball"
        case "SQUASH", "RACQUETBALL": return "Squash"
        case "MARTIAL_ARTS", "MIXED_MARTIAL_ARTS", "KARATE", "JUDO", "JIU_JITSU", "TAEKWONDO", "KUNG_FU", "MUAY_THAI",
             "KRAV_MAGA", "AIKIDO", "TAI_CHI":
            return "Martial arts"
        case "DANCING", "DANCE_CARDIO", "ZUMBA", "BALLET", "BALLROOM_DANCE", "HIP_HOP", "SALSA": return "Dancing"
        case "GOLF": return "Golf"
        case "CLIMBING", "INDOOR_CLIMBING", "ROCK_CLIMBING", "BOULDERING": return "Climbing"
        case "SKIING", "DOWNHILL_SKI", "CROSS_COUNTRY_SKI", "BACKCOUNTRY_SKIING": return "Skiing"
        case "SNOWBOARDING": return "Snowboarding"
        case "SWIMMING", "SWIMMING_POOL", "SWIMMING_OPEN_WATER": return "Swimming"
        case "SURFING": return "Surfing"
        case "KAYAKING", "CANOEING", "PADDLEBOARDING", "OUTRIGGER_CANOEING": return "Paddling"
        default: return "Workout"
        }
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.coderReadCorrupt)
        }
        return root
    }

    private static func nextToken(_ root: [String: Any]) -> String? {
        let next = root["nextPageToken"] as? String
        return next?.isEmpty == false ? next : nil
    }

    private static func encoded(_ query: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return query.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.1)" }
            .joined(separator: "&")
    }

    static func rfc3339(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    /// An RFC 3339 time, with or without fractions of a second.
    /// Made once: a sync parses a time for every sample, and making a formatter each time kept a core busy
    /// (phone profile, 6 Dec 2026).
    private static let rfcFractional = SharedISO8601Formatter([.withInternetDateTime, .withFractionalSeconds])
    private static let rfcWhole = SharedISO8601Formatter([.withInternetDateTime])

    static func date(rfc any: Any?) -> Date? {
        guard let s = any as? String else { return nil }
        return rfcFractional.date(from: s) ?? rfcWhole.date(from: s)
    }

    /// `yyyy-MM-dd` in the user's own calendar.
    static func dayString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; f.timeZone = .current
        return f.string(from: date)
    }

    static func date(day: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; f.timeZone = .current
        return f.date(from: day)
    }

    /// `2026-11-24` as Google's civil time at the start of that day.
    static func civil(_ day: String) -> [String: Any]? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return ["date": ["year": parts[0], "month": parts[1], "day": parts[2]], "time": ["hours": 0]]
    }
}
