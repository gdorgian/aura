import Foundation

/// One day of a Fitbit's figures from the Google Health API: the night's HRV, skin temperature, resting HR,
/// SpO₂ and breathing, and the day's totals (`GoogleHealthSync.dayTotals`).
public struct GoogleHealthDay: Equatable, Sendable {
    /// RMSSD in ms, the measure the strap's HRV uses too.
    public var hrvMs: Double?
    public var restingHr: Int?
    /// Mean skin temperature during the night, °C.
    public var nightlySkinC: Double?
    /// Google's baseline for it: the median of the last 30 nights, °C.
    public var baselineSkinC: Double?
    /// The night's average SpO₂, %.
    public var spo2Pct: Double?
    /// The night's breathing rate, breaths a minute.
    public var respRateBpm: Double?
    public var steps: Int?
    public var activeKcal: Double?
    /// VO₂ max, ml/kg/min.
    public var vo2max: Double?

    public init(hrvMs: Double? = nil, restingHr: Int? = nil, nightlySkinC: Double? = nil, baselineSkinC: Double? = nil,
                spo2Pct: Double? = nil, respRateBpm: Double? = nil, steps: Int? = nil, activeKcal: Double? = nil,
                vo2max: Double? = nil) {
        self.hrvMs = hrvMs; self.restingHr = restingHr
        self.nightlySkinC = nightlySkinC; self.baselineSkinC = baselineSkinC
        self.spo2Pct = spo2Pct; self.respRateBpm = respRateBpm
        self.steps = steps; self.activeKcal = activeKcal; self.vo2max = vo2max
    }

    /// The night against the baseline, °C; nil without both.
    public var skinDeviationC: Double? {
        guard let nightlySkinC, let baselineSkinC else { return nil }
        return nightlySkinC - baselineSkinC
    }
}

/// Reading the Google Health API's daily data types (`users.dataTypes.dataPoints.list`). Kept free of
/// networking and sign-in so it runs in the package tests; the app makes the requests.
/// Reference: developers.google.com/health/reference/rest/v4/users.dataTypes.dataPoints.
public enum GoogleHealthDaily {
    public static let base = "https://health.googleapis.com/v4/users/me/dataTypes"

    public enum Kind: String, CaseIterable, Sendable {
        case heartRateVariability = "daily-heart-rate-variability"
        case restingHeartRate = "daily-resting-heart-rate"
        case skinTemperature = "daily-sleep-temperature-derivations"
        case oxygenSaturation = "daily-oxygen-saturation"
        case respiratoryRate = "daily-respiratory-rate"
        case vo2Max = "daily-vo2-max"

        /// The figures of a night, which make up the day's record. VO₂ max is no part of it and is read on its own.
        public static let nightly = allCases.filter { $0 != .vo2Max }

        /// The JSON member a data point of this kind carries its value in.
        var member: String {
            switch self {
            case .heartRateVariability: return "dailyHeartRateVariability"
            case .restingHeartRate: return "dailyRestingHeartRate"
            case .skinTemperature: return "dailySleepTemperatureDerivations"
            case .oxygenSaturation: return "dailyOxygenSaturation"
            case .respiratoryRate: return "dailyRespiratoryRate"
            case .vo2Max: return "dailyVo2Max"
            }
        }
    }

    /// One page of `kind` for the days from `fromDay` (`yyyy-MM-dd`, the user's own calendar) onward.
    public static func listURL(_ kind: Kind, fromDay: String, pageToken: String? = nil) -> URL {
        let field = kind.rawValue.replacingOccurrences(of: "-", with: "_") + ".date"
        var query = [("filter", "\(field) >= \"\(fromDay)\""), ("pageSize", "1000")]
        if let pageToken { query.append(("pageToken", pageToken)) }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = query.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.1)" }
        return URL(string: "\(base)/\(kind.rawValue)/dataPoints?" + encoded.joined(separator: "&"))!
    }

    /// Adds one response page of `kind` to `days` (keyed `yyyy-MM-dd`) and returns the next page token.
    public static func fold(_ data: Data, kind: Kind, into days: inout [String: GoogleHealthDay]) throws -> String? {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.coderReadCorrupt)
        }
        for point in root["dataPoints"] as? [[String: Any]] ?? [] {
            guard let value = point[kind.member] as? [String: Any],
                  let day = dayKey(value["date"]) else { continue }
            var entry = days[day] ?? GoogleHealthDay()
            switch kind {
            case .heartRateVariability:
                entry.hrvMs = number(value["averageHeartRateVariabilityMilliseconds"]).flatMap { $0 > 0 ? $0 : nil }
            case .restingHeartRate:
                entry.restingHr = number(value["beatsPerMinute"]).flatMap { $0 > 0 ? Int($0.rounded()) : nil }
            case .skinTemperature:
                entry.nightlySkinC = number(value["nightlyTemperatureCelsius"])
                entry.baselineSkinC = number(value["baselineTemperatureCelsius"])
            case .oxygenSaturation:
                entry.spo2Pct = number(value["averagePercentage"]).flatMap { $0 > 0 ? $0 : nil }
            case .respiratoryRate:
                entry.respRateBpm = number(value["breathsPerMinute"]).flatMap { $0 > 0 ? $0 : nil }
            case .vo2Max:
                entry.vo2max = number(value["vo2Max"]).flatMap { $0 > 0 && $0 <= 100 ? $0 : nil }
            }
            days[day] = entry
        }
        let next = root["nextPageToken"] as? String
        return next?.isEmpty == false ? next : nil
    }

    /// `{"year": 2026, "month": 11, "day": 24}` as `2026-11-24`.
    static func dayKey(_ any: Any?) -> String? {
        guard let d = any as? [String: Any], let y = number(d["year"]), let m = number(d["month"]),
              let dd = number(d["day"]) else { return nil }
        return String(format: "%04d-%02d-%02d", Int(y), Int(m), Int(dd))
    }

    /// int64 values arrive as JSON strings, other numbers as numbers; NaN and infinity are dropped.
    static func number(_ any: Any?) -> Double? {
        let value: Double?
        switch any {
        case let n as NSNumber: value = n.doubleValue
        case let s as String: value = Double(s)
        default: value = nil
        }
        return value.flatMap { $0.isFinite ? $0 : nil }
    }
}
