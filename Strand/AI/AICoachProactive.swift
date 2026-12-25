import Foundation
import Combine
import Security
import WhoopStore
import StrandAnalytics
import StrandImport
import StrandDesign

// Svea's brief, check-in, nudges and weekly review. Split out of AICoach.swift (no behaviour change).

extension AICoachEngine {
    // MARK: - Proactive coaching (#P10) + weekly review

    /// The instruction for an UNPROMPTED nudge, seeded by a detected signal. Milestone = a short, warm
    /// congratulation; setback = a short, kind "let's make this realistic" — never a scolding, since a
    /// skip is information, not laziness (the store's tone, held here too).
    static func proactiveNudgeInstruction(for signal: ProactiveSignal) -> String {
        switch signal.category {
        case .milestone:
            return """
            The user just hit a real milestone: \(signal.seed). Send ONE short, warm message — \
            congratulate them specifically on that in a sentence or two, then either ask one light \
            question or offer one small next step. Not over-the-top, no bullet lists, no lecture.
            """
        case .setback:
            return """
            The user has fallen behind: \(signal.seed). Send ONE short, kind message. A skip is \
            information, NEVER laziness — do not scold. Acknowledge it plainly, ask what's getting in the \
            way, and offer ONE concrete way to make the plan more realistic (smaller, less often, or a \
            different form). Keep it to a few sentences.
            """
        case .bodyConcern:
            return """
            The user's own biometrics show a real signal, unprompted: \(signal.seed). This is NOT a plan- \
            adherence issue — do not mention sessions, skips or the plan. Send ONE short, matter-of-fact \
            message: state the trend plainly, ask how they're feeling (illness, stress, poor sleep, and \
            hard training are all plausible causes and you cannot tell which from this alone), and suggest \
            easing off if it fits. No alarm, no diagnosis — you are not a doctor.
            """
        case .bodyPositive:
            return """
            The user's own biometrics show a real positive signal, unprompted: \(signal.seed). Send ONE \
            short, warm message noting it — this is not a plan milestone, so don't credit "sessions" or \
            "the plan," just the trend itself. Keep it light: a sentence or two, no bullet lists.
            """
        case .goalDeadline:
            return """
            A goal's target date is coming up, unprompted: \(signal.seed). Send ONE short message — name \
            the goal and how close the date is, then ask about the concrete next step (not "are you ready" \
            but something actionable, like what's planned before then). No success prediction, no \
            pressure, and do NOT imply the date is a hard deadline they must hit — it's their own target, \
            not a test.
            """
        }
    }

    /// The weekly-review instruction — a short coach's word on the week, not a report (#P10 13.2). Same
    /// two-branch tool/non-tool split as the brief/check-in.
    ///
    /// #P15 (16.2): explicitly directs `get_zone_minutes` when a prescribed Moderate/Hard session is in
    /// the week — the intent alone ("Moderate") says what was PLANNED, not what actually happened at the
    /// heart-rate level, and `propose_plan`'s own Zone-2 prescriptions on low-readiness days are exactly
    /// the kind of thing that quietly drifts. Without this the review can only ever comment on whether a
    /// session happened, never on whether it was trained at the right intensity — an oberflächlicher
    /// (superficial) read the catalog explicitly calls out.
    static func weeklyReviewInstruction(toolsActive: Bool) -> String {
        guard toolsActive else {
            return """
            It's the weekly review. Using the range and adherence data above, in a short paragraph or \
            two: what went well, where I was consistent, where it slipped (skip reasons are information, \
            never laziness), and ONE thing to adjust next week. Keep it short — a coach's weekly word.
            """
        }
        return """
        It's the weekly review. Call get_range_report and get_plan_adherence to see the week. If a \
        Moderate or Hard session was completed, or a low-readiness day called for Zone 2, also call \
        get_zone_minutes — don't assume the prescribed intensity was hit just because the session is \
        marked done. Then, in a short paragraph or two: what went well, where I was consistent, where it \
        slipped (read any skip reasons as information, never laziness), and ONE thing to adjust next \
        week — grounded in the trend across the week, not one day. No long analysis — a coach's weekly \
        word, not a report.
        """
    }

    /// Fire a proactive nudge at most once per logical day, only when the level allows AND the detector
    /// finds a real signal — either in the plan history (10.2/10.3/10.4), the raw biometrics (HRV/resting
    /// HR/recovery/sleep trend), or an upcoming goal deadline. Wired to Coach opening, alongside the brief
    /// — but signals are rare (a streak, a run of skips, a real multi-night trend, or a goal's own target
    /// date), so this stays quiet on ordinary days.
    @discardableResult
    func runProactiveNudgeIfNeeded() async -> Bool {
        guard CoachFeaturePrefs.isEnabled, proactiveLevel != .off, isConfigured, dataConsent,
              !SveaDataGrants.load().allowed.isEmpty, !sending else { return false }
        let today = Repository.logicalDayKey(Date())
        guard UserDefaults.standard.string(forKey: Self.lastProactiveDayKey) != today else { return false }
        guard let signal = ProactiveCoach.detect(proposals: CoachPlanStore.shared.proposals,
                                                  goals: CoachGoalStore.shared.goals,
                                                  days: repo.days,
                                                  level: proactiveLevel) else { return false }
        // A goal deadline gets its OWN once-per-band guard on top of the daily one — otherwise the same
        // goal would nudge every single day for up to two weeks straight.
        //
        // This has to come BEFORE the bell post. It used to sit after it, and since bailing out here
        // also leaves the daily stamp unset, the same goal-deadline signal was posted to the bell again
        // every single day of the band — exactly the repetition this guard exists to stop. The
        // notifier's own dedupe is per day, so it could not catch it either.
        //
        // The guard is keyed on the goal's TARGET DATE, not on the day it fired — see
        // `CoachGoalNudgeStamps`. Moving the date (which the review itself offers) re-arms it.
        if signal.category == .goalDeadline, let goalId = signal.goalId,
           let goal = CoachGoalStore.shared.goal(id: goalId) {
            let goalStampKey = CoachGoalNudgeStamps.deadlineKey(goalId: goalId, important: signal.important)
            guard !CoachGoalNudgeStamps.alreadyFired(goalStampKey, for: goal) else { return false }
        }
        // Post to the bell independent of whether the chat generation below succeeds — the structured
        // detection already happened locally, and a network failure shouldn't also hide it from the bell.
        CoachNotifier.postProactiveSignal(signal, level: proactiveLevel)
        let goodNews = signal.category == .milestone || signal.category == .bodyPositive
        let prefix = goodNews ? "Nice work" : "A quick nudge"
        let spoke = await runSeededTurnCancellable(
            instruction: Self.proactiveNudgeInstruction(for: signal),
            prefix: prefix, stampKey: Self.lastProactiveDayKey, origin: .nudge)
        // The daily stamp is only ever set on a genuine, non-empty reply (`generateSeededTurn`), so its
        // freshly matching `today` here IS the success signal — used to also mark the per-goal band,
        // without threading a second stamp key through the shared seeded-turn plumbing.
        if signal.category == .goalDeadline, let goalId = signal.goalId,
           let goal = CoachGoalStore.shared.goal(id: goalId),
           UserDefaults.standard.string(forKey: Self.lastProactiveDayKey) == today {
            CoachGoalNudgeStamps.stamp(CoachGoalNudgeStamps.deadlineKey(goalId: goalId,
                                                                        important: signal.important),
                                       for: goal)
        }
        return spoke
    }

    /// The instruction for a goal-expiry look-back. Deliberately not a verdict template: the coach is
    /// told to state what the data shows and ASK what the person wants to do next, because "you failed"
    /// is both unhelpful and often wrong — a missed date can mean illness, travel or a goal that was
    /// never realistic, and the app can't tell which.
    static func goalReviewInstruction(for goal: CoachGoal) -> String {
        """
        The user's goal "\(goal.title)" reached its target date and neither of you has closed it out. \
        Look back on it now, unprompted. Use the tools to check what actually happened over that period \
        rather than guessing. Say plainly whether it was reached, missed, or can't be judged from the \
        data — "can't be judged" is an honest answer and often the right one. Do NOT congratulate or \
        commiserate on a number you haven't verified. Close by asking what they want to do with it: \
        extend it, adjust the target, mark it done, or let it go. Keep it short.
        """
    }

    /// Offer a look-back on a goal whose target date has passed. Once per goal PER TARGET DATE — the
    /// review is a moment, not a recurring reminder, and repeating it would turn a missed target into
    /// nagging. But the review's own closing question offers to extend the date, and a stamp that
    /// never expired meant taking that offer bought permanent silence at the new deadline; keying on
    /// the target date makes a moved date a genuinely new moment. See `CoachGoalNudgeStamps`.
    @discardableResult
    func runGoalReviewIfNeeded() async -> Bool {
        guard CoachFeaturePrefs.isEnabled, proactiveLevel != .off, isConfigured, dataConsent,
              !SveaDataGrants.load().allowed.isEmpty, !sending else { return false }
        guard let goal = ProactiveCoach.expiredGoalNeedingReview(CoachGoalStore.shared.goals) else {
            return false
        }
        let stampKey = CoachGoalNudgeStamps.reviewKey(goalId: goal.id)
        guard !CoachGoalNudgeStamps.alreadyFired(stampKey, for: goal),
              let stampValue = CoachGoalNudgeStamps.stampValue(for: goal) else { return false }
        // TODO(notifications): also post a `.statusReminder` CoachNotifier item here — a passed goal
        // deadline is exactly the spec's "status message" bucket, just not built in this first pass.
        return await runSeededTurnCancellable(
            instruction: Self.goalReviewInstruction(for: goal),
            prefix: String(localized: "Your goal"), stampKey: stampKey,
            stampValue: stampValue, origin: .nudge)
    }

    /// Fire a weekly review at most once every 7 logical days, only at the `normal` level and only when
    /// there's plan activity to review (#P10 13.2).
    @discardableResult
    func runWeeklyReviewIfNeeded() async -> Bool {
        guard CoachFeaturePrefs.isEnabled, proactiveLevel == .normal, isConfigured, dataConsent,
              !SveaDataGrants.load().allowed.isEmpty, !sending else { return false }
        // `logicalDayKey`, matching what the generator STAMPS. This used to read `localDayKey` while the
        // stamp was written as a logical key, so a review that ran between midnight and 04:00 recorded
        // the previous day and the seven-day gate opened a day early.
        let today = Repository.logicalDayKey(Date())
        if let last = UserDefaults.standard.string(forKey: Self.lastWeeklyReviewDayKey) {
            guard let days = Self.dayKeyDistance(from: last, to: today) else {
                // An unparsable stamp used to fall THROUGH to sending — a corrupted value meant a review
                // on every open. Repair it and stay quiet this time; the next one lands on schedule.
                UserDefaults.standard.set(today, forKey: Self.lastWeeklyReviewDayKey)
                return false
            }
            if days < 7 { return false }
        }
        // Plan days are calendar days, so the activity window keeps using `localDayKey`.
        let recentCutoff = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
        let recentKey = Repository.localDayKey(recentCutoff)
        guard CoachPlanStore.shared.proposals.contains(where: {
            $0.status.isDecided && $0.day >= recentKey
        }) else { return false }
        // TODO(notifications): also post a `.statusReminder` CoachNotifier item here — same reasoning as
        // the goal-review TODO above, not built in this first pass.
        return await runSeededTurnCancellable(
            instruction: Self.weeklyReviewInstruction(toolsActive: toolCallingActive),
            prefix: String(localized: "Weekly review"),
            stampKey: Self.lastWeeklyReviewDayKey, origin: .weeklyReview)
    }

    /// Whole-day distance between two "yyyy-MM-dd" keys, or nil if either doesn't parse.
    static func dayKeyDistance(from: String, to: String) -> Int? {
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "yyyy-MM-dd"; df.timeZone = .current
        guard let a = df.date(from: from), let b = df.date(from: to) else { return nil }
        return Calendar.current.dateComponents([.day], from: a, to: b).day
    }

    /// Cancellable runner for the proactive/weekly generated turns — mirrors `runCheckInCancellable` so
    /// the composer's Stop button cancels them too. Stamps its day key (via the generator) only on a
    /// non-empty success, and reports whether the coach actually said something.
    ///
    /// Waits out an auto-turn that is already running rather than overwriting `sendTask`: the opening
    /// chain and a notification tap can arrive at the same moment, and whoever lost that race used to
    /// leave `sendTask` pointing at the wrong task — with the composer's Stop button attached to it.
    @discardableResult
    private func runSeededTurnCancellable(instruction: String, prefix: String, stampKey: String,
                                          stampValue: String? = nil,
                                          origin: ChatMessage.Origin) async -> Bool {
        while let inFlight = sendTask {
            await inFlight.value
            // The task is finished, but its own runner may not have cleared `sendTask` yet. Awaiting a
            // finished task does not suspend, so without this the loop spins on the main actor and that
            // runner never gets to run: a second auto-turn arriving at the end of the first froze the app.
            // Ported from DX23876 899c4e563.
            if sendTask == inFlight { sendTask = nil }
        }
        guard !sending else { return false }
        // Same shape as `runBriefCancellable`: `sendTask` holds the real work so Stop can cancel it, and
        // the "did it speak?" answer comes back through `lastAutoTurnSpoke`.
        lastAutoTurnSpoke = false
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            self.lastAutoTurnSpoke = await self.generateSeededTurn(
                instruction: instruction, prefix: prefix, stampKey: stampKey,
                stampValue: stampValue, origin: origin)
        }
        sendTask = task
        await task.value
        if sendTask == task { sendTask = nil }
        return lastAutoTurnSpoke
    }

    /// Shared generation for an unprompted, seeded coach turn (proactive nudge / weekly review): the same
    /// history-carrying wire `generateCheckIn` builds, with the seed instruction as the trailing turn.
    /// Stamps `stampKey` only on a genuine, non-empty reply — with today's logical day by default, or
    /// with `stampValue` when the guard is about something other than "did this fire today" (the goal
    /// review stamps the goal's TARGET DATE, so moving that date re-arms it — see
    /// `CoachGoalNudgeStamps`). Returns whether anything was actually said, so the opening chain can
    /// stop after the first turn that speaks.
    @discardableResult
    private func generateSeededTurn(instruction: String, prefix: String, stampKey: String,
                                    stampValue: String? = nil,
                                    origin: ChatMessage.Origin) async -> Bool {
        var spoke = false
        guard isConfigured, dataConsent, !SveaDataGrants.load().allowed.isEmpty, !sending else { return spoke }
        guard let key = resolvedKey else { return spoke }
        clearError()
        memoryWrites = []
        sending = true
        defer { sending = false }

        await ensureOpenRouterCapabilities()

        let context = toolCallingActive ? toolModeContext : await buildFullContext()
        let relevant = memoryContextAllowed ? CoachMemory.shared.relevantBlock(for: instruction, limit: 8) : ""
        let preamble = [context, relevant]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
        let trailer = preamble.isEmpty ? instruction : preamble + "\n\n---\n\n" + instruction
        let history = Self.wirePairs(from: windowedMessages(), context: "")
        let wire = Self.appendTrailingUserTurn(history, content: trailer)
        do {
            let reply = try await callProvider(key: key, messages: wire)
            let clean = reply.ending == .empty ? "" : CoachFollowUps.split(reply.text).body
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                appendMessage(ChatMessage(role: .assistant, text: prefix + "\n\n" + clean,
                                          toolsUsed: reply.toolsUsed, origin: origin,
                                          memoryWrites: takeMemoryWrites()))
                UserDefaults.standard.set(stampValue ?? Repository.logicalDayKey(Date()), forKey: stampKey)
                spoke = true
            }
        } catch let e as AICoachError {
            setError(e)
        } catch {
            if !Self.isCancellation(error) {
                setError(error)
            }
        }
        return spoke
    }

    /// Pure: append a trailing user turn to already-wired history, keeping roles ALTERNATING. The
    /// Anthropic client maps wire pairs 1:1 with no coalescing, so two consecutive user turns would be a
    /// 400 — if the history already ends on a user turn (an errored send that left no reply), the new
    /// content folds into it rather than emitting a second user turn. Split out so it's unit-testable.
    nonisolated static func appendTrailingUserTurn(
        _ history: [(role: ChatMessage.Role, content: String)], content: String
    ) -> [(role: ChatMessage.Role, content: String)] {
        var wire = history
        if let last = wire.last, last.role == .user {
            wire[wire.count - 1] = (.user, last.content + "\n\n---\n\n" + content)
        } else {
            wire.append((.user, content))
        }
        return wire
    }
}
