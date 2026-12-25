#if os(iOS)
import Foundation
import ActivityKit

/// Live Activity attributes for an active live-HR / workout session. Shared between the app (which
/// starts/updates the activity) and the widget extension (which renders it on the Lock Screen and in
/// the Dynamic Island).
public struct NOOPActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var bpm: Int?
        public var recovery: Int?
        public var bonded: Bool
        // Effort / strain on NOOP's 0–100 axis (#446) — one more stat in the Dynamic Island expanded
        // region. OPTIONAL with a nil default so an activity started by an older build still decodes.
        public var effort: Int?
        /// The sample time is carried with the value, never inferred from the activity update time.
        /// Optional so an activity created by an older build decodes safely and shows no unaged figure.
        public var sampledAt: Date?
        public var lastBPM: Int?
        public var lastSampledAt: Date?
        public var zoneNumber: Int?
        public var ceilingBPM: Int?
        /// The recorded session this banner is following, when one is running. Optional so a banner
        /// started by an older build still decodes, and shows no controls.
        public var workout: Workout?
        /// The connected strap is on its pack. The banner then shows the charge instead of a greyed pulse.
        /// Optional, like every later field, so a banner started by an older build still decodes.
        public var charging: Bool?
        /// The strap's charge, whole percent, sent with `charging`.
        public var batteryPct: Int?
        /// What the banner shows instead of the heart rate for now: a timer, water behind, a streak at risk
        /// (`Focus`). Optional, so a banner started by an older build still decodes and shows the pulse.
        public var focus: Focus?
        /// The last few minutes of heart rate, oldest first, one reading every 15 seconds, for the Ring
        /// banner's line. Optional, so a banner started by an older build still decodes.
        public var recent: [Int]?
        /// Where the live heart rate comes from when it is not the strap: "Fitbit" (Fitbit step 6b, 28 Nov 2026).
        /// Optional, so a banner started by an older build still decodes and reads as the strap's.
        public var source: String?

        public init(bpm: Int?, recovery: Int?, bonded: Bool, effort: Int? = nil,
                    sampledAt: Date? = nil, lastBPM: Int? = nil,
                    lastSampledAt: Date? = nil, zoneNumber: Int? = nil,
                    ceilingBPM: Int? = nil, workout: Workout? = nil,
                    charging: Bool? = nil, batteryPct: Int? = nil, focus: Focus? = nil, recent: [Int]? = nil,
                    source: String? = nil) {
            self.bpm = bpm
            self.recovery = recovery
            self.bonded = bonded
            self.effort = effort
            self.sampledAt = sampledAt
            self.lastBPM = lastBPM
            self.lastSampledAt = lastSampledAt
            self.zoneNumber = zoneNumber
            self.ceilingBPM = ceilingBPM
            self.workout = workout
            self.charging = charging
            self.batteryPct = batteryPct
            self.focus = focus
            self.recent = recent
            self.source = source
        }
    }

    /// One thing that matters more than the pulse right now. iOS opens one banner on the Lock Screen and stacks
    /// the rest, so Aura's one banner changes what it shows rather than starting a second one. Exactly one
    /// field is set; each carries the state its own banner type shows when Aura's banner is not running.
    public struct Focus: Codable, Hashable {
        public var timer: Countdown?
        public var water: WaterActivityAttributes.ContentState?
        public var streak: StreakActivityAttributes.ContentState?
        public var fast: FastActivityAttributes.ContentState?
        /// Optional, so a banner started by an older build still decodes.
        public var urge: SoberUrgeActivityAttributes.ContentState?

        public init(timer: Countdown? = nil,
                    water: WaterActivityAttributes.ContentState? = nil,
                    streak: StreakActivityAttributes.ContentState? = nil,
                    fast: FastActivityAttributes.ContentState? = nil,
                    urge: SoberUrgeActivityAttributes.ContentState? = nil) {
            self.timer = timer
            self.water = water
            self.streak = streak
            self.fast = fast
            self.urge = urge
        }
    }

    /// Aura's timer as the banner shows it. The countdown ticks on its own from `endsAt`; a push is needed only to
    /// pause, resume, add time or finish.
    public struct Countdown: Codable, Hashable {
        /// "Timer", "Nap", worded app-side.
        public var label: String
        public var endsAt: Date
        /// Whole seconds left while paused; nil while it runs.
        public var pausedRemaining: Int?
        /// Time is up: the banner says so for a moment.
        public var done: Bool

        public init(label: String, endsAt: Date, pausedRemaining: Int? = nil, done: Bool = false) {
            self.label = label
            self.endsAt = endsAt
            self.pausedRemaining = pausedRemaining
            self.done = done
        }
    }

    /// A recorded cardio session, as the banner needs it: its name, its clock, and whether it is paused.
    public struct Workout: Codable, Hashable {
        public var sport: String
        /// SF Symbol for the sport.
        public var symbol: String
        /// The session's start shifted by every paused stretch, so a system timer counting up from it
        /// reads the active time without a push each second.
        public var clockStart: Date
        /// Whole seconds of active time when paused; nil while the clock runs.
        public var pausedElapsed: Int?
        /// A time goal, in seconds of active time. The banner fills toward it on its own, from `clockStart`.
        /// Every goal field is optional, so a banner started by an older build still decodes.
        public var goalSeconds: Int?
        /// A distance goal's progress, 0…1, pushed as the distance grows (in steps of a hundredth).
        public var goalFraction: Double?
        /// "of 30:00" / "2.4 of 5 km", worded app-side: the extension ships no string catalog.
        public var goalLabel: String?
        public var goalReached: Bool?
        /// Which banner the sport wears (`Kind`). Every figure below is optional, so a banner started by an
        /// older build still decodes and draws the session as before.
        public var kind: Kind?
        /// Route distance in metres, rounded app-side to 10 m so the banner is not pushed on every fix.
        public var meters: Double?
        /// Average pace in seconds per kilometre, nil until the route is long enough to mean anything.
        public var secPerKm: Double?
        /// The distance and pace read in miles; nil is kilometres. `meters` and `secPerKm` stay as they are.
        public var miles: Bool?
        public var avgBpm: Int?
        public var peakBpm: Int?
        /// The session's strain, to one decimal, as the live screen shows it.
        public var strain: Double?

        public init(sport: String, symbol: String, clockStart: Date, pausedElapsed: Int?,
                    goalSeconds: Int? = nil, goalFraction: Double? = nil, goalLabel: String? = nil,
                    goalReached: Bool? = nil, kind: Kind? = nil, meters: Double? = nil, secPerKm: Double? = nil,
                    avgBpm: Int? = nil, peakBpm: Int? = nil, strain: Double? = nil) {
            self.sport = sport
            self.symbol = symbol
            self.clockStart = clockStart
            self.pausedElapsed = pausedElapsed
            self.goalSeconds = goalSeconds
            self.goalFraction = goalFraction
            self.goalLabel = goalLabel
            self.goalReached = goalReached
            self.kind = kind
            self.meters = meters
            self.secPerKm = secPerKm
            self.avgBpm = avgBpm
            self.peakBpm = peakBpm
            self.strain = strain
        }

        /// The session without its running figures: what changes only when the wearer acts (start, pause, goal).
        /// A change here is pushed at once; the figures are pushed on a slower beat.
        public var edges: Workout {
            var w = self
            w.meters = nil; w.secPerKm = nil; w.avgBpm = nil; w.peakBpm = nil; w.strain = nil
            if goalSeconds == nil { w.goalFraction = nil; w.goalLabel = nil }
            return w
        }

        public var hasGoal: Bool { goalSeconds != nil || goalFraction != nil }

        public var isPaused: Bool { pausedElapsed != nil }

        /// The banner a sport wears, chosen by what its live figures mean. Similar sports share one: a walk
        /// and a run both read pace a kilometre; a ride reads speed; a rower reads a 500 m split.
        public enum Kind: String, Codable, Hashable, Sendable {
            /// Run, walk, hike, ruck: time, pace /km, km.
            case foot
            /// Ride, skate, ski: time, km/h, km.
            case glide
            /// Open-water swim: time, pace /100 m, metres.
            case swim
            /// Row, kayak, paddleboard on water: time, split /500 m, km.
            case paddle
            /// Treadmill, bike trainer, elliptical, stairs: time, average bpm, strain.
            case steady
            /// Intervals, courts, teams, combat: time, strain, peak bpm.
            case burst
            /// Weights: time, strain, peak bpm, in volt.
            case strength
            /// Yoga, pilates, stretching, breathwork: time and average bpm, nothing louder.
            case calm

            /// Whether its figures come from the route.
            public var usesRoute: Bool { [.foot, .glide, .swim, .paddle].contains(self) }

            /// The banner for `sport`. `routed` is whether the session records a route: a distance sport
            /// done without one (a treadmill run) reads as steady cardio.
            public static func of(sport: String, routed: Bool) -> Kind {
                let s = sport.lowercased()
                func has(_ words: String...) -> Bool { words.contains { s.contains($0) } }
                if routed {
                    if has("swim") { return .swim }
                    if has("row", "kayak", "paddle", "canoe") { return .paddle }
                    if has("cycl", "bik", "ride", "skat", "ski", "snowboard", "sail", "wheelchair") { return .glide }
                    if has("run", "jog", "walk", "hik", "ruck", "snowshoe") { return .foot }
                }
                if has("yoga", "pilates", "stretch", "meditat", "mobility", "breath", "tai chi") { return .calm }
                if has("strength", "weight", "lift", "bodybuild", "calisthenics") { return .strength }
                if has("treadmill", "indoor", "spin", "ellip", "stair", "row machine", "swim", "walk", "run",
                       "cycl", "bik", "hik", "ruck") { return .steady }
                return .burst
            }
        }
    }

    /// Static title shown for the session.
    public var title: String

    public init(title: String = "Live HR") {
        self.title = title
    }
}
#endif
