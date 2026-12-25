import Foundation
import GRDB

/// One night's blood oxygen as the strap's raw data gave it, kept so it can be compared with a Fitbit later.
/// The method is not proven, so the value is held and shown nowhere (`WhoopStore.heldSpo2SourceId`).
public struct HeldSpo2Night: Equatable, Codable, Sendable {
    public let day: String
    /// The night's mean, unrounded.
    public let percent: Double
    /// How many readings the mean rests on; for the window rule, how many windows.
    public let readings: Int
    /// The strap's model as the device list names it, "unknown" when it has none.
    public let strap: String
    /// How the value was worked out, with its version.
    public let method: String

    /// WHOOP 5.0/MG: the mean of byte 82's 70-100 readings (`AnalyticsEngine.nightlySpo2CandidateMean`).
    public static let byte82Mean = "byte82-mean-v1"
    /// WHOOP 5.0/MG: the mean of byte 82's window medians (`AnalyticsEngine.nightlySpo2WindowMean`). Kept beside
    /// `byte82Mean`, under keys of its own.
    public static let byte82Window = "byte82-window-v1"
    /// Oura: the mean of `0x6F` capped at 100 (`AnalyticsEngine.nightlySpo2CeilingMean`).
    public static let ouraCeilingMean = "oura6f-ceiling100-mean-v1"

    public init(day: String, percent: Double, readings: Int, strap: String, method: String) {
        self.day = day; self.percent = percent; self.readings = readings; self.strap = strap; self.method = method
    }

    var valueKey: String { method == Self.byte82Window ? WhoopStore.heldSpo2WindowKey : WhoopStore.heldSpo2Key }
    var readingsKey: String {
        method == Self.byte82Window ? WhoopStore.heldSpo2WindowReadingsKey : WhoopStore.heldSpo2ReadingsKey
    }
}

extension WhoopStore {
    /// The source the held nights are filed under: a name of its own, so nothing that reads a strap's, an
    /// import's or the computed series meets them. Svea is refused it by name (`CoachLocalSourceAccess`).
    public static let heldSpo2SourceId = "held-spo2"
    static let heldSpo2Key = "night_percent"
    static let heldSpo2ReadingsKey = "night_readings"
    static let heldSpo2WindowKey = "window_percent"
    static let heldSpo2WindowReadingsKey = "window_readings"

    /// Keep these nights. A night already held is replaced only by one of its method with more readings: the raw rows are
    /// pruned from the oldest on, so a night scored again later can rest on half of what it had.
    /// Returns how many nights were written; a pass that brings nothing new writes nothing.
    @discardableResult
    public func holdSpo2Nights(_ nights: [HeldSpo2Night]) async throws -> Int {
        guard let first = nights.map(\.day).min(), let last = nights.map(\.day).max() else { return 0 }
        var held: [String: [String: Int]] = [:]
        for key in Set(nights.map(\.readingsKey)) {
            held[key] = Dictionary(uniqueKeysWithValues: try await metricSeries(
                deviceId: Self.heldSpo2SourceId, key: key, from: first, to: last).map { ($0.day, Int($0.value)) })
        }
        let new = nights.filter { $0.readings > held[$0.readingsKey]?[$0.day] ?? 0 }
        guard !new.isEmpty else { return 0 }
        try await persistMetricSeriesWithProvenance(
            points: new.flatMap { [MetricPoint(day: $0.day, key: $0.valueKey, value: $0.percent),
                                   MetricPoint(day: $0.day, key: $0.readingsKey, value: Double($0.readings))] },
            provenance: new.map { ScoreInputProvenanceRow(day: $0.day, key: $0.valueKey,
                                                          sourceId: "\($0.strap)|\($0.method)") },
            deviceId: Self.heldSpo2SourceId)
        return new.count
    }

    /// When the oldest second of the 5.0/MG extra fields still kept for a strap was, or nil without any.
    public nonisolated func oldestV18AuxTs(deviceId: String) async throws -> Int? {
        try await asyncRead { db in
            try Int.fetchOne(db, sql: "SELECT MIN(ts) FROM v18AuxSample WHERE deviceId = ?", arguments: [deviceId])
        }
    }
}
