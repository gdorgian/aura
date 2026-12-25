import Foundation
import GRDB

/// One body reading in Apple Health, as another app saved it: which one, and what Aura shows for its day because of it.
public struct HealthBodySample: Equatable, Sendable {
    public let id: UUID
    /// The key in `metricSeries`: `weight`, `body_fat`, `lean_mass`, `bmi`.
    public let key: String
    public let day: String
    public let value: Double
    public init(id: UUID, key: String, day: String, value: Double) {
        self.id = id; self.key = key; self.day = day; self.value = value
    }
}

extension WhoopStore {
    /// One `cursors` row per sample: `healthBody:<key>:<day>:<uuid>`, holding the value in millionths.
    private static let healthBodyPrefix = "healthBody:"
    private static func millionths(_ value: Double) -> Int? {
        value.isFinite && abs(value) < 1e9 ? Int((value * 1e6).rounded()) : nil
    }

    /// Keeps which body readings Health holds (`came`) and takes back what Aura shows for the ones deleted there
    /// (`went`). Health names a deleted reading only by its id, so a reading goes only when all of this is true: Aura
    /// had noted that id, no other noted reading of its day and kind is left, and the value stored for the day is
    /// that reading's own. A weight typed in Aura or read from a scale is in `bodyMeasurement`, which this never
    /// touches. `fromStart`: `came` is everything Health holds, so older notes go first, without taking anything back.
    /// Returns how many readings were taken back.
    @discardableResult
    public func noteHealthBodySamples(came: [HealthBodySample], went: [UUID], fromStart: Bool,
                                      deviceId: String) async throws -> Int {
        guard fromStart || !came.isEmpty || !went.isEmpty else { return 0 }
        let prefix = Self.healthBodyPrefix
        return try syncWrite { db in
            if fromStart {
                try db.execute(sql: "DELETE FROM cursors WHERE name >= ? AND name < ?", arguments: [prefix, prefix + "~"])
            }
            for sample in came {
                guard let value = Self.millionths(sample.value) else { continue }
                try db.execute(sql: """
                    INSERT INTO cursors (name, value) VALUES (?, ?)
                    ON CONFLICT(name) DO UPDATE SET value = excluded.value
                    """, arguments: ["\(prefix)\(sample.key):\(sample.day):\(sample.id.uuidString)", value])
            }
            guard !fromStart, !went.isEmpty else { return 0 }

            var noted: [String: [(name: String, value: Int)]] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT name, value FROM cursors WHERE name >= ? AND name < ?",
                                        arguments: [prefix, prefix + "~"]) {
                let name: String = row["name"]
                noted[String(name.suffix(36)), default: []].append((name, row["value"]))
            }
            var goneDays: [String: [Int]] = [:]   // "<prefix><key>:<day>:" to the values deleted
            for id in went {
                for note in noted[id.uuidString] ?? [] {
                    try db.execute(sql: "DELETE FROM cursors WHERE name = ?", arguments: [note.name])
                    goneDays[String(note.name.dropLast(36)), default: []].append(note.value)
                }
            }
            var taken = 0
            for (place, values) in goneDays {
                let parts = place.dropFirst(prefix.count).split(separator: ":")
                let left = try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM cursors WHERE name >= ? AND name < ?)",
                                             arguments: [place, place + "~"]) ?? true
                guard parts.count == 2, !left else { continue }
                let key = String(parts[0]), day = String(parts[1])
                guard let stored = try Double.fetchOne(db, sql: """
                          SELECT value FROM metricSeries WHERE deviceId = ? AND day = ? AND key = ?
                          """, arguments: [deviceId, day, key]).flatMap(Self.millionths),
                      values.contains(where: { abs($0 - stored) <= 1 }) else { continue }
                try db.execute(sql: "DELETE FROM metricSeries WHERE deviceId = ? AND day = ? AND key = ?",
                               arguments: [deviceId, day, key])
                if key == "weight" {
                    try db.execute(sql: "UPDATE appleDaily SET weightKg = NULL WHERE deviceId = ? AND day = ?",
                                   arguments: [deviceId, day])
                }
                taken += 1
            }
            return taken
        }
    }
}
