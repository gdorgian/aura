import Foundation

/// Learns when this wearer opens the app, so scores can be ready just before they look. A week of half-hour
/// slots, each a count that fades as new opens arrive, so a changed routine takes over within weeks. It stays on
/// the phone and knows only times of day. Pure, so every rule is testable.
public struct AppOpenModel: Codable, Equatable, Sendable {
    static let slotsPerDay = 48
    /// Each new open shrinks every older one by this much.
    static let fade = 0.985
    /// Fewer opens than this and there is no pattern to trust.
    static let opensToTrust = 10
    /// A slot counts as likely once it holds this share of the busiest slot's weight.
    static let shareOfPeak = 0.4
    /// Opens closer together than this are one visit.
    static let sameVisitSeconds: TimeInterval = 20 * 60

    private(set) var slots = [Double](repeating: 0, count: 7 * slotsPerDay)
    private(set) var opens = 0
    private(set) var lastOpen: Date?

    public init() {}

    public mutating func recordOpen(at date: Date, calendar: Calendar = .current) {
        if let lastOpen, date.timeIntervalSince(lastOpen) < Self.sameVisitSeconds {
            self.lastOpen = date
            return
        }
        lastOpen = date
        opens += 1
        for i in slots.indices { slots[i] *= Self.fade }
        let slot = Self.slot(of: date, calendar: calendar)
        slots[slot] += 1
        // A person who opens at 7:10 is as likely at 7:35: half a count either side.
        slots[(slot + 1) % slots.count] += 0.5
        slots[(slot + slots.count - 1) % slots.count] += 0.5
    }

    /// The start of the next likely slot within `horizon` of `now`, or nil when no pattern says so.
    public func nextLikelyOpen(after now: Date, within horizon: TimeInterval = 12 * 3600,
                               calendar: Calendar = .current) -> Date? {
        guard opens >= Self.opensToTrust, let peak = slots.max(), peak > 0 else { return nil }
        let start = calendar.date(bySettingHour: calendar.component(.hour, from: now),
                                  minute: calendar.component(.minute, from: now) < 30 ? 0 : 30,
                                  second: 0, of: now) ?? now
        var at = start
        while at.timeIntervalSince(now) <= horizon {
            if at >= now, slots[Self.slot(of: at, calendar: calendar)] >= peak * Self.shareOfPeak { return at }
            at = at.addingTimeInterval(1800)
        }
        return nil
    }

    /// True when `now` is within `lead` of a likely open, or already inside a likely slot.
    public func openIsLikelySoon(at now: Date, lead: TimeInterval = 45 * 60, calendar: Calendar = .current) -> Bool {
        guard let next = nextLikelyOpen(after: now.addingTimeInterval(-1800), within: lead + 1800,
                                        calendar: calendar) else { return false }
        return next.timeIntervalSince(now) <= lead
    }

    private static func slot(of date: Date, calendar: Calendar) -> Int {
        let c = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        let day = ((c.weekday ?? 1) - 1) % 7
        return day * slotsPerDay + (c.hour ?? 0) * 2 + ((c.minute ?? 0) >= 30 ? 1 : 0)
    }
}

/// When the app's heavy work may run, so the wearer neither waits for it nor feels it. Pure rules; the app feeds
/// in what it can see of the phone.
public enum BackgroundWorkPolicy {
    public static let idleSyncSeconds = 30 * 60
    public static let phoneIdleAfter: TimeInterval = 30 * 60
    public static let foregroundRescoreSpacing: TimeInterval = 5 * 60
    /// While the phone is hot, an open app re-scores this far apart: heat comes from sustained work.
    public static let hotForegroundRescoreSpacing: TimeInterval = 30 * 60

    /// How long until the next strap sync. A phone locked this long has nobody looking at it, and the strap keeps
    /// everything, so syncing can wait, unless the wearer is about to look or a wake window needs fresh readings.
    /// A hot phone (thermal state serious or critical) waits the idle interval too: the strap keeps everything, and
    /// each sync wakes the radio and the CPU (3 Nov 2026 heat reports).
    public static func syncInterval(baseSeconds: Int, lockedFor: TimeInterval?, openLikelySoon: Bool,
                                    needsFreshReadings: Bool, hot: Bool = false) -> Int {
        guard !needsFreshReadings else { return baseSeconds }
        if hot { return max(baseSeconds, idleSyncSeconds) }
        guard !openLikelySoon, let lockedFor, lockedFor >= phoneIdleAfter else { return baseSeconds }
        return max(baseSeconds, idleSyncSeconds)
    }

    /// A sync while the wearer uses another app waits, so scoring never slows what they are doing. On charge or
    /// just before they are expected, it goes ahead. Whatever waits is run when the app next opens.
    /// A hot phone holds it too, charging or not: charging adds heat of its own.
    public static func holdScoringWhilePhoneInUse(isBackground: Bool, phoneLocked: Bool, charging: Bool,
                                                  openLikelySoon: Bool, hot: Bool = false) -> Bool {
        isBackground && (hot || (!phoneLocked && !charging && !openLikelySoon))
    }

    /// With the app open, a sync seconds after the last pass only adds a few minutes of today's heart rate.
    /// Never skipped while today's scores are missing: that is the pass the wearer is waiting for.
    public static func skipForegroundRescore(secondsSinceLastPass: Double?, todayIsScored: Bool,
                                             hot: Bool = false) -> Bool {
        guard todayIsScored, let since = secondsSinceLastPass, since >= 0 else { return false }
        return since < (hot ? hotForegroundRescoreSpacing : foregroundRescoreSpacing)
    }

    /// In the background a re-score runs at most this often while today is already scored: the strap hands over
    /// small chunks all day (238 syncs and 129 re-scores in a day on one phone, 4 Nov 2026), and nobody
    /// is looking. The next sync after the spacing scores everything that arrived; opening the app scores at once.
    public static let backgroundRescoreSpacing: TimeInterval = 15 * 60

    /// Whether a background pass after a sync can wait. Never for last night's first scoring after waking
    /// (`nightWanted`) or while today has no score yet.
    public static func skipBackgroundRescore(secondsSinceLastPass: Double?, todayIsScored: Bool,
                                             nightWanted: Bool, hot: Bool = false) -> Bool {
        guard todayIsScored, !nightWanted, let since = secondsSinceLastPass, since >= 0 else { return false }
        return since < (hot ? hotForegroundRescoreSpacing : backgroundRescoreSpacing)
    }
}
