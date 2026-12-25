import Foundation

// MARK: - Food, drinks and caffeine on their way to Apple Health
//
// Every food, drink or caffeine the wearer logs, changes, removes or puts back is marked here, and the next
// Health pass brings Health in line with what the log holds now: a record still there replaces Health's copy, a
// record gone is removed. Nothing is worked out from what is missing, so an old log, a failed read or a restored
// backup never writes or removes anything by itself.

public enum HealthIntakeKind: String, Codable, Sendable {
    case food, water, caffeine

    /// Whether saving to Health starts on. Aura wrote food and water for everyone who allowed them before the switch
    /// existed (22 Dec 2026), so they go on being written; everyone else starts off. What the wearer chose, or a
    /// backup brought back (`stored`), always wins.
    public static func startsOn(stored: Bool?, foodAllowed: Bool, waterAllowed: Bool) -> Bool {
        stored ?? (foodAllowed || waterAllowed)
    }
}

/// Which kinds Apple Health was asked about, kept as one line of names (`read:...`, `write:...`), so an update asks
/// again only for a kind it added.
public enum HealthAskedTypes {
    private static func names(_ line: String?) -> Set<String> {
        Set((line ?? "").split(separator: ",").map(String.init))
    }

    /// Whether Aura now uses a kind never asked about. A kind that left the set asks for nothing.
    public static func needsAsking(_ current: [String], asked: String?) -> Bool {
        !Set(current).isSubset(of: names(asked))
    }

    /// `asked` with `current` added: a kind asked about once stays asked about.
    public static func adding(_ current: [String], to asked: String?) -> String {
        names(asked).union(current).sorted().joined(separator: ",")
    }
}

/// The records waiting to be brought in line. A mark stays until a pass that saw it succeeds.
public struct HealthIntakeQueue: Codable, Equatable, Sendable {
    public struct Mark: Codable, Equatable, Sendable {
        public let kind: HealthIntakeKind
        public let id: String
        /// The day a drink is kept under: drinks are stored per day.
        public let day: String?
        /// Tells a later change to the same record from the one a pass already read.
        let turn: Int

        /// What Aura's samples carry in Health (`HKMetadataKeyExternalUUID`) for this record.
        public var healthKey: String { "noop:\(kind.rawValue):\(id)" }
    }

    public private(set) var marks: [String: Mark] = [:]
    private var turn = 0
    private var version = 0

    public init() {}

    public var isEmpty: Bool { marks.isEmpty }

    public mutating func mark(_ kind: HealthIntakeKind, id: String, day: String? = nil) {
        turn += 1
        let mark = Mark(kind: kind, id: id, day: day, turn: turn)
        marks[mark.healthKey] = mark
    }

    /// Takes off what a pass finished, less any record that changed again while it ran.
    public mutating func settle(_ done: [Mark]) {
        for mark in done where marks[mark.healthKey] == mark { marks[mark.healthKey] = nil }
    }

    /// The sync version for a pass: always above the last one, so Health keeps the newest copy of a record.
    public mutating func nextVersion(now: Int) -> Int {
        version = max(version + 1, now)
        return version
    }
}

/// One record as Health gets it: only amounts Aura holds a value for.
public struct HealthIntakeEntry: Equatable, Sendable {
    public let healthKey: String
    /// Unix seconds.
    public let at: Int
    /// The food's name; nil for a drink or caffeine on its own.
    public let name: String?
    public let amounts: [Nutrient: Double]

    /// Apple Health's sync identifier for one of the samples.
    public func syncId(_ nutrient: Nutrient) -> String { "\(healthKey):\(nutrient.rawValue)" }

    private init?(kind: HealthIntakeKind, id: String, at: Int?, name: String? = nil, amounts: [Nutrient: Double]) {
        let known = amounts.filter { $0.value.isFinite && $0.value > 0 }
        guard let at, !known.isEmpty else { return nil }
        self.healthKey = "noop:\(kind.rawValue):\(id)"
        self.at = at
        self.name = name
        self.amounts = known
    }

    /// A logged food. Amounts borrowed from a similar food (`NutrientEstimate`) are left out, and a food read from
    /// Health, or with no time, is not written. `water`: what a drink logged as food counts toward the day's water.
    public static func food(_ row: LogEntryRow, _ food: FoodLogRow, water: Double?) -> HealthIntakeEntry? {
        guard row.source != "health" else { return nil }
        var amounts = food.nutrients.values
        for guessed in food.estimate?.nutrients ?? [] { amounts[guessed] = nil }
        if amounts[.water] != nil { amounts[.water] = water }
        return HealthIntakeEntry(kind: .food, id: row.id, at: row.start, name: food.name, amounts: amounts)
    }

    /// A coffee, tea or energy drink with a known dose; one logged without a dose is not written.
    public static func caffeine(_ row: LogEntryRow) -> HealthIntakeEntry? {
        guard row.source != "health", row.unit == "mg", let mg = row.amount else { return nil }
        return HealthIntakeEntry(kind: .caffeine, id: row.id, at: row.start, amounts: [.caffeine: mg])
    }

    /// A drink, with what it counts toward the day's water (`ml`): wine counts nothing and is not written.
    public static func water(id: String, ml: Double, at: Int) -> HealthIntakeEntry? {
        HealthIntakeEntry(kind: .water, id: id, at: at, amounts: [.water: ml])
    }
}
