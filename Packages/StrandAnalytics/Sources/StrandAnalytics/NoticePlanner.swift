import Foundation

/// Which of Aura's notices iOS gets now, and when. iOS keeps 64 pending notices per app and drops the rest without a
/// word, so Aura hands over the nearest ones that fit and holds the others until a place is free.
///
/// What the wearer set a time for (a plan, a stack's time, a medicine, a Sober time) comes first and keeps its time to
/// the second. Aura's own suggestions take what is left. Only they keep `gap` from every other notice, stay under
/// `perDay` a day and keep out of quiet hours.
public enum NoticePlanner {
    /// What iOS keeps for one app.
    public static let places = 64
    public static let gap: TimeInterval = 15 * 60
    public static let perDay = 6

    public struct Quiet: Equatable, Sendable {
        /// Minutes of the day; a window with its end before its start runs over midnight.
        public var start: Int
        public var end: Int

        public init(start: Int, end: Int) { self.start = start; self.end = end }
    }

    public struct Notice: Equatable, Sendable {
        public var id: String
        /// When it was asked for. Every plan starts from here, so a moved notice does not drift with each new plan.
        public var at: Date
        public var wearerSet: Bool
        /// Among Aura's suggestions the lowest goes first when a day is full.
        public var rank: Int
        /// The last moment it still says something true.
        public var usefulUntil: Date
        /// How much sooner it may come when quiet hours would swallow it: a nudge before bed is as good a little early.
        public var mayComeEarlier: TimeInterval
        /// It was already planned around quiet hours, on a clock of its own (a jet lag day in another zone).
        public var keepsOwnQuiet: Bool
        /// Says that the notices whose ids start with this stop here. It always has a place, and comes at the first of
        /// them that has none, if that is before its own time: none is missing without a word.
        public var closes: String?

        public init(id: String, at: Date, wearerSet: Bool, rank: Int = 0, usefulUntil: Date? = nil,
                    mayComeEarlier: TimeInterval = 0, keepsOwnQuiet: Bool = false, closes: String? = nil) {
            self.id = id
            self.at = at
            self.wearerSet = wearerSet
            self.rank = rank
            self.usefulUntil = usefulUntil ?? at
            self.mayComeEarlier = mayComeEarlier
            self.keepsOwnQuiet = keepsOwnQuiet
            self.closes = closes
        }
    }

    /// Why a notice waits. It stays known and is planned again each time, until its moment has passed.
    public enum Wait: String, Sendable {
        /// The places are taken by nearer notices.
        case place
        /// Its day has its share of suggestions.
        case day
        /// Quiet hours or the gap would bring it too late to be true.
        case late
    }

    public struct Plan: Equatable, Sendable {
        public var times: [String: Date] = [:]
        public var waiting: [String: Wait] = [:]
    }

    /// - Parameters:
    ///   - limit: the places left once the notices Aura does not plan here have theirs.
    ///   - others: when those come, as far as known; suggestions keep their distance.
    ///   - sent: Aura's suggestions already delivered, which today's share and the gap count.
    public static func plan(_ notices: [Notice], now: Date, limit: Int = places, others: [Date] = [], sent: [Date] = [],
                            quiet: Quiet? = nil, calendar: Calendar = .current) -> Plan {
        var plan = Plan()
        func sooner(_ a: Notice, _ b: Notice) -> Bool { (a.at, a.id) < (b.at, b.id) }

        let wearers = notices.filter { $0.wearerSet && $0.at > now }.sorted(by: sooner)
        let set = wearers.filter { $0.closes == nil }, closing = wearers.filter { $0.closes != nil }.prefix(limit)
        let room = limit - closing.count
        for (i, n) in set.enumerated() {
            if i < room { plan.times[n.id] = n.at } else { plan.waiting[n.id] = .place }
        }
        for n in closing {
            let missing = set.dropFirst(room).first { $0.id.hasPrefix(n.closes ?? "") }
            plan.times[n.id] = min(n.at, missing?.at ?? n.at)
        }

        var taken = set.map(\.at) + closing.compactMap { plan.times[$0.id] } + others + sent
        var days: [Date: Int] = [:]
        for t in sent { days[calendar.startOfDay(for: t), default: 0] += 1 }
        var own: [(id: String, at: Date)] = []
        for n in notices.filter({ !$0.wearerSet }).sorted(by: { ($0.rank, $0.at, $0.id) < ($1.rank, $1.at, $1.id) }) {
            guard let t = place(n, now: now, taken: taken, quiet: quiet, calendar: calendar) else {
                plan.waiting[n.id] = .late
                continue
            }
            let day = calendar.startOfDay(for: t)
            guard days[day, default: 0] < perDay else {
                plan.waiting[n.id] = .day
                continue
            }
            days[day, default: 0] += 1
            taken.append(t)
            own.append((n.id, t))
        }
        let left = max(0, limit - plan.times.count)
        for (i, n) in own.sorted(by: { ($0.at, $0.id) < ($1.at, $1.id) }).enumerated() {
            if i < left { plan.times[n.id] = n.at } else { plan.waiting[n.id] = .place }
        }
        return plan
    }

    /// The first moment from the asked one on that is out of quiet hours and `gap` from every other, or nil when that
    /// is past the notice's use.
    private static func place(_ n: Notice, now: Date, taken: [Date], quiet: Quiet?, calendar: Calendar) -> Date? {
        var t = max(n.at, now)
        let quiet = n.keepsOwnQuiet ? nil : quiet
        if n.mayComeEarlier > 0, let quiet, let start = quietStart(around: t, quiet, calendar) {
            let before = start.addingTimeInterval(-60)
            if before >= n.at.addingTimeInterval(-n.mayComeEarlier), before > now { t = before }
        }
        // Each step moves on past a taken moment or a quiet night, so this ends well before the cap.
        for _ in 0..<(taken.count * 2 + 8) {
            guard t <= n.usefulUntil else { return nil }
            if let quiet, let start = quietStart(around: t, quiet, calendar) {
                let length = (quiet.end - quiet.start + 1_440) % 1_440
                guard let end = calendar.date(byAdding: .minute, value: length, to: start), end > t else { return nil }
                t = end
                continue
            }
            guard let near = taken.filter({ abs($0.timeIntervalSince(t)) < gap }).max() else { return t }
            t = near.addingTimeInterval(gap)
        }
        return nil
    }

    /// The start of the quiet hours `t` falls in, or nil when it falls in none.
    private static func quietStart(around t: Date, _ quiet: Quiet, _ calendar: Calendar) -> Date? {
        let c = calendar.dateComponents([.hour, .minute], from: t)
        let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        guard quiet.start != quiet.end,
              SedentaryDetector.windowContains(minute, startMin: quiet.start, endMin: quiet.end) else { return nil }
        let day = calendar.startOfDay(for: t)
        let from = minute >= quiet.start ? day : calendar.date(byAdding: .day, value: -1, to: day) ?? day
        return calendar.date(bySettingHour: quiet.start / 60, minute: quiet.start % 60, second: 0, of: from)
    }
}
