import Foundation
import WhoopStore

/// One person, one weight: a body measure is one series however many places measured it,
/// a scale, Apple Health, the log, Body or Hevy. On a day with several readings the newest counts, the rule the
/// profile weight follows. Each day keeps the name of the place its reading came from.
enum NoopBodySeries {
    struct Reading: Equatable {
        let day: String
        let value: Double
        let source: String
    }

    enum Measure {
        case weight, bodyFat, bmi, leanMass
    }

    /// The catalogue ids that are one measure: the scale's own series fold into Apple Health's.
    static let measures: [String: Measure] = [
        "apple-health:weight": .weight, "smart-scale:scale_weight": .weight,
        "apple-health:body_fat": .bodyFat, "smart-scale:scale_body_fat": .bodyFat,
        "apple-health:bmi": .bmi, "smart-scale:scale_bmi": .bmi,
        // Lean body mass is weight minus fat, the quantity the scale calls fat-free mass.
        "apple-health:lean_mass": .leanMass, "smart-scale:scale_fat_free": .leanMass,
    ]
    /// The scale id → the one id Trends keeps.
    static let canonical = ["smart-scale:scale_weight": "apple-health:weight",
                            "smart-scale:scale_body_fat": "apple-health:body_fat",
                            "smart-scale:scale_bmi": "apple-health:bmi",
                            "smart-scale:scale_fat_free": "apple-health:lean_mass"]

    static func measure(source: String, key: String) -> Measure? { measures[source + ":" + key] }

    /// Every reading of `measure`, one per day, oldest first.
    static func daily(_ measure: Measure, repo: Repository) async -> [Reading] {
        guard let store = await repo.storeHandle() else { return [] }
        func series(_ source: String, _ key: String) async -> [String: Double] {
            let points = (try? await store.metricSeries(deviceId: source, key: key, from: "0000-00-00", to: "9999-99-99")) ?? []
            return Dictionary(points.filter { $0.value > 0 }.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        }
        switch measure {
        case .weight, .bodyFat:
            let logged = (try? await store.bodyMeasurements(deviceId: repo.deviceId)) ?? []
            let rows = await NoopFitnessBodyScreen.mergingHealth(logged, store: store)
            return daily(measure == .weight ? .weight : .bodyFat, rows: rows)
        case .bmi:
            let height = UserDefaults.standard.object(forKey: "profile.heightCm") as? Double
            return bmi(weights: await daily(.weight, repo: repo), heightCm: height, health: await series("apple-health", "bmi"))
        case .leanMass:
            return preferring(scale: await series(NoopScaleData.source, "scale_fat_free"),
                              health: await series("apple-health", "lean_mass"))
        }
    }

    /// BMI from the one weight and the profile height, so it always agrees with Weight and names the same source.
    /// Without a height on the profile, Apple Health's own BMI readings.
    nonisolated static func bmi(weights: [Reading], heightCm: Double?, health: [String: Double]) -> [Reading] {
        guard let heightCm, heightCm > 50 else { return preferring(scale: [:], health: health) }
        let m = heightCm / 100
        return weights.map { Reading(day: $0.day, value: $0.value / (m * m), source: $0.source) }
    }

    /// A day the scale measured takes the scale's reading: it has its own time, Apple Health keeps one value a day.
    nonisolated static func preferring(scale: [String: Double], health: [String: Double]) -> [Reading] {
        Set(scale.keys).union(health.keys).sorted().compactMap { day in
            if let v = scale[day] { return Reading(day: day, value: v, source: String(localized: "Scale")) }
            return health[day].map { Reading(day: day, value: $0, source: String(localized: "Apple Health")) }
        }
    }

    nonisolated static func daily(_ kind: BodyMeasurementKind, rows: [BodyMeasurementRow]) -> [Reading] {
        let scaleTimes = Set(rows.filter { $0.kind == .weight && isScale($0) }.map(\.ts))
        var newest: [String: BodyMeasurementRow] = [:]
        for row in rows where row.kind == kind && row.value > 0 {
            let day = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(row.ts)))
            if let kept = newest[day], kept.ts >= row.ts { continue }
            newest[day] = row
        }
        return newest.keys.sorted().compactMap { day in
            newest[day].map { Reading(day: day, value: $0.value, source: source($0, scaleTimes: scaleTimes)) }
        }
    }

    /// Where a reading came from, in the words the sheet shows.
    nonisolated static func source(_ row: BodyMeasurementRow, scaleTimes: Set<Int>) -> String {
        if row.id.hasPrefix(NoopFitnessBodyScreen.healthPrefix) { return String(localized: "Apple Health") }
        if row.id.hasPrefix("hevy-") { return "Hevy" }
        // A scale's body fat row has no note; it shares its weigh-in's time.
        if isScale(row) || scaleTimes.contains(row.ts) { return String(localized: "Scale") }
        return String(localized: "Logged")
    }

    nonisolated static func isScale(_ row: BodyMeasurementRow) -> Bool {
        guard let note = row.note,
              let fields = try? JSONSerialization.jsonObject(with: Data(note.utf8)) as? [String: Any] else { return false }
        return fields["source"] != nil
    }
}
