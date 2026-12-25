import Foundation

/// Which of the drinks in Apple Health count as another app's own (24 Dec 2026).
///
/// Health holds three things side by side: what other apps logged, what Aura wrote there itself, and copies, an
/// app that reads Health and writes the same drink back. Each drink counts once: Aura's in its own log, another
/// app's as imported, a copy not at all.
public enum ImportedDrinks {
    /// One water sample another app wrote.
    public struct Drink: Equatable, Sendable {
        /// The sample's own id in Health.
        public var id: String
        /// Unix seconds.
        public var at: Int
        public var ml: Double
        public var app: String
        /// What it was (`HydrationDrink`'s raw value), when the app said; nil is water.
        public var kind: String?
        public init(id: String, at: Int, ml: Double, app: String, kind: String? = nil) {
            self.id = id; self.at = at; self.ml = ml; self.app = app; self.kind = kind
        }
    }

    /// One water sample Aura wrote to Health, under the drink's key there.
    public struct Own: Equatable, Sendable {
        public var key: String
        public var at: Int
        public var ml: Double
        public init(key: String, at: Int, ml: Double) { self.key = key; self.at = at; self.ml = ml }
    }

    /// A copy keeps the moment, give or take a minute, and the amount, give or take the rounding of a change of unit.
    static let sameSeconds = 60
    static func sameAmount(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= max(1, 0.02 * max(a, b)) }

    /// The drinks that count, oldest first, and the links to keep for the next read. `links`: a copy's id to the key
    /// of the Aura drink it copies. A link holds after the wearer changes the drink in Aura, when the copy no longer
    /// looks like it. A drink taken out of Aura leaves its copy with the other app, where it counts again.
    public static func counted(_ others: [Drink], own: [Own], links: [String: String]) -> (drinks: [Drink], links: [String: String]) {
        let sorted = others.filter { $0.ml.isFinite && $0.ml > 0 }
            .sorted { $0.at != $1.at ? $0.at < $1.at : $0.id < $1.id }
        let present = Set(sorted.map(\.id)), keys = Set(own.map(\.key))
        var kept = links.filter { present.contains($0.key) }
        // One app copies one Aura drink once.
        var taken = Set(sorted.compactMap { d in kept[d.id].map { "\(d.app)|\($0)" } })
        var left: [Drink] = []
        for d in sorted {
            if let key = kept[d.id], keys.contains(key) { continue }
            let match = own.filter { abs($0.at - d.at) <= sameSeconds && sameAmount($0.ml, d.ml) && !taken.contains("\(d.app)|\($0.key)") }
                .min { abs($0.at - d.at) < abs($1.at - d.at) }
            if let match {
                kept[d.id] = match.key
                taken.insert("\(d.app)|\(match.key)")
            } else {
                left.append(d)
            }
        }
        // The same between two other apps: the first one counts.
        var out: [Drink] = [], copied = Set<String>()
        for d in left {
            let first = out.last { abs($0.at - d.at) <= sameSeconds && $0.app != d.app && sameAmount($0.ml, d.ml)
                && !copied.contains("\(d.app)|\($0.id)") }
            if let first { copied.insert("\(d.app)|\(first.id)") } else { out.append(d) }
        }
        return (out, kept)
    }

    /// The drink a sample's name in Health means, as a `HydrationDrink` raw value; nil for plain water or a name that
    /// says nothing. Whole words, so a "steak" is no tea.
    public static func kind(named name: String?) -> String? {
        let words = Set((name ?? "").lowercased().split { !$0.isLetter }.map(String.init))
        let kinds: [(String, Set<String>)] = [
            ("coffee", ["coffee", "espresso", "latte", "cappuccino", "americano", "macchiato", "kaffee", "café", "кофе", "ყავა"]),
            ("tea", ["tea", "tee", "té", "чай", "ჩაი"]),
            ("beer", ["beer", "lager", "ale", "bier", "cerveza", "пиво", "ლუდი"]),
            ("wine", ["wine", "wein", "vino", "вино", "ღვინო"]),
            ("milk", ["milk", "milch", "leche", "молоко", "რძე"]),
            ("juice", ["juice", "smoothie", "saft", "zumo", "jugo", "сок", "წვენი"]),
            ("electrolyte", ["electrolyte", "electrolytes", "isotonic", "sports"]),
            ("sparkling", ["sparkling", "soda", "cola", "sprudel"]),
        ]
        return kinds.first { !$0.1.isDisjoint(with: words) }?.0
    }
}
