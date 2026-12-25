import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - A slow drift under a good Recovery
//
// The words and the bookkeeping for `SlowDrift`: read on Today's load, never in a body. The line sits in the slot
// under the Recovery score that says why it is empty on a morning without one, so it adds no card.

@MainActor
enum NoopRecoveryDrift {
    /// The drift episode (`SlowDrift.Episode`) and the line shown on its morning. No view reads them.
    static let episodeKey = "noop.recovery-drift.episode.v1"
    static let lineKey = "noop.recovery-drift.line.v1"

    /// Today's line, or nil. `today` is the present cycle's day key; `charge` its Recovery.
    static func line(repo: Repository, today: String, charge: Double?, now: Date = Date()) async -> String? {
        let days = repo.days.suffix(SlowDrift.recentDays + SlowDrift.baselineDays + 7).map { d in
            SlowDrift.Day(day: d.day, restingPulse: d.restingHr.map(Double.init), hrv: d.avgHrv, breathing: d.respRateBpm,
                          skinTemp: d.skinTempDevC.flatMap { VitalBands.isAbsoluteSkinTemp($0) ? nil : $0 },
                          sleepMin: d.totalSleepMin)
        }
        let moves = SlowDrift.detect(days: Array(days), today: today)
        let explained = moves == nil ? false : await explained(repo: repo, today: today)
        let store = UserDefaults.bookkeeping(moving: [episodeKey, lineKey])
        let kept = store.data(forKey: episodeKey).flatMap { try? JSONDecoder().decode(SlowDrift.Episode.self, from: $0) }
        let decision = SlowDrift.decide(fires: moves != nil, charge: charge, explained: explained, today: today, episode: kept)
        if decision.episode != kept, let episode = decision.episode, let data = try? JSONEncoder().encode(episode) {
            store.setIfChanged(data, forKey: episodeKey)
        }
        guard decision.show else { return nil }
        if kept?.shownOn != today, let moves {
            let text = words(moves)
            store.setIfChanged(text, forKey: lineKey)
            return text
        }
        return store.string(forKey: lineKey)
    }

    /// Something already explains a drift: a trip, a logged illness or trip in the last 7 days, the illness heads-up.
    private static func explained(repo: Repository, today: String) async -> Bool {
        if NoopJetLagModel.shared.tripDay != nil { return true }
        if let level = AppModel.shared?.illnessSignal?.level, level != .quiet { return true }
        guard let from = CorrelationEngine.shiftDay(today, by: -(SlowDrift.recentDays - 1)) else { return false }
        let trip = Set(PersonalInsightsStore.tripDays(JetLagTrips.load()))
        if (0..<SlowDrift.recentDays).contains(where: { CorrelationEngine.shiftDay(today, by: -$0).map(trip.contains) == true }) {
            return true
        }
        let marks = PersonalInsightsStore.sickItems.union([PersonalInsightsStore.travelItem])
        if await repo.logEntries(from: from, to: today).contains(where: { $0.answer != false && marks.contains($0.item) }) { return true }
        return await repo.journalEntries(days: SlowDrift.recentDays).contains { e in
            e.answeredYes && e.day >= from && LogCatalog.item(forQuestion: e.question).map { marks.contains($0.id) } == true
        }
    }

    /// "Recovery looks fine today, but over the last 7 days your resting pulse is up 4 bpm and your HRV is down 12%.
    /// Fatigue may be building." The two clearest moves.
    static func words(_ moves: [SlowDrift.Move]) -> String {
        let parts = moves.prefix(2).map(phrase)
        return String(localized: "Recovery looks fine today, but over the last 7 days \(parts.formatted(.list(type: .and))). Fatigue may be building.")
    }

    private static func phrase(_ m: SlowDrift.Move) -> String {
        switch m.signal {
        case .restingPulse:
            return String(localized: "your resting pulse is up \(Int(abs(m.change).rounded())) bpm")
        case .hrv:
            return String(localized: "your HRV is down \(Int((abs(m.fraction) * 100).rounded()))%")
        case .breathing:
            return String(localized: "your breathing rate is up \(abs(m.change).formatted(.number.precision(.fractionLength(1)))) a minute")
        case .skinTemp:
            return String(localized: "your skin temperature is running warmer")
        case .sleep:
            return String(localized: "your sleep is \(NoopDurationText.short(minutes: Int(abs(m.change).rounded()))) shorter")
        }
    }
}
