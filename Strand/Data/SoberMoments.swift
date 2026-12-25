import Foundation
import WhoopStore

// MARK: - Sober: one event, one count (23 Dec 2026)
//
// A slip with "What was going on?" is two rows: the slip, which the count goes by, and an urge row that holds what set it
// off. They are one thing that happened. This list joins them, and everything that counts urges or slips (looking back,
// the wearer's own hours, the home) reads it and never the rows. It joins the pairs saved before 23 Dec 2026 too.

struct SoberMoment: Equatable {
    /// `passed` is an urge that passed, `urge` one left open or without an answer.
    enum Kind: Equatable { case urge, passed, slip, noted }

    var at: Int
    var kind: Kind
    var trigger: SoberUrge.Trigger?
    var helped: SoberUrge.Help?

    var isSlip: Bool { kind == .slip || kind == .noted }

    /// A slip saved from the urge screen was written this long after "I had some" at most, before the two rows shared an id.
    private static let writtenWithin = 1_800

    /// What happened, oldest first. `slips` are one counter's (`DetoxLog.slipRows`), `urges` its urge rows.
    static func joined(slips: [LogEntryRow], urges: [LogEntryRow]) -> [SoberMoment] {
        var left = urges.filter { $0.item == DetoxLog.urgeItem && $0.start != nil }
        var out: [SoberMoment] = []
        func take(_ slip: LogEntryRow) -> LogEntryRow? {
            guard slip.item == DetoxLog.slipItem else { return nil }
            let event = slip.id.dropFirst(DetoxLog.idPrefix.count)
            func wrote(_ u: LogEntryRow) -> Bool {
                u.answer == false && u.end.map { (0...writtenWithin).contains(slip.createdAt - $0) } == true
            }
            let mine = left.firstIndex { $0.id == DetoxLog.urgeItem + "-" + event }
                ?? left.firstIndex { $0.answer == false && $0.start == slip.start }
                ?? left.indices.filter { wrote(left[$0]) }.max { (left[$0].end ?? 0) < (left[$1].end ?? 0) }
            return mine.map { left.remove(at: $0) }
        }
        for slip in slips.sorted(by: { $0.createdAt < $1.createdAt }) {
            guard let at = slip.start else { continue }
            let note = take(slip).map { SoberUrge.said($0) }
            out.append(.init(at: at, kind: slip.item == DetoxLog.slipItem && slip.unit == DetoxLog.keptUnit ? .noted : .slip,
                             trigger: note?.trigger, helped: note?.helped))
        }
        for urge in left {
            // A slip from the page wrote its own urge row, closed at the time it began. With the slip deleted on the
            // Timeline, that row alone is nothing that happened.
            if urge.answer == false, urge.end == urge.start { continue }
            let said = SoberUrge.said(urge)
            out.append(.init(at: urge.start ?? 0, kind: urge.answer == true ? .passed : .urge, trigger: said.trigger, helped: said.helped))
        }
        return out.sorted { $0.at < $1.at }
    }
}

/// What the looking-back page counts, over a quarter of a year.
struct SoberLookBack: Equatable {
    static let days = 91
    /// The page is offered after this many urges, or one slip.
    static let urgesNeeded = 5
    /// Nights and stress are set beside the urges after this many.
    static let nightsNeeded = 20

    enum Mark: Equatable { case urge, noted, slip }

    var moments: [SoberMoment] = []

    static func isOffered(_ moments: [SoberMoment]) -> Bool {
        moments.contains(where: \.isSlip) || moments.count >= urgesNeeded
    }

    /// The heaviest thing of each day with something in it, by day key.
    func marks(day: (Int) -> String) -> [String: Mark] {
        var out: [String: Mark] = [:]
        func weight(_ m: Mark?) -> Int { switch m { case .slip?: 3; case .noted?: 2; case .urge?: 1; case nil: 0 } }
        for m in moments {
            let mark: Mark = m.kind == .slip ? .slip : m.kind == .noted ? .noted : .urge
            let key = day(m.at)
            if weight(mark) > weight(out[key]) { out[key] = mark }
        }
        return out
    }

    /// Urges and slips in each hour of the day.
    func hours(calendar: Calendar = .current) -> [Int] {
        moments.reduce(into: Array(repeating: 0, count: 24)) { bins, m in
            bins[calendar.component(.hour, from: Date(timeIntervalSince1970: TimeInterval(m.at)))] += 1
        }
    }

    /// Most often first; an answer nobody gave is left out.
    var triggers: [(trigger: SoberUrge.Trigger, count: Int)] {
        SoberUrge.Trigger.allCases.map { t in (t, moments.filter { $0.trigger == t }.count) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
    }

    var helped: [(help: SoberUrge.Help, count: Int)] {
        SoberUrge.Help.allCases.map { h in (h, moments.filter { $0.kind == .passed && $0.helped == h }.count) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
    }

    /// How many of the `days` with an urge or a slip followed a night under six hours, and how many of the `others`.
    struct ShortNights: Equatable { var with: Int, days: Int, without: Int, others: Int }

    /// `asleep` is minutes by the day the night ends on; days with no night measured are left out.
    func shortNights(asleep: [String: Double], since first: String, day: (Int) -> String) -> ShortNights? {
        guard let (with, without) = split(asleep.filter { $0.value > 0 }, since: first, day: day) else { return nil }
        return .init(with: with.filter { $0 < 360 }.count, days: with.count, without: without.filter { $0 < 360 }.count, others: without.count)
    }

    /// The mean of a daily score on the days with an urge and on the others.
    func daily(_ score: [String: Double], since first: String, day: (Int) -> String) -> (with: Double, without: Double)? {
        guard let (with, without) = split(score, since: first, day: day) else { return nil }
        return (with.reduce(0, +) / Double(with.count), without.reduce(0, +) / Double(without.count))
    }

    /// A daily number on the days with an urge and on the others since `first`; nil without a week of each.
    private func split(_ score: [String: Double], since first: String, day: (Int) -> String) -> (with: [Double], without: [Double])? {
        guard moments.count >= Self.nightsNeeded else { return nil }
        let hard = Set(moments.map { day($0.at) })
        let known = score.filter { $0.key >= first }
        let with = known.filter { hard.contains($0.key) }.map(\.value), without = known.filter { !hard.contains($0.key) }.map(\.value)
        return with.count >= 7 && without.count >= 7 ? (with, without) : nil
    }
}
