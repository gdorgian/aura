import Foundation

/// A lifetime medal. A tiered trophy has five tiers (Tier I to Tier V); a First or a rare
/// trophy has one. A tier is earned once and never lost.
///
/// Thresholds are costly on purpose: Tier II takes six to twelve months of committed effort, Tier
/// III about two years, Tier IV about four and Tier V six to ten. Tier I comes quicker, in two to four
/// weeks for a committed wearer (4 sessions, 5 nights of 7 h and 20 km on foot a week, the band worn daily, 35 % green
/// days), so a new wearer feels the pull early.
public struct Trophy: Equatable, Sendable, Identifiable {
    public enum Family: String, CaseIterable, Sendable {
        case training, effort, rest, wear, logging, records, fitness, firsts, rare
    }

    /// How a trophy's events add up.
    public enum Measure: Equatable, Sendable {
        /// One per event.
        case count
        /// The events' amounts added.
        case sum
        /// The highest amount so far (a run, a count of distinct things, an improvement).
        case best
    }

    /// The most an event can add, so no single day, week or session can farm a trophy.
    public enum Cap: Equatable, Sendable {
        case none
        case perDay(Double)
        case perWeek(Double)
        /// Per event group, such as one session.
        case perGroup(Double)
    }

    public let id: String
    public let name: String
    public let family: Family
    public let measure: Measure
    public let cap: Cap
    /// Ascending; five for a tiered trophy, one for a First or a rare trophy.
    public let thresholds: [Double]
    /// What is counted, for "500 nights of 7 h".
    public let unit: String

    public init(id: String, name: String, family: Family, measure: Measure = .count, cap: Cap = .none,
                thresholds: [Double], unit: String) {
        self.id = id; self.name = name; self.family = family; self.measure = measure; self.cap = cap
        self.thresholds = thresholds; self.unit = unit
    }

    public var isTiered: Bool { thresholds.count > 1 }

    /// Sober's trophy: it stays out of share cards, the year recap and Svea unless the wearer shares it.
    public var isPrivate: Bool { id == TrophyCatalog.clearRun.id }

    /// The award id of a tier, 1-based: "iron-diary.3".
    public func awardId(tier: Int) -> String { "\(id).\(tier)" }

    public static let tierNames = ["Tier I", "Tier II", "Tier III", "Tier IV", "Tier V"]
}

/// Every trophy Aura can award. Rotations, load steps, interval rounds, the 5K prediction and body age are recorded
/// from 12.3.0 on (`TrophyHistory`), so those rows count from then.
public enum TrophyCatalog {
    public static let all: [Trophy] = training + effortAndRest + wear + logging + records + fitness + firsts + rare

    /// A catalogue trophy, or a season medal by its id (`SeasonMedal`).
    public static func named(_ id: String) -> Trophy? { all.first { $0.id == id } ?? SeasonMedal.trophy(id) }

    // MARK: Training

    static let training: [Trophy] = [
        Trophy(id: "show-up", name: "Show Up", family: .training, thresholds: [12, 150, 500, 1_000, 1_500], unit: "sessions"),
        Trophy(id: "iron-diary", name: "Iron Diary", family: .training, thresholds: [9, 100, 300, 600, 1_000],
               unit: "strength sessions"),
        Trophy(id: "tonnage", name: "Tonnage", family: .training, measure: .sum,
               thresholds: [50_000, 250_000, 1_000_000, 3_000_000, 6_000_000], unit: "kg lifted"),
        Trophy(id: "long-road", name: "Long Road", family: .training, measure: .sum,
               thresholds: [60, 500, 2_000, 5_000, 10_000], unit: "km on foot"),
        Trophy(id: "wheelhouse", name: "Wheelhouse", family: .training, measure: .sum,
               thresholds: [150, 1_500, 4_000, 8_000, 15_000], unit: "km ridden"),
        Trophy(id: "lane-lines", name: "Lane Lines", family: .training, thresholds: [6, 40, 100, 200, 350], unit: "swims"),
        Trophy(id: "range", name: "Range", family: .training, measure: .best, thresholds: [2, 5, 8, 12, 16],
               unit: "sports done twice or more"),
    ]

    // MARK: Effort, Charge and Rest

    static let effortAndRest: [Trophy] = [
        Trophy(id: "big-days", name: "Big Days", family: .effort, cap: .perWeek(3),
               thresholds: [9, 100, 300, 600, 1_000], unit: "days of Strain 14 or more"),
        Trophy(id: "top-end", name: "Top End", family: .effort, measure: .sum, cap: .perDay(60),
               thresholds: [150, 1_500, 5_000, 10_000, 18_000], unit: "minutes in zones 4 and 5"),
        Trophy(id: "green-days", name: "Green Days", family: .rest, thresholds: [7, 100, 365, 700, 1_200], unit: "green days"),
        Trophy(id: "bounce-back", name: "Bounce Back", family: .rest, thresholds: [1, 10, 25, 50, 80], unit: "bounces back"),
        Trophy(id: "full-nights", name: "Full Nights", family: .rest, thresholds: [15, 150, 500, 1_000, 2_000],
               unit: "nights of 7 h"),
        Trophy(id: "clockwork", name: "Clockwork", family: .rest, thresholds: [2, 16, 52, 104, 200], unit: "regular weeks"),
    ]

    // MARK: Wear and rhythm

    /// Always On's tiers are streak rungs (`ProgressRules.rungs`), so a rung and its tier are one moment.
    public static let alwaysOn = Trophy(id: "always-on", name: "Always On", family: .wear, measure: .best,
                                        thresholds: [20, 100, 365, 730, 1_095], unit: "days worn in a row")

    static let wear: [Trophy] = [
        alwaysOn,
        Trophy(id: "rhythm", name: "Rhythm", family: .wear, measure: .best, thresholds: [3, 16, 52, 104, 156],
               unit: "weeks in a row"),
    ]

    // MARK: Logging

    /// Sober (21 Dec 2026): the best clean stretch of any Sober counter, so a slip never takes a tier away. Its tiers are
    /// the big milestones (30 d, 90 d, 1 y, 2 y, 5 y). It is private (`isPrivate`): the name never says which habit.
    public static let clearRun = Trophy(id: "clear-run", name: "Clear Run", family: .logging, measure: .best,
                                        thresholds: [30, 90, 365, 730, 1_825], unit: "days free in a row")

    static let logging: [Trophy] = [
        clearRun,
        Trophy(id: "field-notes", name: "Field Notes", family: .logging, thresholds: [15, 150, 500, 1_000, 2_000],
               unit: "days logged"),
        Trophy(id: "well-watered", name: "Well Watered", family: .logging, thresholds: [15, 150, 500, 1_000, 2_000],
               unit: "days at your water goal"),
        Trophy(id: "on-record", name: "On Record", family: .logging, cap: .perDay(1), thresholds: [8, 40, 100, 200, 365],
               unit: "weigh-ins"),
    ]

    // MARK: Records

    static let records: [Trophy] = [
        Trophy(id: "new-best", name: "New Best", family: .records, cap: .perGroup(3), thresholds: [8, 50, 150, 300, 500],
               unit: "records"),
        Trophy(id: "on-target", name: "On Target", family: .records, thresholds: [4, 30, 75, 150, 250], unit: "goals met"),
    ]

    // MARK: Fitness world (U10)

    static let fitness: [Trophy] = [
        Trophy(id: "own-weight", name: "Own Weight", family: .fitness, measure: .best, thresholds: [1, 2, 3, 4, 5],
               unit: "body-weight standards"),
        Trophy(id: "rep-bank", name: "Rep Bank", family: .fitness, measure: .sum, cap: .perDay(300),
               thresholds: [1_500, 12_000, 30_000, 60_000, 100_000], unit: "reps"),
        Trophy(id: "whole-body", name: "Whole Body", family: .fitness, thresholds: [2, 26, 104, 208, 365],
               unit: "weeks with every major group trained"),
        Trophy(id: "routine-regular", name: "Routine Regular", family: .fitness, measure: .best,
               thresholds: [3, 40, 100, 200, 350], unit: "times one routine"),
        Trophy(id: "easy-base", name: "Easy Base", family: .fitness, measure: .sum,
               thresholds: [300, 3_000, 9_000, 18_000, 35_000], unit: "minutes in zone 2"),
        Trophy(id: "high-ground", name: "High Ground", family: .fitness, measure: .sum,
               thresholds: [600, 4_000, 8_849, 25_000, 80_000], unit: "m climbed"),
        Trophy(id: "home-turf", name: "Home Turf", family: .fitness, thresholds: [20, 200, 600, 1_200, 2_000],
               unit: "segment passes"),
        Trophy(id: "explorer", name: "Explorer", family: .fitness, measure: .best, thresholds: [15, 100, 300, 800, 2_000],
               unit: "map squares of 1 km"),
        Trophy(id: "engine", name: "Engine", family: .fitness, measure: .best, thresholds: [1, 2, 3, 5, 8],
               unit: "VO₂ max points gained"),
        Trophy(id: "full-rotation", name: "Full Rotation", family: .fitness, thresholds: [3, 30, 100, 200, 350],
               unit: "rotations"),
        Trophy(id: "step-up", name: "Step Up", family: .fitness, thresholds: [6, 60, 200, 400, 700], unit: "load steps"),
        Trophy(id: "faster", name: "Faster", family: .fitness, measure: .best, thresholds: [1, 3, 6, 10, 15],
               unit: "% off your first 5K prediction"),
        Trophy(id: "turning-back", name: "Turning Back", family: .fitness, measure: .best, thresholds: [0.5, 1, 2, 3, 5],
               unit: "years off your body age"),
        Trophy(id: "interval-hours", name: "Interval Hours", family: .fitness, measure: .sum,
               thresholds: [25, 250, 800, 1_600, 3_000], unit: "interval rounds"),
        Trophy(id: "well-worn", name: "Well Worn", family: .fitness, thresholds: [1], unit: "shoes or bike past 500 km"),
    ]

    // MARK: Firsts

    /// The way back after a break (plan E2): 3 days worn in a row once a broken run starts again (`WearRun`). It
    /// shows only after a break, and is earned once.
    public static let backAtIt = Trophy(id: "back-at-it", name: "Back at It", family: .firsts, measure: .best, thresholds: [3],
                                        unit: "days worn after a break")

    static let firsts: [Trophy] = [
        Trophy(id: "first-night", name: "First Night", family: .firsts, thresholds: [1], unit: "night"),
        Trophy(id: "first-light", name: "First Light", family: .firsts, thresholds: [1], unit: "Charge score"),
        Trophy(id: "day-one", name: "Day One", family: .firsts, thresholds: [1], unit: "session"),
        Trophy(id: "first-route", name: "First Route", family: .firsts, thresholds: [1], unit: "session with a route"),
        Trophy(id: "dialled-in", name: "Dialled In", family: .firsts, thresholds: [14], unit: "nights of data"),
        backAtIt,
    ]

    // MARK: Rare

    static let rare: [Trophy] = [
        Trophy(id: "full-charge", name: "Full Charge", family: .rare, thresholds: [1], unit: "day of Charge 95"),
        Trophy(id: "year-round", name: "Year Round", family: .rare, thresholds: [1], unit: "year with a session every week"),
        Trophy(id: "long-haul", name: "Long Haul", family: .rare, thresholds: [1], unit: "session of 3 h or a half marathon"),
        Trophy(id: "balanced-week", name: "Balanced Week", family: .rare, thresholds: [1], unit: "balanced week"),
    ]
}
