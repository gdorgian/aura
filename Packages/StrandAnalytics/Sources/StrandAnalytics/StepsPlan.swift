import Foundation

/// Where a WHOOP 5.0 or MG is worn. WHOOP sells wear for each of these places.
public enum StrapPlacement: String, Codable, CaseIterable, Sendable {
    case wrist, arm, torso, waist, leg

    /// The wrist rule was measured on a wrist only, so every other place keeps the counter as the strap gives it.
    public var stepRule: StepRule { self == .wrist ? .walks : .counter }
}

/// How the strap's step counter is read.
public enum StepRule: String, Codable, Sendable {
    /// Every tick the strap labels walking or running.
    case counter
    /// Ticks that belong to a walk (`WalkCounter`).
    case walks
}

/// How a strap's ticks become steps from `fromDay` on ("" = from the start).
public struct StepRecipe: Codable, Equatable, Sendable {
    public var fromDay: String
    public var rule: StepRule
    /// Counted ticks per real step: 0.5 when the strap counts half of them.
    public var ticksPerStep: Double

    public init(fromDay: String = "", rule: StepRule = .counter, ticksPerStep: Double = 1) {
        self.fromDay = fromDay; self.rule = rule; self.ticksPerStep = ticksPerStep
    }

    public func steps(fromTicks ticks: Int) -> Int {
        Int((Double(ticks) / max(ticksPerStep, StepCalibration.lowestRatio)).rounded())
    }

    /// Names the recipe in a cache key.
    public var key: String { "\(rule.rawValue):\(ticksPerStep.bitPattern)" }

    fileprivate func counts(as other: StepRecipe) -> Bool { rule == other.rule && ticksPerStep == other.ticksPerStep }
}

/// The recipes of one strap by day, so a new rule, placement or correction starts on a new day: the running day never
/// drops and past days keep their numbers.
public struct StepPlan: Codable, Equatable, Sendable {
    public private(set) var entries: [StepRecipe]

    public init(entries: [StepRecipe] = []) { self.entries = entries }

    public func recipe(for day: String) -> StepRecipe? { entries.last { $0.fromDay <= day } }

    /// Brings the plan to `want` from `tomorrow` on. An empty plan starts at `want`, unless days were already counted
    /// the old way (`before`): those keep it.
    public mutating func settle(_ want: StepRecipe, today: String, tomorrow: String, before: StepRecipe?) {
        if entries.isEmpty {
            var first = before ?? want
            first.fromDay = ""
            entries = [first]
        }
        entries.removeAll { $0.fromDay > today && !$0.counts(as: want) }
        guard let last = entries.last, !last.counts(as: want) else { return }
        entries.append(StepRecipe(fromDay: tomorrow, rule: want.rule, ticksPerStep: want.ticksPerStep))
    }

    /// Counts one past day by `want`. Every other day stays as it is.
    public mutating func recount(_ day: String, next following: String, today: String, by want: StepRecipe) {
        guard day < today, let after = recipe(for: following) else { return }
        var next = entries.filter { $0.fromDay < day }
        next.append(StepRecipe(fromDay: day, rule: want.rule, ticksPerStep: want.ticksPerStep))
        next.append(StepRecipe(fromDay: following, rule: after.rule, ticksPerStep: after.ticksPerStep))
        next += entries.filter { $0.fromDay > following }
        entries = next.reduce(into: []) { kept, entry in
            if kept.last.map({ !$0.counts(as: entry) }) ?? true { kept.append(entry) }
        }
    }
}

/// One clock hour in which the phone was carried: its steps, and the strap's by each rule.
public struct StepHour: Equatable, Sendable {
    public let day: String
    public let counter: Int
    public let walks: Int
    public let phone: Int

    public init(day: String, counter: Int, walks: Int, phone: Int) {
        self.day = day; self.counter = counter; self.walks = walks; self.phone = phone
    }

    /// Under a tenth of the phone's steps the strap was off the body, not counting low.
    public var worn: Bool { counter * 10 >= phone }
}

/// How many steps a strap counts for each step the wearer's iPhone counts. The phone is within 3 % of counted steps at
/// normal walking speed wherever it is carried (10.1111/sms.13074). A phone carried for part of an hour makes the strap
/// look high, never low, so only a strap that counts too few is corrected.
public struct StepCalibration: Codable, Equatable, Sendable {
    /// An hour this full of phone steps had the phone on the wearer for most of it.
    public static let minPhoneSteps = 500
    public static let minHours = 8
    public static let minDays = 4
    /// Only the newest hours count, so a moved strap or new strap software shows within days.
    public static let recentHours = 20
    /// Walks of `walkSteps` steps needed when there are too few phone hours.
    public static let minWalks = 3
    public static let walkSteps = 100
    /// The strongest correction, three steps for each one counted.
    public static let lowestRatio = 1.0 / 3
    static let maxSpread = 0.5

    /// Strap steps for each real step.
    public let ratio: Double
    public let hours: Int
    public let days: Int
    /// Too scattered to correct by.
    public let uneven: Bool

    public var enough: Bool { hours >= Self.minHours && days >= Self.minDays }

    public static func fit(_ all: [StepHour], by rule: StepRule) -> StepCalibration {
        let used = all.filter { $0.phone >= minPhoneSteps && $0.worn }.suffix(recentHours)
        let ratios = used.map { Double(rule == .walks ? $0.walks : $0.counter) / Double($0.phone) }.sorted()
        guard !ratios.isEmpty else { return StepCalibration(ratio: 1, hours: 0, days: 0, uneven: false) }
        let mid = median(ratios)
        let spread = ratios[ratios.count * 3 / 4] - ratios[ratios.count / 4]
        return StepCalibration(ratio: mid, hours: ratios.count, days: Set(used.map(\.day)).count,
                               uneven: spread > maxSpread * mid)
    }

    /// The ratio from guided walks, or nil until there are enough that agree.
    public static func walkRatio(_ counts: [Int]) -> Double? {
        guard counts.count >= minWalks else { return nil }
        let sorted = counts.suffix(minWalks).map { Double($0) / Double(walkSteps) }.sorted()
        let mid = median(sorted)
        guard mid > 0, sorted.last! - sorted.first! <= 0.3 * mid else { return nil }
        return mid
    }

    private static func median(_ sorted: [Double]) -> Double {
        let half = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[half] : (sorted[half - 1] + sorted[half]) / 2
    }
}

/// What the wearer chose for one strap and what Aura measured on it. New fields must be optional: an older record has
/// to keep decoding.
public struct StrapStepSettings: Codable, Equatable, Sendable {
    /// Nil until the wearer says; the iPhone then decides which rule fits (`countingRule`).
    public private(set) var placement: StrapPlacement?
    /// When the placement last moved; phone hours before it say nothing about the new place.
    public private(set) var movedAt: Int?
    /// Correct a low count from the phone or from guided walks.
    public var corrects = true
    public private(set) var found: StepCalibration?
    /// With no placement chosen: what the wrist rule would give, and whether the iPhone has shown that it fits.
    private var wristFound: StepCalibration?
    private var wristFits: Bool?
    /// Steps counted in the guided walks of 100, newest last.
    public private(set) var walks: [Int] = []
    /// The correction in use, in ticks per step.
    public private(set) var correction: Double?
    public var hintClosed = false
    /// The line about the wearer's own correction was closed.
    public var ownHintClosed: Bool?
    public var plan = StepPlan()

    public init() {}

    /// The wrist rule can only lower a count, so with no placement chosen it waits until the iPhone shows that the
    /// count stays whole under it. A strap that counts too few, or has no phone hours yet, keeps the counter.
    public var countingRule: StepRule { placement?.stepRule ?? (wristFits == true ? .walks : .counter) }

    /// The first answer names where the strap has been; a later one moves it.
    public mutating func place(_ new: StrapPlacement, now: Int) {
        guard new != placement else { return }
        let first = placement == nil, rule = countingRule
        placement = new
        if !first {
            // What was measured belongs to the old place.
            movedAt = now
            found = nil; walks = []; correction = nil
        } else if countingRule != rule {
            found = new == .wrist ? wristFound : nil
            walks = []; correction = nil
        }
        wristFound = nil; wristFits = nil
        hintClosed = true
        measure()
    }

    /// Takes in the hours shared with the iPhone. With no placement chosen they also decide the rule: the wrist rule
    /// comes in once it counts at least 90 of the phone's 100 steps, and goes again only when it falls under 80, so
    /// the rule does not change from day to day.
    public mutating func take(_ hours: [StepHour]) {
        if placement == nil {
            let wrist = StepCalibration.fit(hours, by: .walks)
            wristFound = wrist
            if wrist.enough, !wrist.uneven {
                let fits = wrist.ratio >= (wristFits == true ? 0.80 : 0.90)
                if fits != (wristFits ?? false) { walks = []; correction = nil }
                wristFits = fits
            }
        }
        found = .fit(hours, by: countingRule)
        measure()
    }

    public mutating func add(walk counted: Int) {
        walks = Array((walks + [counted]).suffix(StepCalibration.minWalks))
        measure()
    }

    /// The measured ratio: from phone hours when there are enough, else from guided walks.
    public var ratio: Double? {
        if let found, found.enough { return found.uneven ? nil : found.ratio }
        return StepCalibration.walkRatio(walks)
    }

    /// Takes up a new correction only when it moved by more than 5 %, and drops it only once the strap counts at least
    /// 95 of 100, so the daily figure does not wander with each new hour.
    private mutating func measure() {
        guard let ratio else { return }
        guard ratio < (correction == nil ? 0.90 : 0.95) else { correction = nil; return }
        let bounded = max(ratio, StepCalibration.lowestRatio)
        if let correction, abs(bounded / correction - 1) <= 0.05 { return }
        correction = (bounded * 100).rounded() / 100
    }

    /// The correction applies once the wearer has said where the strap is.
    public var applied: Double? { corrects && placement != nil ? correction : nil }

    /// How this strap's steps should be counted. `manual` is the wearer's own ticks per step (1 = none) and wins.
    public func wanted(manual: Double) -> StepRecipe {
        StepRecipe(rule: countingRule, ticksPerStep: manual != 1 ? manual : applied ?? 1)
    }

    /// The strap's count is far from the phone's on many days, and the wearer has not said where they wear it.
    public func hints(manual: Double) -> Bool {
        guard placement == nil, manual == 1, !hintClosed, let found, found.enough, !found.uneven else { return false }
        return found.ratio < 0.75 || found.ratio > 1.35
    }
}
