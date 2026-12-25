import Foundation

/// A separate art namespace. Recompute from the current, deduplicated workout history after edits.
enum AuraSportMedals {
    static let thresholds = [1, 5, 15, 40, 100]

    struct Sport: Hashable, Sendable {
        let name: String
        let slug: String
        var isPrivate: Bool { slug == "sexual-activity" || slug == "other" }

        func key(tier: Int) -> String? {
            guard (1...thresholds.count).contains(tier) else { return nil }
            return "sport-\(slug).\(tier)"
        }
    }

    private static func normalized(_ raw: String) -> String {
        raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
    }

    private static let sports = Dictionary(uniqueKeysWithValues: catalog.map { (normalized($0.name), $0) })

    // Exact spellings only. Never slugify a free-form input or match part of its name.
    private static let aliases = [
        "strength training": "strength", "strength trainer": "strength",
        "stairs": "stair climber", "biking": "cycling", "indoor bike": "indoor cycle",
        "rower": "row machine", "spin": "spinning", "paddleboarding": "stand-up paddleboard",
        "underwater diving": "scuba diving", "alpine skiing": "skiing"
    ]

    // The bridge uses “Football” only for HKWorkoutActivityType.americanFootball.
    // The XML importer also preserves identifiers such as “CoreTraining” after stripping the prefix.
    private static let healthAliases = [
        "football": "american football", "americanfootball": "american football",
        "australianfootball": "australian football", "coretraining": "core training",
        "traditionalstrengthtraining": "strength", "functionalstrengthtraining": "strength",
        "highintensityintervaltraining": "hiit", "stairclimbing": "stair climber",
        "paddlesports": "paddling", "handcycling": "hand cycling",
        "wheelchairwalkpace": "wheelchair walk", "wheelchairrunpace": "wheelchair run",
        "underwaterdiving": "scuba diving", "downhillskiing": "skiing",
        "crosscountryskiing": "skiing", "jumprope": "jump rope", "tabletennis": "table tennis",
        "waterpolo": "water polo", "martialarts": "martial arts", "surfingsports": "surfing",
        "dance": "dancing", "cardiodance": "dancing", "socialdance": "dancing"
    ]

    static func lookup(_ label: String, source: String = "") -> Sport {
        let exact = normalized(label)
        if let sport = sports[exact] { return sport }
        let origin = normalized(source)
        if origin == "apple-health" || origin == "apple_health",
           let name = healthAliases[exact], let sport = sports[name] { return sport }
        return sports[aliases[exact] ?? "other"]!
    }

    /// The source and raw label never enter the stored value. Aura saves confirmed detections as manual.
    struct Session: Sendable {
        let sport: Sport
        let start: Date
        let timeZone: TimeZone?

        init?(sport: String, source: String, start: Date, timeZone: TimeZone? = nil) {
            let origin = normalized(source)
            guard !origin.hasSuffix("-noop"), origin != "detected" else { return nil }
            self.sport = lookup(sport, source: origin)
            self.start = start
            self.timeZone = timeZone
        }
    }

    struct Progress: Equatable, Sendable {
        let sport: Sport
        let activeDays: Int
        /// Earliest session on each threshold day, in chronological order.
        let crossed: [Date]
        var tier: Int { crossed.count }
        var key: String? { sport.key(tier: tier) }
        var automaticCueKey: String? { sport.isPrivate ? nil : key }
    }

    /// Count the civil date when each session starts. Local date components keep repeated DST hours
    /// and visits to the same calendar date in two time zones from counting twice.
    static func progress(_ sessions: [Session], calendar: Calendar) -> [Progress] {
        var days: [Sport: [DateComponents: Date]] = [:]
        for session in sessions {
            var local = calendar
            if let zone = session.timeZone { local.timeZone = zone }
            let day = local.dateComponents([.era, .year, .month, .day], from: session.start)
            let first = days[session.sport]?[day] ?? session.start
            days[session.sport, default: [:]][day] = min(first, session.start)
        }
        return catalog.compactMap { sport in
            guard let dates = days[sport] else { return nil }
            let starts = dates.values.sorted()
            let crossed = thresholds.compactMap { $0 <= starts.count ? starts[$0 - 1] : nil }
            return Progress(sport: sport, activeDays: starts.count, crossed: crossed)
        }
    }
}
