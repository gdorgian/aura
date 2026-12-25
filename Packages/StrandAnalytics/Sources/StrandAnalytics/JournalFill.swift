import Foundation
import WhoopStore

// MARK: - JournalFill — journal answers Aura already holds
//
// A journal question whose answer is already stored somewhere else (a sauna recorded as a workout, a nap
// the strap slept, a drink in the food log) is answered from there. Pure: the app gathers the day's data,
// this decides what to write, the app writes it through the journal doors.
//
// Rules:
// - Only "yes" (or a count) is ever filled. A missing source never writes "no".
// - An answer the wearer gave wins: any day-log row for the item not written by a fill, or an answer in
//   the imported journal history, keeps the day out of reach.
// - A day the wearer cleared is remembered (`declinedDeviceId`) and never filled again.
// - Only items the wearer tracks in the journal are filled.
// - The wearer's own item (`q:` id) is filled only by a workout whose sport is its name, exactly.
// - A fill whose source went away is taken back, and only while every row for it is still a fill.

public enum JournalFill {

    /// Where an answer came from. The raw values are what `LogEntryRow.source` stores.
    public enum Source: String, CaseIterable, Sendable {
        case workout, sleep, food
    }

    /// A day log id of its own: the days a wearer cleared, which a fill leaves alone. Every day log read
    /// filters by device id, so these rows are seen by nothing else.
    public static let declinedDeviceId = "noop-log-declined"

    /// What the stored data says for one item on one day. `count` is set for counted items, nil for yes/no.
    public struct Want: Equatable, Sendable {
        public let day: String
        public let item: String
        public let count: Int?
        public let source: Source

        public init(day: String, item: String, count: Int?, source: Source) {
            self.day = day; self.item = item; self.count = count; self.source = source
        }

        var key: String { JournalFill.key(day, item) }
    }

    public enum Action: Equatable, Sendable {
        /// Answer `item` on `day`: yes, or `count` for a counted item.
        case write(Want)
        /// Take back a fill whose source went away, or that an imported answer now covers.
        case remove(day: String, item: String)
    }

    static func key(_ day: String, _ item: String) -> String { day + "|" + item }

    public static func isFill(_ source: String) -> Bool { Source(rawValue: source) != nil }

    // MARK: Sources

    /// Workout sport (as `WorkoutSource.sportKey` folds it: lowercased, no spaces) → the journal item it
    /// answers, and whether that item is counted. Only sports that are exactly that thing. Yoga has no
    /// journal item, so it answers nothing.
    public static let sportItems: [String: (item: String, counted: Bool)] = [
        "sauna": ("sauna", false),
        "icebath": ("iceBath", false),
        "coldplunge": ("iceBath", false),
        "stretching": ("stretching", false),
        "meditation": ("mindfulness", false),
        "mindfulness": ("mindfulness", false),
        "breathwork": ("breathing", false),
        "massage": ("massage", false),
        "massagetherapy": ("massage", false),
        "sexualactivity": ("intimacy", true),
    ]

    /// Every item a fill can answer.
    public static let items: Set<String> = Set(sportItems.values.map(\.item)).union(["nap", "alcohol"])

    /// Whether a fill can answer an item: a built-in one with a source, or any of the wearer's own.
    public static func canFill(_ item: String) -> Bool { items.contains(item) || item.hasPrefix("q:") }

    /// A name as `WorkoutSource.sportKey` folds a sport: lowercased, no spaces.
    public static func fold(_ name: String) -> String { name.lowercased().filter { !$0.isWhitespace } }

    /// The wearer's own items named after a sport ("Yoga", "Padel"): one yes per day it was done, or the sessions
    /// for a counted item. `names` are what each workout's sport is called, folded: its key and its name in the
    /// wearer's language. A name that only mentions a sport ("Yoga class booked") fills nothing.
    public static func fromWorkouts(_ workouts: [(day: String, names: Set<String>)],
                                    own: [(question: String, counted: Bool)]) -> [Want] {
        own.flatMap { item -> [Want] in
            let name = fold(item.question)
            // What Aura calls a session with no sport says nothing about one of the wearer's items.
            guard !name.isEmpty, !["activity", "other", "workout"].contains(name) else { return [] }
            return Dictionary(grouping: workouts.filter { $0.names.contains(name) }, by: \.day)
                .map { Want(day: $0.key, item: "q:" + item.question, count: item.counted ? $0.value.count : nil, source: .workout) }
        }
    }

    /// One answer per mapped sport and day; counted items count the sessions.
    public static func fromWorkouts(_ workouts: [(day: String, sportKey: String)]) -> [Want] {
        var counts: [String: (day: String, item: String, counted: Bool, n: Int)] = [:]
        for w in workouts {
            guard let m = sportItems[w.sportKey] else { continue }
            let k = key(w.day, m.item)
            counts[k] = (w.day, m.item, m.counted, (counts[k]?.n ?? 0) + 1)
        }
        return counts.values.map { Want(day: $0.day, item: $0.item, count: $0.counted ? $0.n : nil, source: .workout) }
    }

    /// Naps per day (sleep blocks off the main night, as the Sleep page counts them).
    public static func fromNaps(_ napsByDay: [String: Int]) -> [Want] {
        napsByDay.filter { $0.value > 0 }.map { Want(day: $0.key, item: "nap", count: $0.value, source: .sleep) }
    }

    /// Grams of alcohol a food must hold to be a drink. Below it is a trace (alcohol-free beer, kombucha).
    public static let alcoholFloorG = 5.0

    /// Foods holding alcohol, per day. Each food counts its servings (at least one), as the wearer logged it.
    public static func fromFoods(_ foods: [(day: String, alcoholG: Double?, servings: Double)]) -> [Want] {
        var drinks: [String: Int] = [:]
        for f in foods {
            guard let g = f.alcoholG, g >= alcoholFloorG else { continue }
            drinks[f.day, default: 0] += max(1, Int(f.servings.rounded()))
        }
        return drinks.map { Want(day: $0.key, item: "alcohol", count: $0.value, source: .food) }
    }

    // MARK: The decision

    /// What to write for `days`.
    /// - `rows`: the day log rows of those days (`LogBook.deviceId`).
    /// - `importedAnswers`: "day|item" keys answered in the imported journal history.
    /// - `declined`: "day|item" keys the wearer cleared.
    /// - `tracked`: the items the wearer tracks in the journal.
    public static func plan(wants: [Want], days: Set<String>, rows: [LogEntryRow], importedAnswers: Set<String>,
                            declined: Set<String>, tracked: Set<String>) -> [Action] {
        var rowsByKey: [String: [LogEntryRow]] = [:]
        // An item the wearer does not track is left as it is, its earlier fills included.
        for r in rows where days.contains(r.day) && canFill(r.item) && tracked.contains(r.item) {
            rowsByKey[key(r.day, r.item), default: []].append(r)
        }
        var wantByKey: [String: Want] = [:]
        for w in wants where days.contains(w.day) && tracked.contains(w.item) {
            // Two sources for one answer: the larger count wins, then the first source in order.
            if let held = wantByKey[w.key], (held.count ?? 0) >= (w.count ?? 0) { continue }
            wantByKey[w.key] = w
        }
        var out: [Action] = []
        for k in Set(rowsByKey.keys).union(wantByKey.keys).sorted() {
            let held = rowsByKey[k] ?? []
            let filled = !held.isEmpty && held.allSatisfy { isFill($0.source) }
            let parts = k.split(separator: "|", maxSplits: 1).map(String.init)
            let (day, item) = (parts[0], parts[1])
            // Someone answered it by hand: never touched.
            if !held.isEmpty && !filled { continue }
            if importedAnswers.contains(k) {
                if filled { out.append(.remove(day: day, item: item)) }
                continue
            }
            guard let want = wantByKey[k], !declined.contains(k) else {
                if filled, wantByKey[k] == nil { out.append(.remove(day: day, item: item)) }
                continue
            }
            if filled, matches(held, want) { continue }
            out.append(.write(want))
        }
        return out
    }

    /// Whether the stored fill already says what `want` says.
    static func matches(_ rows: [LogEntryRow], _ want: Want) -> Bool {
        guard rows.allSatisfy({ $0.source == want.source.rawValue }) else { return false }
        if let n = want.count { return Int(rows.reduce(0) { $0 + ($1.amount ?? 1) }.rounded()) == n }
        return rows.contains { $0.answer == true }
    }

    /// The day log row a write leaves: one per item and day, under the journal's own id, with no time (as a
    /// journal answer has none). A count of one keeps no amount, as one tap does.
    public static func row(for want: Want, deviceId: String, now: Int) -> LogEntryRow {
        let n = want.count
        return LogEntryRow(id: "j-\(want.day)-\(want.item)", deviceId: deviceId, item: want.item, day: want.day,
                           amount: n.flatMap { $0 == 1 ? nil : Double($0) }, answer: n == nil ? true : nil,
                           source: want.source.rawValue, createdAt: now, editedAt: now)
    }

    /// The row that remembers a cleared day.
    public static func declinedRow(day: String, item: String, now: Int) -> LogEntryRow {
        LogEntryRow(id: "declined-\(day)-\(item)", deviceId: declinedDeviceId, item: item, day: day,
                    source: "journal", createdAt: now)
    }
}
