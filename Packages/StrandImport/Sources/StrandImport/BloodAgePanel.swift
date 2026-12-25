import Foundation
import WhoopStore

/// Which lab results Blood age may count: nine markers from one day, each an exact number in a unit it accepts.
/// The count on the page, the list of what is missing and the result itself all read this one rule.
public enum BloodAgePanel {
    /// The nine markers, in the paper's order.
    public static let keys = ["albumin", "creatinine", "fasting_glucose", "crp", "lymphocytes_pct", "mcv", "rdw", "alp", "wbc"]

    /// One stored result: `day` is a `yyyy-MM-dd` key, `limit` the sign of a printed limit ("<" in "<0.6").
    public struct Reading: Equatable, Sendable {
        public let day: String
        public let value: Double
        public let unit: String
        public let limit: String?
        public init(day: String, value: Double, unit: String, limit: String? = nil) {
            self.day = day
            self.value = value
            self.unit = unit
            self.limit = limit
        }
    }

    /// Why a marker does not count in a draw.
    public enum Reason: Equatable, Sendable {
        /// Never recorded.
        case absent
        /// Its unit is missing, or not one Blood age accepts for it.
        case unit
        /// A value no blood has in its unit (4800 K/µL): one of the two was read or typed wrong.
        case range(value: Double, unit: String)
        /// Printed as a limit (">10"), or a CRP of 0, which no logarithm takes.
        case inexact
        /// Recorded, but only on other days; the newest of them.
        case otherDay(String)
    }

    public struct Gap: Equatable, Sendable {
        public let key: String
        public let reason: Reason
        public init(key: String, reason: Reason) {
            self.key = key
            self.reason = reason
        }
    }

    /// One day's results: every marker is either in `values`, in the paper's unit, or in `gaps`.
    public struct Draw: Equatable, Sendable {
        /// Nil when nothing was ever recorded.
        public let day: String?
        public let values: [String: Double]
        public let gaps: [Gap]
    }

    /// Every day a marker was measured on, oldest first.
    public static func draws(_ readings: [String: [Reading]]) -> [Draw] {
        Set(keys.flatMap { readings[$0]?.map(\.day) ?? [] }).sorted().map { draw(readings, on: $0) }
    }

    /// The draw nearest to complete, the newest of equals, so a later retest of one marker does not hide a
    /// fuller test.
    public static func fullest(_ readings: [String: [Reading]]) -> Draw {
        draws(readings).reversed().max { $0.values.count < $1.values.count }
            ?? Draw(day: nil, values: [:], gaps: keys.map { Gap(key: $0, reason: .absent) })
    }

    private static func draw(_ readings: [String: [Reading]], on day: String) -> Draw {
        var values: [String: Double] = [:]
        var gaps: [Gap] = []
        for key in keys {
            let all = readings[key] ?? []
            let today = all.filter { $0.day == day }
            // CRP under the lab's lowest reading ("<0.6") is the healthy result and is read at the bound.
            let exact = today.filter { $0.limit == nil || (key == "crp" && ($0.limit == "<" || $0.limit == "≤")) }
            // Of two rows of one day the one that can be used counts, else the last says why not.
            if let last = exact.last(where: { problem(key: key, value: $0.value, unit: $0.unit) == nil }) ?? exact.last {
                if let reason = problem(key: key, value: last.value, unit: last.unit) {
                    gaps.append(Gap(key: key, reason: reason))
                } else {
                    values[key] = convert(key: key, value: last.value, unit: last.unit)
                }
            } else if !today.isEmpty {
                gaps.append(Gap(key: key, reason: .inexact))
            } else {
                gaps.append(Gap(key: key, reason: all.map(\.day).max().map(Reason.otherDay) ?? .absent))
            }
        }
        return Draw(day: day, values: values, gaps: gaps)
    }

    /// Why an exact result cannot be used, or nil.
    private static func problem(key: String, value: Double, unit: String) -> Reason? {
        guard let converted = convert(key: key, value: value, unit: unit) else { return .unit }
        if key == "crp", converted <= 0 { return .inexact }
        return believable[key]?.contains(converted) == false ? .range(value: value, unit: unit) : nil
    }

    /// What blood can hold, in the paper's unit: wide enough for the most ill, so only a value with the wrong unit or
    /// a misread digit falls outside.
    private static let believable: [String: ClosedRange<Double>] = [
        "albumin": 10...80, "creatinine": 15...4000, "fasting_glucose": 1...60, "crp": 0...100,
        "lymphocytes_pct": 1...100, "mcv": 40...160, "rdw": 5...36, "alp": 5...10_000, "wbc": 0.1...999,
    ]

    /// Whether a stored row is the one to show of two that hold the same reading: for Blood age's markers one it can
    /// use, for the others one with a unit.
    public static func usable(_ row: LabMarkerRow) -> Bool {
        guard let value = row.value, keys.contains(row.markerKey) else { return WhoopStore.hasUnit(row) }
        return problem(key: row.markerKey, value: value, unit: row.unit) == nil
    }

    /// The paper's unit for the markers that need a conversion, and the printed units accepted for each,
    /// spelled as `LabUnits` reads them. Any other unit, or none, gives no value: a wrong unit gives a
    /// wrong age, and a missing marker only asks for a result.
    private static let paperUnit = ["albumin": "g/L", "creatinine": "µmol/L", "fasting_glucose": "mmol/L", "crp": "mg/dL"]
    private static let convertible: [String: [String: String]] = [
        "albumin": ["g/l": "g/L", "g/dl": "g/dL"],
        "creatinine": ["µmol/l": "µmol/L", "umol/l": "µmol/L", "mmol/l": "mmol/L", "mg/dl": "mg/dL"],
        "fasting_glucose": ["mmol/l": "mmol/L", "mg/dl": "mg/dL"],
        "crp": ["mg/l": "mg/L", "mg/dl": "mg/dL"],
    ]
    /// Markers printed in the paper's own unit, with the factor for a count per µL.
    private static let sameUnit: [String: [String: Double]] = [
        "lymphocytes_pct": ["%": 1], "rdw": ["%": 1], "mcv": ["fl": 1], "alp": ["u/l": 1, "iu/l": 1],
        "wbc": ["10^9/l": 1, "x10^9/l": 1, "10⁹/l": 1, "x10⁹/l": 1, "k/µl": 1, "k/ul": 1, "10^3/µl": 1,
                "x10^3/µl": 1, "10³/µl": 1, "x10³/µl": 1, "/µl": 0.001, "/ul": 0.001, "cells/µl": 0.001],
    ]

    /// A result in the paper's unit, from the unit the lab printed. Nil when the unit is not one Blood age
    /// accepts for the marker.
    public static func convert(key: String, value v: Double, unit raw: String) -> Double? {
        let unit = raw.lowercased().replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "μ", with: "µ").replacingOccurrences(of: "×", with: "x")
        if let factor = sameUnit[key]?[unit] { return v * factor }
        guard let from = convertible[key]?[unit], let to = paperUnit[key] else { return nil }
        return LabUnits.convert(v, from: from, to: to, key: key)
    }
}
