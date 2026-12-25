import Foundation

/// The wearer's lifetime data as plain values, adapted by the app from its own stores. `events` turns it into
/// each trophy's dated events, with the guard rails of the plan: 7 h is the sleep line, a hard day on a red
/// morning does not count, days count and entries do not.
public struct TrophySources: Equatable, Sendable {
    public struct Day: Equatable, Sendable {
        public let date: Date
        public let recovery: Double?
        public let strain: Double?
        public let sleepMin: Double?
        public init(date: Date, recovery: Double?, strain: Double?, sleepMin: Double?) {
            self.date = date; self.recovery = recovery; self.strain = strain; self.sleepMin = sleepMin
        }
    }

    public struct Session: Equatable, Sendable {
        public enum Kind: Sendable { case strength, run, walk, ride, swim, other }
        public let start: Date
        public let durationS: Double
        /// The sport's name, for counting different sports.
        public let sport: String
        public let kind: Kind
        public let distanceM: Double?
        public init(start: Date, durationS: Double, sport: String, kind: Kind, distanceM: Double?) {
            self.start = start; self.durationS = durationS; self.sport = sport; self.kind = kind; self.distanceM = distanceM
        }
    }

    /// One per day, oldest first.
    public var days: [Day] = []
    /// Main sleep onsets.
    public var sleepOnsets: [Date] = []
    /// Every session, de-duplicated across sources.
    public var sessions: [Session] = []
    /// Each new best run of worn days (`WearRun.Reading.bestSteps`).
    public var wearBest: [TrophyEvent] = []
    /// Days worn in a row after a break (`WearRun.Reading.comebackSteps`).
    public var wearComeback: [TrophyEvent] = []
    /// Days with a log entry or a journal answer.
    public var logDays: [Date] = []
    public var weighIns: [Date] = []
    /// Kilograms moved per lift session.
    public var liftVolumes: [TrophyEvent] = []
    /// Each new personal record, grouped by its session.
    public var records: [TrophyEvent] = []
    /// The end of each goal period that met its goal.
    public var goalsMet: [Date] = []
    /// Every working set, with the latest body weight, for the body-weight standards.
    public var strengthSets: [FitnessStrengthSet] = []
    public var bodyMassKg: Double?
    /// Reps of counted bodyweight moves (Tally).
    public var tallyReps: [TrophyEvent] = []
    /// Each finished lift session that ran a routine, grouped by the routine.
    public var routineSessions: [TrophyEvent] = []
    /// VO₂ max readings, as amounts.
    public var vo2Max: [TrophyEvent] = []
    /// The day each pair of shoes or bike passed 500 km.
    public var gearPassed: [Date] = []
    /// Minutes in zone 2 and in zones 4 and 5, per session that has them.
    public var zoneMinutes: [ZoneMinutes] = []
    /// One per session with a route: its climb and the map squares it covered.
    public var routes: [RouteSummary] = []
    /// Days the water goal was met, while Water tracking is on.
    public var waterDays: [Date] = []
    /// Each whole day of every Sober clean stretch, dated when it was completed, its amount the stretch's days so far.
    public var soberDays: [TrophyEvent] = []
    /// What Aura records from 12.3.0 on: rotations, load steps, interval rounds, the 5K prediction, body age, and
    /// segment passes.
    public var history = TrophyHistory()

    public init() {}

    /// One session's minutes in zone 2 (easy) and zones 4 and 5 (hard).
    public struct ZoneMinutes: Equatable, Sendable {
        public let date: Date
        public let easy: Double
        public let hard: Double
        public init(date: Date, easy: Double, hard: Double) { self.date = date; self.easy = easy; self.hard = hard }

        /// From the five zones' minutes, zone 1 first; nil when there are none.
        public init?(date: Date, zones: [Double]) {
            guard zones.count >= 5, zones.reduce(0, +) > 0 else { return nil }
            self.init(date: date, easy: zones[1], hard: zones[3] + zones[4])
        }

        /// From a WHOOP export's zone shares (`zonesJSON`: "z1"… or "zone1"…, in percent) and the session's length.
        public init?(date: Date, zonesJSON: String?, durationS: Double) {
            guard let zonesJSON, durationS > 0, let data = zonesJSON.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
            let pct = (1...5).map { ((obj["z\($0)"] ?? obj["zone\($0)"]) as? NSNumber)?.doubleValue ?? 0 }
            self.init(date: date, zones: pct.map { $0 / 100 * durationS / 60 })
        }
    }

    /// A route as the trophies need it, summarised once when it is saved.
    public struct RouteSummary: Equatable, Sendable {
        public let date: Date
        /// Metres climbed by the barometer or the source's own figure; nil when only GPS height exists.
        public let climbM: Double?
        public let squares: [Int]
        public init(date: Date, climbM: Double?, squares: [Int]) { self.date = date; self.climbM = climbM; self.squares = squares }

        /// About 1 km on a side: rows of latitude, and columns of longitude made narrower by the row's latitude, so
        /// a square stays near 1 km wide away from the equator.
        static let squareDegrees = 1 / 111.32

        /// The distinct map squares a path covers, as one number each. A gap between two fixes longer than a
        /// square is filled in, so a sparse route still counts the squares it crossed.
        public static func squares(_ path: [(lat: Double, lon: Double)]) -> [Int] {
            var out = Set<Int>()
            var last: (lat: Double, lon: Double)?
            for p in path where p.lat.isFinite && p.lon.isFinite && abs(p.lat) < 85 {
                if let a = last {
                    let steps = Int((max(abs(p.lat - a.lat), abs(p.lon - a.lon)) / (squareDegrees / 2)).rounded(.up))
                    for i in 1..<max(steps, 1) {
                        let f = Double(i) / Double(steps)
                        out.insert(square(a.lat + (p.lat - a.lat) * f, a.lon + (p.lon - a.lon) * f))
                    }
                }
                out.insert(square(p.lat, p.lon))
                last = p
            }
            return out.sorted()
        }

        static func square(_ lat: Double, _ lon: Double) -> Int {
            let row = Int((lat / squareDegrees).rounded(.down))
            let width = squareDegrees / max(0.1, cos((Double(row) + 0.5) * squareDegrees * .pi / 180))
            let col = Int((lon / width).rounded(.down))
            return (row + 20_000) * 1_000_000 + (col + 500_000)
        }
    }

    /// Charge zones and lines, as the rest of Aura draws them.
    static let green = 67.0, red = 34.0, fullCharge = 95.0, bigDay = 14.0
    static let fullNightMin = 420.0
    static let longHaulS = 3 * 3_600.0, halfMarathonM = 21_097.5
    static let clockworkMin = 45.0

    public func events(calendar cal: Calendar) -> [String: [TrophyEvent]] {
        var out: [String: [TrophyEvent]] = [:]
        func ev(_ dates: [Date]) -> [TrophyEvent] { dates.map { TrophyEvent(date: $0) } }
        /// Trophies that need a source the wearer may not have are left out until it has something.
        func optional(_ id: String, _ e: [TrophyEvent]) { if !e.isEmpty { out[id] = e } }

        let byDate = days.sorted { $0.date < $1.date }
        let starts = sessions.sorted { $0.start < $1.start }

        out["show-up"] = ev(starts.map(\.start))
        out["iron-diary"] = ev(starts.filter { $0.kind == .strength }.map(\.start))
        optional("tonnage", liftVolumes)
        out["long-road"] = starts.filter { $0.kind == .run || $0.kind == .walk }
            .map { TrophyEvent(date: $0.start, amount: ($0.distanceM ?? 0) / 1_000) }
        optional("wheelhouse", starts.filter { $0.kind == .ride && ($0.distanceM ?? 0) > 0 }
            .map { TrophyEvent(date: $0.start, amount: ($0.distanceM ?? 0) / 1_000) })
        optional("lane-lines", ev(starts.filter { $0.kind == .swim }.map(\.start)))
        out["range"] = Self.range(starts)

        let red = Set(byDate.filter { ($0.recovery ?? 100) < Self.red }.map { cal.startOfDay(for: $0.date) })
        optional("top-end", zoneMinutes.filter { $0.hard > 0 && !red.contains(cal.startOfDay(for: $0.date)) }
            .map { TrophyEvent(date: $0.date, amount: $0.hard) })
        optional("easy-base", zoneMinutes.filter { $0.easy > 0 }.map { TrophyEvent(date: $0.date, amount: $0.easy) })
        let routed = routes.sorted { $0.date < $1.date }
        optional("high-ground", routed.compactMap { r in r.climbM.flatMap { $0 > 0 ? TrophyEvent(date: r.date, amount: $0) : nil } })
        optional("explorer", Self.explored(routed))
        optional("home-turf", history.segmentPasses)
        out["big-days"] = ev(byDate.filter { ($0.strain ?? 0) >= Self.bigDay && !red.contains(cal.startOfDay(for: $0.date)) }.map(\.date))
        out["green-days"] = ev(byDate.filter { ($0.recovery ?? 0) >= Self.green }.map(\.date))
        out["bounce-back"] = ev(Self.bounces(byDate, calendar: cal))
        out["full-nights"] = ev(byDate.filter { ($0.sleepMin ?? 0) >= Self.fullNightMin }.map(\.date))
        out["clockwork"] = ev(Self.regularWeeks(sleepOnsets, calendar: cal))

        out["always-on"] = wearBest
        out["rhythm"] = Self.rhythm(starts.map(\.start) + Array(red), calendar: cal)

        out["field-notes"] = ev(Array(Set(logDays.map { cal.startOfDay(for: $0) })))
        optional("on-record", ev(weighIns))
        optional("well-watered", ev(Array(Set(waterDays.map { cal.startOfDay(for: $0) }))))
        optional(TrophyCatalog.clearRun.id, soberDays)
        out["new-best"] = records
        optional("on-target", ev(goalsMet))

        optional("own-weight", Self.standards(strengthSets, bodyMassKg: bodyMassKg))
        optional("whole-body", ev(Self.wholeBodyWeeks(strengthSets, calendar: cal)))
        optional("rep-bank", tallyReps)
        optional("routine-regular", Self.routineCounts(routineSessions))
        optional("engine", Self.gains(vo2Max))
        optional("full-rotation", TrophyHistory.rotations(history.rotation))
        optional("step-up", history.loadSteps)
        optional("interval-hours", history.timerRounds)
        optional("faster", TrophyHistory.faster(history.race5k))
        optional("turning-back", TrophyHistory.lowered(history.ageGap))
        optional("well-worn", ev(gearPassed))

        let onsets = sleepOnsets.sorted()
        out["first-night"] = ev(Array(onsets.prefix(1)))
        out["first-light"] = ev(Array(byDate.filter { $0.recovery != nil }.map(\.date).prefix(1)))
        out["day-one"] = ev(Array(starts.prefix(1).map(\.start)))
        optional("first-route", ev(Array(routed.prefix(1).map(\.date))))
        out["dialled-in"] = ev(onsets)
        optional(TrophyCatalog.backAtIt.id, wearComeback)

        out["full-charge"] = ev(Array(byDate.filter { ($0.recovery ?? 0) >= Self.fullCharge }.map(\.date).prefix(1)))
        out["year-round"] = ev(Self.yearRound(starts.map(\.start), calendar: cal))
        out["long-haul"] = ev(Array(starts.filter {
            $0.durationS >= Self.longHaulS || ($0.kind == .run && ($0.distanceM ?? 0) >= Self.halfMarathonM)
        }.map(\.start).prefix(1)))
        out["balanced-week"] = ev(Array(Self.balancedWeeks(byDate, sessions: starts.map(\.start), calendar: cal).prefix(1)))
        out.merge(SeasonMedal.events(byDate, sessions: starts.map(\.start), calendar: cal)) { a, _ in a }
        return out
    }

    // MARK: Rules

    /// Each sport done a second time adds one, so variety counts and volume does not.
    static func range(_ sessions: [Session]) -> [TrophyEvent] {
        var seen: [String: Int] = [:]
        var distinct = 0
        var out: [TrophyEvent] = []
        for s in sessions {
            let key = s.sport.lowercased()
            seen[key, default: 0] += 1
            if seen[key] == 2 { distinct += 1; out.append(TrophyEvent(date: s.start, amount: Double(distinct))) }
        }
        return out
    }

    /// A green day within 3 days after a red one: the rest that follows a hard patch, once per red patch.
    static func bounces(_ days: [Day], calendar cal: Calendar) -> [Date] {
        var lastRed: Date?
        var out: [Date] = []
        for d in days {
            guard let r = d.recovery else { continue }
            if r < red {
                lastRed = d.date
            } else if r >= green, let since = lastRed,
                      let gap = cal.dateComponents([.day], from: cal.startOfDay(for: since), to: cal.startOfDay(for: d.date)).day,
                      gap <= 3 {
                out.append(d.date)
                lastRed = nil
            }
        }
        return out
    }

    /// Weeks in which 6 of 7 sleep onsets fall within 45 minutes of the week's median; dated by the onset that
    /// made the week count.
    static func regularWeeks(_ onsets: [Date], calendar cal: Calendar) -> [Date] {
        var weeks: [String: [Date]] = [:]
        for o in onsets.sorted() { weeks[weekKey(o, cal), default: []].append(o) }
        return weeks.values.compactMap { list in
            guard list.count >= 6 else { return nil }
            // Minutes from noon, so a bedtime either side of midnight stays close.
            let mins = list.map { o -> Double in
                let c = cal.dateComponents([.hour, .minute], from: o)
                return Double(((c.hour ?? 0) + 12) % 24 * 60 + (c.minute ?? 0))
            }
            let median = mins.sorted()[mins.count / 2]
            var near = 0
            for (i, m) in mins.enumerated() where abs(m - median) <= clockworkMin {
                near += 1
                if near == 6 { return list[i] }
            }
            return nil
        }.sorted()
    }

    /// Weeks in a row with 3 or more sessions or red-Charge rest days, as a running best. A week with nothing in
    /// it ends the run.
    static func rhythm(_ dates: [Date], calendar cal: Calendar) -> [TrophyEvent] {
        guard let first = dates.min(), let last = dates.max(),
              var week = cal.dateInterval(of: .weekOfYear, for: first) else { return [] }
        let sorted = dates.sorted()
        var run = 0
        var out: [TrophyEvent] = []
        while week.start <= last {
            let inWeek = sorted.filter { week.contains($0) }
            if inWeek.count >= 3 {
                run += 1
                out.append(TrophyEvent(date: inWeek[2], amount: Double(run)))
            } else {
                run = 0
            }
            guard let next = cal.date(byAdding: .weekOfYear, value: 1, to: week.start),
                  let w = cal.dateInterval(of: .weekOfYear, for: next) else { break }
            week = w
        }
        return out
    }

    /// A session in every week of one year: dated by the session that filled the 52nd week.
    static func yearRound(_ starts: [Date], calendar cal: Calendar) -> [Date] {
        var weeks: [Int: Set<Int>] = [:]
        var out: [Date] = []
        for s in starts.sorted() {
            let c = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: s)
            let year = c.yearForWeekOfYear ?? 0
            let before = weeks[year, default: []].count
            weeks[year, default: []].insert(c.weekOfYear ?? 0)
            if before < 52, weeks[year, default: []].count >= 52 { out.append(s) }
        }
        return out
    }

    /// Finished weeks with 3+ sessions, 6+ nights of 7 h and Charge never red.
    static func balancedWeeks(_ days: [Day], sessions: [Date], calendar cal: Calendar) -> [Date] {
        guard let lastDay = days.last?.date else { return [] }
        var weeks: [String: (interval: DateInterval, days: [Day])] = [:]
        for d in days {
            guard let w = cal.dateInterval(of: .weekOfYear, for: d.date) else { continue }
            weeks[weekKey(d.date, cal), default: (w, [])].days.append(d)
        }
        return weeks.values.compactMap { w -> Date? in
            guard w.interval.end <= cal.startOfDay(for: lastDay).addingTimeInterval(86_400) else { return nil }
            let trained = sessions.filter { w.interval.contains($0) }.count
            let nights = w.days.filter { ($0.sleepMin ?? 0) >= fullNightMin }.count
            let neverRed = w.days.allSatisfy { ($0.recovery ?? 100) >= red }
            return trained >= 3 && nights >= 6 && neverRed ? w.days.map(\.date).max() : nil
        }.sorted()
    }

    /// The body-weight standards by estimated one-rep max (12 reps or fewer): bench 1×, squat 1.25×, deadlift
    /// 1.5×, overhead press 0.6×, row 0.75×. One event each time another standard is reached.
    static let standardRatios: [StrengthBalance.Lift: Double] = [.bench: 1, .squat: 1.25, .deadlift: 1.5, .overheadPress: 0.6, .row: 0.75]

    static func standards(_ sets: [FitnessStrengthSet], bodyMassKg: Double?) -> [TrophyEvent] {
        guard let bm = bodyMassKg, bm > 30 else { return [] }
        var met = Set<StrengthBalance.Lift>()
        var out: [TrophyEvent] = []
        for s in sets.sorted(by: { $0.date < $1.date }) {
            guard let lift = StrengthBalance.Lift.of(s.exerciseId), !met.contains(lift), let w = s.weightKg, let r = s.reps,
                  let e = StrengthBalance.oneRepMax(weightKg: w, reps: r), let ratio = standardRatios[lift],
                  e >= ratio * bm else { continue }
            met.insert(lift)
            out.append(TrophyEvent(date: s.date, amount: Double(met.count)))
        }
        return out
    }

    /// The count of distinct map squares, each time a route adds to it.
    static func explored(_ routes: [RouteSummary]) -> [TrophyEvent] {
        var seen = Set<Int>()
        return routes.compactMap { r in
            let before = seen.count
            seen.formUnion(r.squares)
            return seen.count > before ? TrophyEvent(date: r.date, amount: Double(seen.count)) : nil
        }
    }

    /// Aura's six major muscle groups for Whole Body. The neck counts to none.
    public enum MajorGroup: String, CaseIterable, Sendable {
        case chest, back, shoulders, arms, legs, core

        public static func of(_ g: FitnessMuscleGroup) -> MajorGroup? {
            switch g {
            case .chest: .chest
            case .lats, .upperBack, .traps, .lowerBack: .back
            case .shoulders: .shoulders
            case .biceps, .triceps, .forearms: .arms
            case .quads, .hamstrings, .glutes, .adductors, .abductors, .hipFlexors, .calves, .tibialis: .legs
            case .abs, .obliques: .core
            case .neck: nil
            }
        }
    }

    /// Direct working sets each major group needs in a week: trained at least once. A helper
    /// muscle's share of a set does not count alone.
    static let wholeBodySets = 1.0

    /// Weeks in which each of the six major groups was trained directly; dated by the set that completed the week.
    static func wholeBodyWeeks(_ sets: [FitnessStrengthSet], calendar cal: Calendar) -> [Date] {
        var weeks: [String: [MajorGroup: Double]] = [:]
        var out: [Date] = []
        var done = Set<String>()
        for s in sets.sorted(by: { $0.date < $1.date }) {
            let key = weekKey(s.date, cal)
            guard !done.contains(key), let major = s.primaryMuscleId.flatMap(FitnessMuscleGroup.forMuscleId).flatMap(MajorGroup.of)
            else { continue }
            weeks[key, default: [:]][major, default: 0] += 1
            if MajorGroup.allCases.allSatisfy({ (weeks[key]?[$0] ?? 0) >= wholeBodySets }) {
                done.insert(key)
                out.append(s.date)
            }
        }
        return out
    }

    /// The most-run routine's count, as it grows.
    static func routineCounts(_ sessions: [TrophyEvent]) -> [TrophyEvent] {
        var counts: [String: Int] = [:]
        return sessions.sorted { $0.date < $1.date }.compactMap { e in
            guard let id = e.group else { return nil }
            counts[id, default: 0] += 1
            return TrophyEvent(date: e.date, amount: Double(counts[id] ?? 0))
        }
    }

    /// Each reading above the first one, as the points gained.
    static func gains(_ readings: [TrophyEvent]) -> [TrophyEvent] {
        let sorted = readings.sorted { $0.date < $1.date }
        guard let first = sorted.first?.amount else { return [] }
        return sorted.dropFirst().map { TrophyEvent(date: $0.date, amount: $0.amount - first) }
    }

    static func weekKey(_ d: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: d)
        return "\(c.yearForWeekOfYear ?? 0)-\(c.weekOfYear ?? 0)"
    }
}
