import Foundation
import WhoopStore

/// One workout, one entry: rows that are copies of the same session (the strap's, Apple Health's, Strava's, a
/// lifting app's) are read as a single row that takes each field from the source that knows it best. Reading
/// only: the stored rows stay as they are and travel along in `WorkoutRow.merged`.
///
/// Two rows are one session when their times really overlap and their sports can be the same activity. A row
/// joins an entry only if it overlaps every row already in it, so a long recording never ties two sessions
/// that follow each other into one.
public enum WorkoutFusion {

    public enum Kind: Equatable, Sendable {
        /// Recorded by the strap or Aura: live, logged, confirmed, or an import of the strap's own app.
        case own
        /// A phone health store, which holds many apps' sessions under one source.
        case healthStore
        case lifting
        case activityFile
    }

    /// What only the app knows about a row.
    public struct Rules {
        public let kind: (WorkoutRow) -> Kind
        public let sportKey: (String) -> String
        public let hasRoute: (WorkoutRow) -> Bool
        /// The wearer said these two are separate sessions.
        public let separate: (WorkoutRow, WorkoutRow) -> Bool

        public init(kind: @escaping (WorkoutRow) -> Kind, sportKey: @escaping (String) -> String,
                    hasRoute: @escaping (WorkoutRow) -> Bool,
                    separate: @escaping (WorkoutRow, WorkoutRow) -> Bool = { _, _ in false }) {
            self.kind = kind; self.sportKey = sportKey; self.hasRoute = hasRoute; self.separate = separate
        }
    }

    /// Two copies under different sport names must share this much of the longer one: names alone do not say
    /// they are the same, so the times have to.
    static let crossNameOverlap = 0.6
    /// A copy gives a figure only when it covers about the same time as the entry that shows it.
    static let donorOverlap = 0.7
    /// An app that writes a session back into the health store keeps its clock, so the starts are seconds apart.
    public static let writtenBackToleranceS = 60

    // MARK: Matching

    static func overlapS(_ a: WorkoutRow, _ b: WorkoutRow) -> Int { min(a.endTs, b.endTs) - max(a.startTs, b.startTs) }

    /// More than half of the shorter session.
    public static func overlaps(_ a: WorkoutRow, _ b: WorkoutRow) -> Bool {
        let shared = overlapS(a, b)
        return shared > 0 && Double(shared) > 0.5 * Double(max(1, min(a.endTs - a.startTs, b.endTs - b.startTs)))
    }

    static func sharesOfLonger(_ a: WorkoutRow, _ b: WorkoutRow, _ share: Double) -> Bool {
        Double(overlapS(a, b)) >= share * Double(max(1, max(a.endTs - a.startTs, b.endTs - b.startTs)))
    }

    /// The health store's copy of one of Aura's own sessions, under whatever name the other app gave it.
    public static func writtenBack(_ a: WorkoutRow, _ b: WorkoutRow, rules: Rules) -> Bool {
        let ka = rules.kind(a), kb = rules.kind(b)
        guard (ka == .own && kb == .healthStore) || (ka == .healthStore && kb == .own) else { return false }
        return abs(a.startTs - b.startTs) <= writtenBackToleranceS && overlaps(a, b)
    }

    enum Family: Equatable { case any, gym, foot, cycling, swimming, rowing, unknown }

    static let anySport: Set<String> = ["activity", "detected", "other", "workout", "exercise", "cardio", "mixedcardio", "training"]
    private static let gymWords = ["hiit", "highintensity", "crossfit", "functional", "circuit", "coretraining", "crosstraining"]

    static func family(_ sport: String) -> Family {
        let key = sport.lowercased().filter { $0.isLetter || $0.isNumber }
        if key.isEmpty || anySport.contains(key) { return .any }
        if gymWords.contains(where: key.contains) { return .gym }
        switch CardioModality.of(sport: sport) {
        case .strength: return .gym
        case .foot: return .foot
        case .cycling: return .cycling
        case .swimming: return .swimming
        case .rowing: return .rowing
        case .other, .unknown: return .unknown
        }
    }

    /// Whether these two rows are the same session.
    public static func sameSession(_ a: WorkoutRow, _ b: WorkoutRow, rules: Rules) -> Bool {
        guard overlaps(a, b) else { return false }
        if rules.sportKey(a.sport) == rules.sportKey(b.sport) || writtenBack(a, b, rules: rules) { return true }
        // Two of the wearer's own entries, or two from one app, under two names are two sessions. The health
        // store is the exception: it holds many apps.
        let ka = rules.kind(a), kb = rules.kind(b)
        if ka == kb, ka == .own || (a.source == b.source && ka != .healthStore) { return false }
        guard sharesOfLonger(a, b, crossNameOverlap) else { return false }
        let fa = family(a.sport), fb = family(b.sport)
        if fa == .any || fb == .any { return true }
        return fa == fb && fa != .unknown
    }

    /// Two sports that cannot be one activity (a run and a lift).
    private static func conflict(_ a: WorkoutRow, _ b: WorkoutRow, rules: Rules) -> Bool {
        let fa = family(a.sport), fb = family(b.sport)
        if fa == .any || fb == .any || fa == .unknown || fb == .unknown || fa == fb { return false }
        return !writtenBack(a, b, rules: rules)
    }

    private static func joins(_ row: WorkoutRow, _ members: [WorkoutRow], rules: Rules) -> Bool {
        guard members.allSatisfy({ overlaps($0, row) && !conflict($0, row, rules: rules) }) else { return false }
        // A row that only says "activity" cannot vouch for a sport against a member that names one.
        let named = members.filter { family($0.sport) != .any }
        guard (named.isEmpty ? members : named).contains(where: { sameSession($0, row, rules: rules) }) else { return false }
        return !members.contains { rules.separate($0, row) }
    }

    // MARK: Choosing

    /// How many captured signals a row carries.
    public static func richness(_ row: WorkoutRow) -> Int {
        var n = 0
        if row.avgHr != nil { n += 1 }
        if row.maxHr != nil { n += 1 }
        if row.strain != nil { n += 1 }
        if let z = row.zonesJSON, !z.isEmpty { n += 1 }
        if let d = row.distanceM, d > 0 { n += 1 }
        if let k = row.energyKcal, k > 0 { n += 1 }
        return n
    }

    /// The row whose sets the lift log holds: a lifting app's, or the one Aura's own Lift saved.
    static func isLift(_ row: WorkoutRow, rules: Rules) -> Bool {
        switch rules.kind(row) {
        case .lifting: return true
        case .own: return row.source.lowercased() == "manual" && rules.sportKey(row.sport) == "strengthtraining"
        default: return false
        }
    }

    /// Of two copies, the one whose times and sport the entry shows. The copy with a map comes first (the map is
    /// kept under its start), then the one with the sets, then Aura's own when the names differ, then the richer.
    public static func preferred(_ a: WorkoutRow, _ b: WorkoutRow, rules: Rules) -> WorkoutRow {
        let ma = rules.hasRoute(a), mb = rules.hasRoute(b)
        if ma != mb { return ma ? a : b }
        let la = isLift(a, rules: rules), lb = isLift(b, rules: rules)
        if la != lb { return la ? a : b }
        if rules.sportKey(a.sport) != rules.sportKey(b.sport) {
            let oa = rules.kind(a) == .own, ob = rules.kind(b) == .own
            if oa != ob { return oa ? a : b }
            let ga = family(a.sport) == .any, gb = family(b.sport) == .any
            if ga != gb { return ga ? b : a }
        }
        let ra = richness(a), rb = richness(b)
        if ra != rb { return ra > rb ? a : b }
        let ha = rules.kind(a) == .healthStore, hb = rules.kind(b) == .healthStore
        if ha != hb { return ha ? b : a }
        return b.endTs - b.startTs > a.endTs - a.startTs ? b : a
    }

    /// One row out of its copies: the preferred row's times and sport, and each figure from the best source.
    /// Average, peak, zones and strain come from one heart-rate stream, never a mix.
    static func fuse(_ members: [WorkoutRow], rules: Rules) -> WorkoutRow {
        var win = 0
        for i in members.indices.dropFirst()
        where preferred(members[win], members[i], rules: rules) != members[win] { win = i }
        let w = members[win]
        let all = [w] + members.indices.filter { $0 != win }.map { members[$0] }
        // Who may give: the row itself, then the copies over about the same time, the richer first.
        let givers = [0] + all.indices.dropFirst().filter { sharesOfLonger(w, all[$0], donorOverlap) }
            .sorted { (richness(all[$0]), -$0) > (richness(all[$1]), -$1) }
        func own(_ i: Int) -> Bool { rules.kind(all[i]) == .own }

        let withHeart = givers.filter { all[$0].avgHr != nil }
        let heart = withHeart.first(where: own) ?? withHeart.first
        let withKcal = givers.filter { (all[$0].energyKcal ?? 0) > 0 }
        let energy = withKcal.first { all[$0].kcalTyped == true } ?? (withKcal.first == 0 ? 0 : withKcal.first(where: own) ?? withKcal.first)
        let withDistance = givers.filter { (all[$0].distanceM ?? 0) > 0 }
        let distance = withDistance.first == 0 ? 0 : withDistance.first { rules.hasRoute(all[$0]) }
            ?? withDistance.first { rules.kind(all[$0]) == .activityFile } ?? withDistance.first
        let steps = givers.first { (all[$0].steps ?? 0) > 0 }

        let h = heart.map { all[$0] } ?? w
        var row = WorkoutRow(
            startTs: w.startTs, endTs: w.endTs, sport: w.sport, source: w.source, durationS: w.durationS,
            energyKcal: energy.map { all[$0].energyKcal } ?? w.energyKcal,
            avgHr: h.avgHr, maxHr: h.maxHr ?? w.maxHr,
            strain: h.strain ?? w.strain ?? givers.first { own($0) && all[$0].strain != nil }.flatMap { all[$0].strain },
            distanceM: distance.map { all[$0].distanceM } ?? w.distanceM,
            zonesJSON: h.zonesJSON ?? w.zonesJSON, notes: w.notes ?? givers.lazy.compactMap { all[$0].notes }.first,
            steps: steps.map { all[$0].steps } ?? w.steps,
            kcalTyped: energy.map { all[$0].kcalTyped } ?? w.kcalTyped, avgHrTyped: h.avgHrTyped)
        row.merged = WorkoutMerged(members: all, heart: heart, energy: energy, distance: distance, steps: steps)
        return row
    }

    // MARK: The pass

    /// The list with every session once. Rows without a copy pass through untouched, in their order; an entry
    /// takes its earliest row's place. `onMerge` names each pair (kept, folded). One sweep over the open
    /// intervals, so a long history costs about what sorting it does.
    public static func fused(_ rows: [WorkoutRow], rules: Rules,
                             onMerge: ((_ kept: WorkoutRow, _ folded: WorkoutRow) -> Void)? = nil) -> [WorkoutRow] {
        guard rows.count > 1 else { return rows }
        let order = rows.indices.sorted {
            (rows[$0].startTs, rows[$0].endTs, $0) < (rows[$1].startTs, rows[$1].endTs, $1)
        }
        var groups: [[Int]] = []
        var open: [Int] = []
        for i in order {
            let row = rows[i]
            open.removeAll { g in groups[g].allSatisfy { rows[$0].endTs <= row.startTs } }
            // Of several it could join, the one it shares most time with.
            let home = open.filter { joins(row, groups[$0].map { rows[$0] }, rules: rules) }
                .max { overlapS(rows[groups[$0][0]], row) < overlapS(rows[groups[$1][0]], row) }
            if let home { groups[home].append(i) } else { groups.append([i]); open.append(groups.count - 1) }
        }
        guard groups.count < rows.count else { return rows }
        var out: [(slot: Int, row: WorkoutRow)] = []
        out.reserveCapacity(groups.count)
        for group in groups {
            guard group.count > 1 else { out.append((group[0], rows[group[0]])); continue }
            let entry = fuse(group.map { rows[$0] }, rules: rules)
            if let onMerge, let all = entry.merged?.members {
                for other in all.dropFirst() { onMerge(all[0], other) }
            }
            out.append((group.min() ?? group[0], entry))
        }
        return out.sorted { $0.slot < $1.slot }.map(\.row)
    }

    // MARK: Lifts

    /// The strength rows a list already shows as lifts from the lift log (indices into `rows`). A lift's own row
    /// starts with it. Without one, a strength row that really overlaps the lift, or starts within three minutes
    /// of it, is its copy.
    public static func shownAsLifts(_ rows: [WorkoutRow], lifts: [(startTs: Int, endTs: Int?)]) -> Set<Int> {
        Set(liftCopies(rows, lifts: lifts).joined())
    }

    /// The days each sport was done on, for `ActivityCostEngine`: every row under its sport, and a lift known only
    /// from the lift log (no row is its copy) under "Strength", the name Aura saves a strength session with.
    public static func daysBySport(_ rows: [WorkoutRow], lifts: [(startTs: Int, endTs: Int?)],
                                   day: (Int) -> String) -> [String: Set<String>] {
        var out: [String: Set<String>] = [:]
        for row in rows { out[row.sport, default: []].insert(day(row.startTs)) }
        for (lift, copies) in zip(lifts, liftCopies(rows, lifts: lifts)) where copies.isEmpty {
            out["Strength", default: []].insert(day(lift.startTs))
        }
        return out
    }

    /// Per lift, the rows (indices) that are its copies.
    private static func liftCopies(_ rows: [WorkoutRow], lifts: [(startTs: Int, endTs: Int?)]) -> [[Int]] {
        let strength = rows.indices.filter { family(rows[$0].sport) == .gym && CardioModality.of(sport: rows[$0].sport) == .strength }
        var byStart: [Int: Int] = [:]
        for i in strength { for start in rows[i].memberStarts where byStart[start] == nil { byStart[start] = i } }
        return lifts.map { lift in
            if let i = byStart[lift.startTs] { return [i] }
            return strength.filter { i in
                let r = rows[i]
                let shared = min(r.endTs, lift.endTs ?? lift.startTs) - max(r.startTs, lift.startTs)
                let shorter = max(1, min(r.endTs - r.startTs, (lift.endTs ?? lift.startTs) - lift.startTs))
                return abs(r.startTs - lift.startTs) <= 180 || (shared > 0 && Double(shared) > 0.5 * Double(shorter))
            }
        }
    }
}
