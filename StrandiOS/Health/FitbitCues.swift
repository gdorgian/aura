import Foundation

/// When a session's pulses reach the Fitbit (rest, timer, breathing, workout, zones, a
/// pace to beat, the fasting goal). A pulse needs the tracker channel open, which took 5 to 16 s on a real Air
/// (`FitbitAirLink`). So a pulse whose time is known opens the channel ahead of it, and one nobody could foresee
/// comes as soon as the channel is open. The channel stays open while the next pulse is close, then goes back to
/// Google Health.
struct FitbitCues: Equatable {
    enum Source: CaseIterable { case timer, lift, breathing }

    /// The channel opens this long before a known pulse.
    static let lead: TimeInterval = 16
    /// The channel stays open for a pulse this close.
    static let hold: TimeInterval = 30
    /// A known pulse is dropped once it is this late: a breath's cue after its breath says the wrong thing.
    static let late: TimeInterval = 1.5
    /// An unforeseen one still means something this long after its moment.
    static let suddenLate: TimeInterval = 30
    /// Two unforeseen pulses closer than this are one: a zone cue is several quick strap buzzes.
    static let suddenGap: TimeInterval = 20

    private(set) var planned: [Source: [Date]] = [:]
    private(set) var sudden: Date?
    private var lastSudden: Date?
    private var lastTaken = Date.distantPast

    /// The known pulses of `source`, in place of the ones it had. One already sent is not sent again: a timer plans
    /// anew the moment it ends.
    mutating func plan(_ source: Source, at dates: [Date]) {
        let left = dates.filter { $0 > lastTaken }.sorted()
        planned[source] = left.isEmpty ? nil : left
    }

    /// A pulse now. False when one was asked for a moment ago.
    mutating func ask(at now: Date) -> Bool {
        if let lastSudden, abs(now.timeIntervalSince(lastSudden)) < Self.suddenGap { return false }
        lastSudden = now
        sudden = now
        return true
    }

    /// The next pulse still worth sending: one that is due (`now` or a moment past), or one to come.
    func next(at now: Date) -> Date? {
        let known = planned.values.compactMap { dates in dates.first { $0 > now.addingTimeInterval(-Self.late) } }.min()
        guard let sudden, now.timeIntervalSince(sudden) <= Self.suddenLate else { return known }
        return min(sudden, known ?? sudden)
    }

    /// Drops every pulse due by `now`: one buzz stands for all of them.
    mutating func taken(at now: Date) {
        lastTaken = max(lastTaken, now)
        for (source, dates) in planned { plan(source, at: dates) }
        if let sudden, sudden <= now { self.sudden = nil }
    }

    /// Seconds until the channel should open for `pulse`.
    static func opensIn(for pulse: Date, now: Date) -> TimeInterval {
        max(0, pulse.timeIntervalSince(now) - lead)
    }

    /// Whether an open channel waits for `pulse`.
    static func waits(for pulse: Date?, now: Date) -> Bool {
        pulse.map { $0.timeIntervalSince(now) <= hold } ?? false
    }
}
