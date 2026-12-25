//  AICoachUpstreamPorts.swift
//  NOOP · Noop Aura
//
//  Capabilities ported from ryanbr/noop v11.7 (45ee2fb76) onto Noop Aura's coach engine.
//
//  WHY THIS FILE EXISTS. Upstream's engine and this fork's engine diverged: upstream keeps ONE flat
//  `messages` transcript persisted to SQLite, while this fork keeps many `CoachConversation`s persisted
//  to a file via `CoachTranscriptStore`. Several upstream features are genuinely new and worth having,
//  but a straight copy would have fought that difference — its transcript loader reads a table this
//  fork does not write, and its "clear" empties a list this fork does not own.
//
//  So each port below keeps upstream's INTENT and re-expresses it in this engine's architecture. Where
//  a port is an adaptation rather than a copy, the comment says so and says why. Everything here is
//  additive: no existing Aura behaviour changes, and every default preserves the current reading.
//
//  Upstream is PolyForm Noncommercial 1.0.0, the same licence this repository carries; attribution to
//  ryanbr/noop is retained here and in ATTRIBUTION.md.

import Foundation
import StrandAnalytics

extension AICoachEngine {

    // MARK: - Suggestion chips

    /// Contextual chips for the composer, derived from the wearer's own bands — no network, no model
    /// call, and nothing that is not already on device.
    var suggestions: [String] {
        // A page note's own questions, until the first one is asked.
        if !followUps.isEmpty { return followUps }
        return CoachSuggestions.suggestions(for: repo.days.last, recent: repo.days)
    }

    /// Generic conversational follow-ups offered after an assistant reply, so the wearer can dig deeper
    /// without typing. Deliberately NOT data-derived: these say nothing about the person's readings, so
    /// they are safe to show before any data has loaded.
    static let followUpSuggestions: [String] = [
        "Tell me more about that",
        "What should I do next?",
        "How does today compare to this week?",
        "Give me a specific action plan",
    ]

    // MARK: - Daily conversation retirement

    /// The local-calendar day index for `date`, counted from the Unix epoch.
    ///
    /// Local, not UTC: a conversation should retire when the wearer's own day turns over, not when
    /// Greenwich's does. `nonisolated` and calendar-injectable so the rule is unit-testable with no
    /// engine, no store and no clock of its own.
    nonisolated static func localEpochDay(_ date: Date = Date(), calendar: Calendar = .current) -> Int {
        let start = calendar.startOfDay(for: date)
        let epoch = Date(timeIntervalSince1970: 0)
        return calendar.dateComponents([.day], from: epoch, to: start).day ?? 0
    }

    /// Whether a conversation last written on `lastEpochDay` belongs to a day that has since turned over.
    ///
    /// A nil `lastEpochDay` is NOT stale by design: nothing has been said yet, and a conversation with no
    /// turns in it cannot be out of date.
    nonisolated static func isStaleConversation(lastEpochDay: Int?, todayEpochDay: Int) -> Bool {
        guard let lastEpochDay else { return false }
        return todayEpochDay > lastEpochDay
    }

    /// Retire the visible conversation if its last turn was on an earlier local day (#2087).
    ///
    /// ADAPTED, not copied. Upstream restores a flat transcript out of SQLite here and declines to
    /// restore a stale one; this fork has already restored its conversations from `CoachTranscriptStore`
    /// by the time any screen appears, so there is nothing left to load. What upstream was really buying
    /// with that code is the part this fork lacked: yesterday's chat should not silently continue into
    /// today. So this retires by starting a NEW conversation rather than by withholding a load.
    ///
    /// Nothing is deleted: the old conversation stays in the list, titled and searchable like any other.
    /// Safe to call on every appear — it is a no-op on the same day, and on an empty conversation.
    func retireConversationIfFromAnEarlierDay() {
        guard let active = activeConversation,
              let last = active.messages.last else { return }
        let lastDay = Self.localEpochDay(last.date)
        guard Self.isStaleConversation(lastEpochDay: lastDay,
                                       todayEpochDay: Self.localEpochDay()) else { return }
        newConversation()
    }

    /// The first look at Svea each day opens a fresh chat. Once a day, not on every appear: someone who goes
    /// back to yesterday's chat from the list stays in it until tomorrow.
    func openTodaysChatIfNewDay(defaults: UserDefaults = .standard) {
        guard !sending else { return }
        let today = Self.localEpochDay()
        guard defaults.object(forKey: Self.dailyChatDayKey) as? Int != today else { return }
        defaults.set(today, forKey: Self.dailyChatDayKey)
        retireConversationIfFromAnEarlierDay()
    }

    private static let dailyChatDayKey = "coach.dailyChat.lastDay"

    // MARK: - Scheduled daily brief

    /// The heading a generated brief is filed under, so the brief reads as a brief and not as the coach
    /// spontaneously talking.
    static let briefHeading = "Today's brief"
}
