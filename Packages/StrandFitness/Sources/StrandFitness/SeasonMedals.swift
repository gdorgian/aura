import Foundation

/// Season medals (plan E1): one medal for each weather season of each year, for 8 balanced weeks in it. A week is
/// balanced with 5 nights of 7 h and either 3 sessions or 2 rest days (Charge red, the rest Rhythm counts). A week
/// belongs to the season that holds its middle day, so a season has 13 weeks. A missed season comes back next year.
///
/// A season medal is a rare trophy, one per season and year ("Winter 2027"): it pays an epic chest and has the
/// full-screen moment. Only earned seasons appear; one still running never shows as locked.
public enum SeasonMedal {
    /// Weather seasons, named for the northern hemisphere: winter is December to February, spring March to May,
    /// summer June to August, autumn September to November.
    public enum Season: Int, CaseIterable, Sendable {
        case winter = 1, spring, summer, autumn

        public var name: String {
            switch self {
            case .winter: "Winter"
            case .spring: "Spring"
            case .summer: "Summer"
            case .autumn: "Autumn"
            }
        }
    }

    public static let weeksNeeded = 8
    static let nightsNeeded = 5, sessionsNeeded = 3, restDaysNeeded = 2

    /// "season-2027-1": Winter 2027. The year is the one the season ends in, so the winter from December 2026 to
    /// February 2027 is Winter 2027.
    public static func id(year: Int, season: Season) -> String { "season-\(year)-\(season.rawValue)" }

    public static func parse(_ id: String) -> (year: Int, season: Season)? {
        let parts = id.split(separator: "-")
        guard parts.count == 3, parts[0] == "season", let year = Int(parts[1]), let q = Int(parts[2]),
              let season = Season(rawValue: q) else { return nil }
        return (year, season)
    }

    /// The trophy a season id names; its name is the season's, and the year is read from the id.
    public static func trophy(_ id: String) -> Trophy? {
        parse(id).map { Trophy(id: id, name: $0.season.name, family: .rare, thresholds: [Double(weeksNeeded)], unit: "balanced weeks") }
    }

    /// One event per balanced week, dated by the day the week became balanced, for each season that reached 8.
    static func events(_ days: [TrophySources.Day], sessions: [Date], calendar cal: Calendar) -> [String: [TrophyEvent]] {
        struct Week { var nights: [Date] = [], trained: [Date] = [], rest: [Date] = [] }
        var weeks: [Date: Week] = [:]
        for d in days {
            guard let w = cal.dateInterval(of: .weekOfYear, for: d.date)?.start else { continue }
            if (d.sleepMin ?? 0) >= TrophySources.fullNightMin { weeks[w, default: Week()].nights.append(d.date) }
            if (d.recovery ?? 100) < TrophySources.red { weeks[w, default: Week()].rest.append(d.date) }
        }
        for s in sessions {
            guard let w = cal.dateInterval(of: .weekOfYear, for: s)?.start else { continue }
            weeks[w, default: Week()].trained.append(s)
        }
        var out: [String: [TrophyEvent]] = [:]
        for (start, w) in weeks where w.nights.count >= nightsNeeded {
            let moved = [w.trained.count >= sessionsNeeded ? w.trained.sorted()[sessionsNeeded - 1] : nil,
                         w.rest.count >= restDaysNeeded ? w.rest.sorted()[restDaysNeeded - 1] : nil].compactMap { $0 }.min()
            guard let moved, let middle = cal.date(byAdding: .day, value: 3, to: start) else { continue }
            let c = cal.dateComponents([.year, .month], from: middle)
            guard let year = c.year, let month = c.month, let season = Season(rawValue: month % 12 / 3 + 1) else { continue }
            let night = w.nights.sorted()[nightsNeeded - 1]
            out[id(year: month == 12 ? year + 1 : year, season: season), default: []].append(TrophyEvent(date: max(night, moved)))
        }
        return out.filter { $0.value.count >= weeksNeeded }.mapValues { $0.sorted { $0.date < $1.date } }
    }
}
