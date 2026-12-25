import Foundation

/// The day the wearer trains for: its name, its date and the four phases before it. Dates are calendar dates, so a
/// flight or a change of clocks never moves them.
struct EventCountdown: Codable, Equatable, Sendable {
    enum Phase: Int, CaseIterable, Sendable { case base, build, peak, taper }

    static let key = "noop.event.v1"
    /// Base 56 days, build 56, peak 14, taper 14: the plan begins this long before the day.
    static let length = 140
    private static let shares = [0, 0.4, 0.8, 0.9]

    var name: String
    private(set) var on: String
    /// Each phase's first day, in order; a phase ends where the next one starts, the last on the day itself.
    private(set) var starts: [String]

    /// The usual plan. With less time than it needs, the phases keep their shares of the days that are left.
    init(name: String, day: YearBarDay, today: YearBarDay) {
        self.name = name
        on = day.key
        let days = min(Self.length, max(0, day.number - today.number))
        starts = Self.shares.map { day.adding(Int(($0 * Double(days)).rounded()) - days).key }
    }

    private init(name: String, day: YearBarDay, starts: [YearBarDay]) {
        self.name = name
        on = day.key
        self.starts = starts.map(\.key)
    }

    var day: YearBarDay { YearBarDay(key: on) ?? YearBarDay(2000, 1, 1) }

    func start(_ phase: Phase) -> YearBarDay { YearBarDay(key: starts[phase.rawValue]) ?? day }
    func end(_ phase: Phase) -> YearBarDay { Phase(rawValue: phase.rawValue + 1).map(start) ?? day }
    func days(_ phase: Phase) -> Int { end(phase).number - start(phase).number }

    /// The dates a phase may start on: between its neighbours, so the phases stay in order.
    func room(_ phase: Phase) -> ClosedRange<YearBarDay> {
        let from = Phase(rawValue: phase.rawValue - 1).map(start) ?? day.adding(-730)
        return min(from, start(phase))...end(phase)
    }

    mutating func move(_ phase: Phase, to date: YearBarDay) {
        let room = room(phase)
        starts[phase.rawValue] = min(room.upperBound, max(room.lowerBound, date)).key
    }

    /// The day moves, and the plan before it with it.
    mutating func move(to date: YearBarDay) {
        let by = date.number - day.number
        self = Self(name: name, day: date, starts: Phase.allCases.map { start($0).adding(by) })
    }

    // MARK: Where it stands

    /// Days still to go; 0 on the day, below 0 after it.
    func left(on today: YearBarDay) -> Int { day.number - today.number }

    /// The phase running on `today` with its week; nil before the plan begins and from the day itself on.
    func running(on today: YearBarDay) -> (phase: Phase, week: Int, of: Int)? {
        guard left(on: today) > 0, let phase = Phase.allCases.last(where: { start($0) <= today && days($0) > 0 && today < end($0) }) else { return nil }
        return (phase, (today.number - start(phase).number) / 7 + 1, (days(phase) + 6) / 7)
    }

    // MARK: Kept

    /// Nil for a record that cannot be read, so a damaged one is a card without a day and not a wrong count.
    static func decode(_ data: Data?) -> EventCountdown? {
        guard let kept = data.flatMap({ try? JSONDecoder().decode(Self.self, from: $0) }), kept.starts.count == Phase.allCases.count else { return nil }
        let dates = kept.starts.compactMap(YearBarDay.init(key:)) + [YearBarDay(key: kept.on)].compactMap { $0 }
        return dates.count == Phase.allCases.count + 1 && dates == dates.sorted() ? kept : nil
    }

    static func load(from defaults: UserDefaults = .standard) -> EventCountdown? { decode(defaults.data(forKey: key)) }

    static func save(_ event: EventCountdown?, to defaults: UserDefaults = .standard) {
        guard let event else { return defaults.removeObject(forKey: key) }
        if let data = try? JSONEncoder().encode(event) { defaults.set(data, forKey: key) }
    }
}
