import Foundation

/// What Biscuit reacts to on the tab bar. The wearer can turn each one off.
public enum BiscuitTopic: String, CaseIterable, Codable, Sendable {
    /// Rain, snow, cold, wind, heat, thunder, fog, and the sun after rain.
    case weather
    /// Drinks as they are logged, and the day's water against its goal.
    case water
    /// Workouts, trophies, goals, personal bests and breathing sessions.
    case training
    /// Gentle on a hard day.
    case cheer
    /// The morning stretch, the weekend, birthdays, and bed.
    case day
}

/// What Biscuit has done and said lately, and whether it may do or say one more thing.
public struct BiscuitDiary: Codable, Equatable, Sendable {
    /// Lines it says in one day, whatever they are about.
    public static let linesPerDay = 3
    /// The same line does not come back for this long.
    static let lineRest: TimeInterval = 21 * 86_400
    /// Nothing is remembered longer than this.
    private static let memory: TimeInterval = 60 * 86_400

    private var day = ""
    /// Things done today that nobody asked for.
    private var own = 0
    private var lastOwn = Date.distantPast
    private var spoken = 0
    /// When it last did each thing, and last said each line.
    private var did: [String: Date] = [:]
    private var said: [String: Date] = [:]
    /// The sky it last did something about, and when.
    private var sky: BiscuitSky?
    private var skyAt = Date.distantPast

    public init() {}

    /// How many things of its own it does in a day, and how long it waits between two.
    static func pace(_ liveliness: BiscuitLiveliness) -> (perDay: Int, gap: TimeInterval) {
        switch liveliness {
        case .calm: (5, 60 * 60)
        case .usual: (12, 25 * 60)
        case .lively: (20, 12 * 60)
        }
    }

    /// Something of its own: taken when `name` last came longer than `every` ago and the day has room for it.
    /// `turn` is for what has just changed outside, which does not wait for the gap between two.
    public mutating func claim(_ name: String, every: TimeInterval, turn: Bool = false, liveliness: BiscuitLiveliness = .usual,
                               on day: String, now: Date) -> Bool {
        open(day, now)
        let pace = Self.pace(liveliness)
        guard own < pace.perDay, turn || now.timeIntervalSince(lastOwn) >= pace.gap else { return false }
        if let last = did[name], now.timeIntervalSince(last) < every { return false }
        did[name] = now
        own += 1
        lastOwn = now
        return true
    }

    /// An answer to something the wearer did: only its own rest holds it back.
    public mutating func answer(_ name: String, every: TimeInterval = 0, on day: String, now: Date) -> Bool {
        open(day, now)
        if let last = did[name], now.timeIntervalSince(last) < every { return false }
        did[name] = now
        return true
    }

    /// The sky it last did something about, while that is still the same weather to anyone.
    public func lastSky(now: Date) -> BiscuitSky? { now.timeIntervalSince(skyAt) < 8 * 3600 ? sky : nil }

    public mutating func felt(_ sky: BiscuitSky, now: Date) { (self.sky, skyAt) = (sky, now) }

    public func last(_ name: String) -> Date? { did[name] }

    /// Room for one more line today, with `keep` of them held back for later in the day.
    public func maySpeak(on day: String, keep: Int = 0, limit: Int = linesPerDay) -> Bool {
        (day == self.day ? spoken : 0) < limit - keep
    }

    public mutating func spoke(on day: String, now: Date) {
        open(day, now)
        spoken += 1
    }

    /// The line of `lines` it has not said for longest, or nil when each one is still fresh in the ear.
    public mutating func line(from lines: [String], now: Date) -> String? {
        guard let line = lines.min(by: { (said[$0] ?? .distantPast) < (said[$1] ?? .distantPast) }),
              now.timeIntervalSince(said[line] ?? .distantPast) >= Self.lineRest else { return nil }
        said[line] = now
        return line
    }

    private mutating func open(_ day: String, _ now: Date) {
        guard day != self.day else { return }
        self.day = day
        (own, spoken, lastOwn) = (0, 0, .distantPast)
        did = did.filter { now.timeIntervalSince($0.value) < Self.memory }
        said = said.filter { now.timeIntervalSince($0.value) < Self.memory }
    }
}
