import Foundation

extension AuraSportMedals {
    /// Stored inside the existing, backed-up trophy record. Free text and private sport names never enter it.
    struct Ledger: Codable, Equatable, Sendable {
        private var awards: [String: Date] = [:]
        private var seen: [String] = []
        private var evaluatedDay: Date?
        var fallbackZone: String?

        private static func id(_ sport: Sport, _ tier: Int) -> String {
            if sport.isPrivate { return (sport.slug == "other" ? "p1." : "p2.") + String(tier) }
            return sport.key(tier: tier)!
        }

        /// One silent backfill. Later corrections can lower live counts without removing a medal.
        mutating func record(_ live: [Progress], now: Date, calendar: Calendar) {
            let recent = evaluatedDay.flatMap { calendar.date(byAdding: .day, value: -1, to: $0) }
            for item in live {
                for (i, date) in item.crossed.enumerated() {
                    let id = Self.id(item.sport, i + 1)
                    if let earned = awards[id] {
                        awards[id] = min(date, earned)
                    } else {
                        awards[id] = date
                        if !item.sport.isPrivate, date < (recent ?? .distantFuture) { seen.append(id) }
                    }
                }
            }
            seen.sort()
            evaluatedDay = calendar.startOfDay(for: now)
        }

        func owned(_ live: [Progress]) -> [Progress] {
            let counts = Dictionary(uniqueKeysWithValues: live.map { ($0.sport, $0.activeDays) })
            return catalog.compactMap { sport in
                let dates = (1...thresholds.count).compactMap { awards[Self.id(sport, $0)] }
                guard !dates.isEmpty else { return nil }
                return Progress(sport: sport, activeDays: counts[sport] ?? 0, crossed: dates)
            }
        }

        /// Every medal not shown yet, each at the tier it holds now.
        func pending(_ progress: [Progress]) -> [Progress] {
            progress.filter { item in
                guard let key = item.automaticCueKey else { return false }
                return !seen.contains(key)
            }
        }

        mutating func acknowledge(_ keys: [String]) {
            seen.append(contentsOf: keys.filter { awards[$0] != nil && $0.hasPrefix("sport-") && !seen.contains($0) })
            seen.sort()
        }

        static func merge(_ phone: Self?, _ backup: Self?) -> Self? {
            guard var result = phone, let backup else { return phone ?? backup }
            result.awards.merge(backup.awards, uniquingKeysWith: min)
            result.seen = Set(result.seen + backup.seen).sorted()
            result.evaluatedDay = [result.evaluatedDay, backup.evaluatedDay].compactMap { $0 }.max()
            result.fallbackZone = result.fallbackZone ?? backup.fallbackZone
            return result
        }
    }
}
