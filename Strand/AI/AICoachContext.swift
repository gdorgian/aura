import Foundation
import Combine
import Security
import WhoopStore
import StrandAnalytics
import StrandImport
import StrandDesign

// What Svea is told about the wearer: readiness, charge, plan and the context builder. Split out of AICoach.swift (no behaviour change).

extension AICoachEngine {
    /// The broad context used by deliberate app-driven prompts (for example a daily brief). Unlike the
    /// question-specific non-tool context below, it includes every *granted* purpose, but never silently
    /// crosses a granular data-access boundary.
    func buildFullContext() async -> String {
        await buildSveaGrantedContext(SveaDataGrants.load()).text
    }

    /// Context for a provider without a tool protocol. A small local planner selects only the sections
    /// the current question is likely to need, then this method applies the non-negotiable purpose grants.
    /// It is intentionally deterministic: a model can never decide to see a category the user disabled.
    struct PreparedNonToolContext {
        let text: String
        let categories: [ChatMessage.LocalContextCategory]
    }

    func buildNonToolContext(for _: String) async -> PreparedNonToolContext {
        await buildSveaGrantedContext(SveaDataGrants.load())
    }

    /// What a question usually needs, sent with it so most answers take no tool call: the recent record of
    /// each shared category, today's readiness, every chart's figures and Svea's own notes on the pages. Grant by
    /// grant, as the non-tool path. Journal, sensitive logs and labs stay behind their tools.
    func questionSnapshot() async -> String {
        let granted = SveaDataGrants.load().allowed.subtracting([.journal, .tender, .labs])
        guard dataConsent, !granted.isEmpty else { return "" }
        let shared = SveaDataGrants(allowed: granted)
        var blocks = ["SNAPSHOT: what this phone holds about them now. Answer from it when it has what you need."]
        blocks.append(await buildSveaGrantedContext(shared).text)
        if shared.allows(.vitals) { blocks.append(readinessBlock()) }
        let charts = SveaDataGrant.allCases.filter(shared.allows).flatMap { chartsDigest[$0] ?? [] }
        if !charts.isEmpty {
            blocks.append("EVERY CHART IN THE APP (latest; usual range and average over 30 days; 90-day average; "
                + "7-day average against the 30 days):\n" + charts.joined(separator: "\n"))
        }
        let profile = await profileBlock(grants: SveaDataGrants.load())
        if !profile.isEmpty { blocks.append(profile) }
        let advice = adviceCheckBlock(grants: SveaDataGrants.load())
        if !advice.isEmpty { blocks.append(advice) }
        // Summaries only, never raw logs, so a finding needs just the grants its habit and outcome use.
        let patterns = PersonalInsightsStore.allowed(
            await repo.personalInsights().findings, grants: Set(SveaDataGrants.load().allowed.map(\.rawValue)))
        if !patterns.isEmpty {
            blocks.append("THEIR PERSONAL PATTERNS (computed on this phone from their own days, strongest first; "
                + "use one when it explains the question, give its day counts, never call it a cause):\n"
                + patterns.prefix(5).map { "• " + $0.sentence() }.joined(separator: "\n"))
        }
        let notes = SveaPageNotes.shared.notes.values
            .filter { shared.allows($0.page == "sleep" ? .sleep : .vitals) }
            .sorted { $0.page < $1.page }
            .map { "\($0.page.capitalized), \($0.writtenAt.formatted(date: .omitted, time: .shortened)): \($0.title). \($0.text)" }
        if !notes.isEmpty {
            blocks.append("YOUR NOTES ON THEIR PAGES (they may have read these; stay consistent with them):\n"
                + notes.joined(separator: "\n"))
        }
        return blocks.joined(separator: "\n\n")
    }

    /// Assemble each HTML grant independently. No helper that mixes sleep, activity, vitals, profile,
    /// journal and Lab Book is used here; each block is constructed/read only after its own typed grant.
    private func buildSveaGrantedContext(_ grants: SveaDataGrants) async -> PreparedNonToolContext {
        guard dataConsent else {
            return PreparedNonToolContext(text: noConsentNote, categories: [])
        }
        guard !grants.allowed.isEmpty else {
            return PreparedNonToolContext(
                text: "NOTE: The user has not shared any health-data category. Do not infer personal metrics.",
                categories: []
            )
        }

        var blocks = [clockLine()]
        var categories: [ChatMessage.LocalContextCategory] = []
        if grants.allows(.sleep) {
            blocks.append(await sleepDetailTool(nights: 14, includeVitals: false))
            categories.append(.biometricSnapshot)
        }
        if grants.allows(.effort) {
            blocks.append(await recentWorkoutsBlock())
            categories.append(.recentWorkouts)
        }
        if grants.allows(.vitals) {
            blocks.append(sveaVitalsBlock())
            if let stress = await stressIndexLine() { blocks.append(stress) }
            if let heart = await fitbitHeartLine() { blocks.append(heart) }
            categories.append(.biometricSnapshot)
        }
        if grants.allows(.journal) {
            blocks.append(await myLogsTool(kind: "journal", days: 14))
            categories.append(.personalPatterns)
        }
        if grants.allows(.tender) {
            blocks.append(await myLogsTool(kind: "journal", days: 14, onlySensitive: true))
            categories.append(.personalPatterns)
        }
        if grants.allows(.ages) {
            blocks.append(await sveaAgesBlock())
            // The running Get younger plan, so every answer can coach to it.
            let plan = SveaAgesPlan.block()
            if !plan.isEmpty { blocks.append(plan) }
            categories.append(.longTermHistory)
        }
        if grants.allows(.labs) {
            blocks.append(await myLogsTool(kind: "lab", days: 90))
            categories.append(.personalPatterns)
        }
        // Any path that QUOTES a recovery number must carry the caveat that qualifies it. The tool path
        // appends this already (`runCoachTool`); the non-tool context lost it when this assembly moved to
        // the seven-category grants, which let the coach state a Charge figure on this path with no
        // "calibrating" warning attached — the number without the thing that says how much to trust it.
        // Gated on `.vitals`, the grant that puts the recovery number here in the first place.
        if grants.allows(.vitals), let confidence = await chargeConfidenceBlock() {
            blocks.append(confidence)
        }
        return PreparedNonToolContext(text: blocks.joined(separator: "\n\n"),
                                      categories: Array(Set(categories)))
    }

    /// Today's heart rate from a Fitbit, or nil without one.
    func fitbitHeartLine() async -> String? {
        let from = Int(NoopCycleDay.dayStart(for: Date()).timeIntervalSince1970)
        let samples = await repo.fitbitHrSamples(from: from, to: Int(Date().timeIntervalSince1970))
        return Self.fitbitHeartSummary(bpm: samples.map(\.bpm))
    }

    /// The middle of the day and its usual range, never the peak: one reading a minute is too coarse for a peak or for
    /// time in zones. Nil under half an hour of readings.
    nonisolated static func fitbitHeartSummary(bpm: [Int]) -> String? {
        guard bpm.count >= 30 else { return nil }
        let s = bpm.sorted()
        func at(_ q: Double) -> Int { s[Int((Double(s.count - 1) * q).rounded())] }
        return "FITBIT HEART RATE today: typically \(at(0.5)) bpm, usually \(at(0.1)) to \(at(0.9)) "
            + "(about one reading a minute, \(s.count) so far). Too coarse for a peak, a maximum heart rate or time in "
            + "zones: never state or estimate those from it."
    }

    private func sveaVitalsBlock() -> String {
        let recent = Array(repo.days.suffix(14))
        guard !recent.isEmpty else { return "VITALS: no recorded data yet." }
        var lines = ["VITALS (last 14 recorded days; no sleep, workout, journal, age or lab data):"]
        if let latest = recent.last {
            let hrv = latest.avgHrv.map { "\(Int($0.rounded())) ms" } ?? "—"
            let rhr = latest.restingHr.map(String.init) ?? "—"
            let spo2 = latest.spo2Pct.map { String(format: "%.0f%%", $0) } ?? "—"
            let respiration = latest.respRateBpm.map { String(format: "%.1f/min", $0) } ?? "—"
            let temperature = latest.skinTempDevC.map { String(format: "%+.1f°C", $0) } ?? "—"
            lines.append("Latest (\(latest.day)): HRV \(hrv), resting pulse \(rhr) bpm, "
                         + "SpO2 \(spo2), respiration \(respiration), "
                         + "skin-temperature deviation \(temperature).")
        }
        lines.append("14-day averages: HRV \(avgInt(recent.compactMap { $0.avgHrv })) ms, "
                     + "resting pulse \(avgInt(recent.compactMap { $0.restingHr.map(Double.init) })) bpm, "
                     + "SpO2 \(avgInt(recent.compactMap { $0.spo2Pct }))%, "
                     + "respiration \(avgOne(recent.compactMap { $0.respRateBpm }))/min, "
                     + "skin-temperature deviation \(avgOne(recent.compactMap { $0.skinTempDevC }))°C.")
        return lines.joined(separator: "\n")
    }

    func sveaAgesBlock() async -> String {
        async let body = repo.exploreSeries(key: "body_age", source: Repository.whoopSource, days: 365)
        async let fitness = repo.exploreSeries(key: "fitness_age", source: Repository.whoopSource, days: 365)
        async let vitality = repo.exploreSeries(key: "vitality", source: Repository.whoopSource, days: 365)
        let (bodyRows, fitnessRows, vitalityRows) = await (body, fitness, vitality)
        let latestBody = bodyRows.last
        let latestFitness = fitnessRows.last
        let latestVitality = vitalityRows.last
        var parts: [String] = []
        if let value = latestBody?.value { parts.append(String(format: "body age %.1f years", value)) }
        if let value = latestFitness?.value { parts.append(String(format: "fitness age %.1f years", value)) }
        if let value = latestVitality?.value { parts.append(String(format: "vitality %.0f/100", value)) }
        return parts.isEmpty
            ? "AGES: no body-age or fitness-age estimate is available yet."
            : "AGES (latest local estimates; not diagnoses): " + parts.joined(separator: ", ") + "."
    }

    // MARK: - Readiness / Charge drivers / clock

    /// The on-device Readiness verdict (`ReadinessEngine`) — the SAME algorithm Today's synthesis card
    /// reads, so the coach's push/maintain/rest call can never contradict what the user sees on Today.
    /// Includes ACWR (Gabbett) and Foster training monotony when there's enough strain history, plus a
    /// plain-English read of the contributing signals. When an active illness signal is present, appends
    /// a SAFETY note instructing the model not to suggest escalating training load — read fresh on every
    /// request rather than relying on the model to remember a static system-prompt rule.
    func readinessBlock() -> String {
        let readiness = ReadinessEngine.evaluate(days: repo.days, today: Repository.logicalDayKey(Date()))
        var lines = ["READINESS (\(readiness.level.rawValue)): \(readiness.headline)", readiness.summary]
        if let acwr = readiness.acwr {
            lines.append(String(format: "Acute:chronic workload ratio: %.2f", acwr))
        }
        if let monotony = readiness.monotony {
            lines.append(String(format: "Training monotony: %.2f", monotony))
        }
        if !readiness.signals.isEmpty {
            lines.append("Signals:")
            for s in readiness.signals { lines.append("  \(s.label): \(s.detail)") }
        }
        if let illness = illnessSignalProvider?(), illness.level != .quiet {
            lines.append("")
            lines.append("HEALTH SIGNAL: \(illness.copy)")
            lines.append("SAFETY: do not suggest increasing training load or intensity while this signal "
                         + "is present; favor rest, recovery, and seeing a professional if warranted.")
        }
        // Cycle phase, ONLY when the user opted in AND the engine actually detected one (never
        // `.learning`/`.unknown`) — the same gate + skin-temp/RHR/HRV z-scored inputs
        // `AppModel.computeCyclePhase()` uses for the Health hub's cards, so the two can't disagree.
        // Costs nothing for a user without cycle data: the UserDefaults check short-circuits first.
        // Cycle data is sensitive: Svea reads it only with the Sensitive logs grant (21 Dec 2026).
        if Self.sharesCycle(trackingOn: UserDefaults.standard.bool(forKey: AppModel.cycleAwarenessKey),
                            grants: SveaDataGrants.load()) {
            let (nights, baselineUsable) = Self.cyclePhaseNights(days: repo.days)
            let phase = CyclePhaseEngine.classify(nights, baselineUsable: baselineUsable)
            if phase.phase != .learning, phase.phase != .unknown {
                lines.append("")
                lines.append("Cycle phase (\(phase.confidence.rawValue) confidence): \(phase.note)")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Whether Svea may read anything about the cycle: tracking is on and the wearer shares sensitive logs.
    nonisolated static func sharesCycle(trackingOn: Bool, grants: SveaDataGrants) -> Bool {
        trackingOn && grants.allows(.tender)
    }

    /// Pure: builds `CyclePhaseEngine.Night` rows (+ whether the skin-temp baseline is usable) from
    /// daily history, exactly as `AppModel.computeCyclePhase()` does — nightly skin-temp deviation / RHR
    /// / HRV z-scored against their own folded baselines. Duplicated rather than shared (`AICoachEngine`
    /// has no `AppModel` reference) so `readinessBlock()`'s cycle-phase line can never disagree with the
    /// Health hub's skin-temp cards.
    static func cyclePhaseNights(days: [DailyMetric]) -> (nights: [CyclePhaseEngine.Night], baselineUsable: Bool) {
        guard let tempCfg = Baselines.metricCfg["skin_temp"],
              let rhrCfg = Baselines.metricCfg["resting_hr"],
              let hrvCfg = Baselines.metricCfg["hrv"] else { return ([], false) }
        let sorted = days.sorted { $0.day < $1.day }
        let skinState = Baselines.foldHistory(sorted.map { $0.skinTempDevC }, cfg: tempCfg)
        let rhrState = Baselines.foldHistory(sorted.map { $0.restingHr.map(Double.init) }, cfg: rhrCfg)
        let hrvState = Baselines.foldHistory(sorted.map { $0.avgHrv }, cfg: hrvCfg)
        let nights: [CyclePhaseEngine.Night] = sorted.map { d in
            let tempZ = d.skinTempDevC.map {
                skinState.usable ? Baselines.deviation($0, state: skinState).z : $0 / 0.3
            }
            let rhrZ = rhrState.usable ? d.restingHr.map { Baselines.deviation(Double($0), state: rhrState).z } : nil
            let hrvZ = hrvState.usable ? d.avgHrv.map { Baselines.deviation($0, state: hrvState).z } : nil
            return CyclePhaseEngine.Night(day: d.day, tempZ: tempZ, rhrZ: rhrZ, hrvZ: hrvZ)
        }
        return (nights, skinState.usable)
    }

    /// The rest-quality term the Charge score was actually computed with: the Rest COMPOSITE ÷ 100,
    /// falling back to raw efficiency. Verbatim the derivation `IntelligenceEngine.recomputeRecovery` and
    /// `recomputeChargeDrivers` use, which is what wrote the stored number — so the coach's breakdown and
    /// the Today sheet's cannot describe different terms.
    ///
    /// This term used to be passed as `nil` here, on the documented assumption that it needed the app's
    /// merged/carried sleep-performance resolution and was therefore out of reach without an `AppModel`.
    /// It isn't: `Rest.composite(daily:)` is pure and row-local. Passing nil silently DROPPED the rest
    /// row from the coach's breakdown, so the coach explained a Charge the Today screen explained
    /// differently — the one thing the "never contradict Today" rule exists to prevent.
    nonisolated static func restQualityTerm(_ daily: DailyMetric) -> Double? {
        AnalyticsEngine.Rest.shownComposite(daily: daily).map { $0 / 100.0 } ?? daily.efficiency
    }

    /// The row the breakdown describes, mirroring `TodayView.chargeBreakdownRow`: today's own row once
    /// it's scored, otherwise the most recent row that HAS a Charge score. Without the carry, the coach
    /// would answer "not enough data yet" on a rollover morning while the Today ring still displays the
    /// carried night's number — a second way for the two to disagree.
    static func chargeBreakdownRow(days: [DailyMetric], todayKey: String) -> DailyMetric? {
        let today = days.last { $0.day == todayKey }
        if let today, today.recovery != nil { return today }
        return days.last { $0.recovery != nil } ?? today ?? days.last
    }

    /// The terms of `row`'s Charge and the score they give, against the baselines `days` fold to; nil while the HRV
    /// baseline is still learning. The coach and the Recovery page both read it.
    nonisolated static func chargeBreakdown(of row: DailyMetric, hrv: Double, rhr: Int, days: [DailyMetric]) -> (score: Double?, drivers: [ChargeDriver])? {
        let hrvBase = Baselines.foldHistory(days.map(\.avgHrv), cfg: Baselines.hrvCfg)
        guard hrvBase.usable else { return nil }
        let rhrBase = Baselines.foldHistory(days.map { $0.restingHr.map(Double.init) },
                                            cfg: Baselines.restingHRCfg)
        let respBase = Baselines.foldHistory(days.map(\.respRateBpm), cfg: Baselines.respCfg)
        let rhrUsable = rhrBase.usable ? rhrBase : nil, respUsable = respBase.usable ? respBase : nil
        let sleepPerf = restQualityTerm(row)
        return (RecoveryScorer.recovery(hrv: hrv, rhr: Double(rhr), resp: row.respRateBpm, hrvBaseline: hrvBase,
                                        rhrBaseline: rhrUsable, respBaseline: respUsable, sleepPerf: sleepPerf, skinTempDev: row.skinTempDevC),
                RecoveryScorer.chargeDrivers(hrv: hrv, rhr: Double(rhr), resp: row.respRateBpm, hrvBaseline: hrvBase,
                                             rhrBaseline: rhrUsable, respBaseline: respUsable, sleepPerf: sleepPerf, skinTempDev: row.skinTempDevC))
    }

    /// The ordered "why is my Charge what it is" breakdown (`ChargeDrivers`), computed from the SAME
    /// per-term inputs `RecoveryScorer.recovery` uses, so the coach explains the REAL contributing terms
    /// instead of inventing a plausible-sounding story. A term whose input is missing produces no row,
    /// never a fabricated one. The rest-quality (sleep performance) term IS threaded through now, via
    /// `restQualityTerm` — see there for why the earlier "out of scope" note was wrong and what it cost.
    func chargeDriversBlock() -> String {
        let days = repo.days
        let todayKey = Repository.logicalDayKey(Date())
        guard let today = Self.chargeBreakdownRow(days: days, todayKey: todayKey),
              let hrv = today.avgHrv, let rhr = today.restingHr else {
            return "Not enough data yet to break down today's Charge."
        }
        guard let drivers = Self.chargeBreakdown(of: today, hrv: hrv, rhr: rhr, days: days)?.drivers else {
            return "Still calibrating the HRV baseline — no Charge breakdown yet."
        }
        guard !drivers.isEmpty else { return "No Charge breakdown available yet." }
        var lines = ["WHY TODAY'S CHARGE IS WHAT IT IS (signed points, biggest mover first):"]
        for d in drivers {
            let sign = d.deltaPoints >= 0 ? "+" : ""
            let vsBaseline = d.baselineText.isEmpty ? "" : " vs \(d.baselineText)"
            lines.append("  \(d.label): \(sign)\(d.deltaPoints) pts — \(d.valueText)\(vsBaseline) — \(d.verdict)")
        }
        return lines.joined(separator: "\n")
    }

    /// How much last night's window can be trusted (`SleepWindowSettledness`), for the brief gate and
    /// the caveat line. `.settled` whenever there is no night to judge — an absent night is not a
    /// doubtful one, and withholding the brief from someone who simply hasn't worn the strap would be
    /// its own failure.
    func lastNightSettledness() async -> SleepWindowSettledness.Verdict {
        guard let night = repo.sleeps.max(by: { $0.endTs < $1.endTs }) else { return .settled }
        return SleepWindowSettledness.verdict(
            sessionEndTs: night.endTs,
            lastHrSampleTs: await repo.latestHRSampleTs(),
            nowTs: Int(Date().timeIntervalSince1970),
            habitualWakeSec: await repo.habitualWakeSec(),
            offsetSec: TimeZone.current.secondsFromGMT())
    }

    /// The Charge-confidence line plus, when last night is doubtful, the wake-time caveat — what every
    /// path that quotes a recovery number should append.
    ///
    /// Composed rather than folded into `chargeConfidenceLine()` so that stays a pure, synchronous read
    /// over `repo.days`; the settledness verdict needs a store read for the coverage edge.
    func chargeConfidenceBlock() async -> String? {
        let parts = [chargeConfidenceLine(), Self.wakeTimeCaveat(await lastNightSettledness())]
            .compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// How long a withheld brief may stay withheld. After this much time past the recorded wake, the
    /// brief runs regardless — with its caveat — because a strap that still hasn't synced by mid-morning
    /// may not sync at all today, and a wearer who never opens the Sleep screen must not be left without
    /// a coach indefinitely. Three hours: long enough for any ordinary sync, short enough that the brief
    /// is still a MORNING brief.
    static let briefDeadlineSeconds = 3 * 60 * 60

    /// The detected wake time the user should confirm before a brief is written, or nil when there is
    /// nothing to ask about.
    ///
    /// Non-nil only while all of these hold: the window reads as `awaitingSync` (objectively truncated,
    /// not merely suspicious), the user hasn't already vouched for it today, and the deadline hasn't
    /// passed. `wakeLooksEarly` deliberately does NOT block — that is a suspicion, and withholding the
    /// brief over one would be presumptuous; it travels as a caveat instead.
    func unconfirmedWakeNeedingReview(now: Date = Date()) async -> Int? {
        guard let night = repo.sleeps.max(by: { $0.endTs < $1.endTs }) else { return nil }
        guard !CoachBriefStamp.wakeConfirmed(today: Repository.logicalDayKey(now)) else { return nil }
        let nowTs = Int(now.timeIntervalSince1970)
        guard nowTs - night.endTs < Self.briefDeadlineSeconds else { return nil }
        let verdict = SleepWindowSettledness.verdict(
            sessionEndTs: night.endTs,
            lastHrSampleTs: await repo.latestHRSampleTs(),
            nowTs: nowTs,
            habitualWakeSec: await repo.habitualWakeSec(),
            offsetSec: TimeZone.current.secondsFromGMT())
        return verdict == .awaitingSync ? night.endTs : nil
    }

    /// The caveat that rides with any Charge number when last night's wake time is doubtful.
    ///
    /// Pure over its verdict so the wording is testable, and appended to `chargeConfidenceLine()` rather
    /// than to one call site: the recovery figure travels through `get_biometric_summary`,
    /// `get_readiness`, `get_charge_drivers` and the non-tool context, and a caveat that only reached
    /// the brief would leave an ordinary chat question sounding certain about the same wrong number.
    nonisolated static func wakeTimeCaveat(_ verdict: SleepWindowSettledness.Verdict) -> String? {
        switch verdict {
        case .settled:
            return nil
        case .awaitingSync:
            return "CAUTION: last night's sleep window ends exactly where the synced data ends, so the "
                + "strap has probably not finished offloading and the recorded wake time is too early. "
                + "Today's Charge is computed on that truncated night. Say so before drawing conclusions "
                + "from it, and suggest syncing the strap."
        case .wakeLooksEarly:
            return "CAUTION: last night's recorded wake time looks earlier than this user's own pattern, "
                + "or their heart rate kept recording long after it. Today's Charge may be computed on a "
                + "short night. Mention the doubt and invite them to correct the wake time on the Sleep "
                + "screen before treating the number as settled."
        }
    }

    /// Today's Charge confidence tier (`ScoreConfidence.charge`), computed identically to the Today
    /// screen — against the SAME folded HRV baseline — so the coach can tell a real 62 from a cold-start
    /// placeholder instead of treating every number as equally trustworthy. nil when there's no row to
    /// judge. Effort/Rest confidence need additional store reads (HR sample density, sleep-session
    /// matching) not cheaply available from `repo.days` alone; a later pass can add them.
    ///
    /// Internal (not private): `CoachTools.runCoachTool` appends this to the `get_biometric_summary` and
    /// `get_charge_drivers` tool OUTPUTS on the tool path, where `buildFullContext()` never runs — the
    /// line has to travel with the number it qualifies rather than live in a context block the tool path
    /// never sees.
    func chargeConfidenceLine() -> String? {
        let days = repo.days
        let todayKey = Repository.logicalDayKey(Date())
        guard let today = days.last(where: { $0.day == todayKey }) ?? days.last else { return nil }
        let hrvBase = Baselines.foldHistory(days.map(\.avgHrv), cfg: Baselines.hrvCfg)
        let confidence = ScoreConfidence.charge(recovery: today.recovery, hrvBaseline: hrvBase)
        var line = "Charge confidence today: \(confidence.rawValue)"
        if confidence == .calibrating {
            line += " (not a real score yet — the HRV baseline is still building; do not state progress, "
                  + "trends or comparisons off this number)"
        }
        return line
    }

    /// One block per active goal (#R-multi-goal), plus any goal closed within the last 14 days (long
    /// enough for the coach to acknowledge a fresh "achieved"/"set aside", short enough that a year of
    /// closed goals doesn't accumulate as context noise — `CoachGoal` has no dedicated `closedAt` field,
    /// so the closing history event's own date stands in for it). When more than one goal is active, an
    /// explicit instruction tells the model to weigh across all of them rather than address just one.
    private func goalsBlock(profile: ProfileStore) -> String? {
        let store = CoachGoalStore.shared
        let recencyCutoff = Date().addingTimeInterval(-14 * 24 * 3600)
        let recentlyClosed = store.goals.filter { g in
            (g.status == .achieved || g.status == .abandoned)
                && (g.history.last?.date ?? .distantPast) >= recencyCutoff
        }
        let blocks = (store.activeGoals + recentlyClosed).compactMap { goalBlock(for: $0, profile: profile) }
        guard !blocks.isEmpty else { return nil }

        var result = blocks.joined(separator: "\n\n")
        if store.activeGoals.count > 1 {
            result += "\n\nThe user has \(store.activeGoals.count) active goals above — weigh and "
                    + "prioritise across ALL of them in your recommendations (e.g. don't suggest a hard "
                    + "run day that conflicts with a strength day both goals need); do not address only "
                    + "one and ignore the rest."
        }
        return result
    }

    /// One goal, with the arithmetic done: how long is left, how much change remains, roughly where in
    /// the runway we are, and — crucially — the deterministic safety verdict on the rate it demands, so
    /// the model narrates a judgement made in code rather than forming its own.
    ///
    /// `motivation` is included ONLY when the user explicitly opted in (`shareMotivation`). It is the
    /// most personal line in the app and it stays on the device by default.
    private func goalBlock(for goal: CoachGoal, profile: ProfileStore) -> String? {
        let title = goal.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        // A CLOSED goal still matters for one conversation beat: the coach should congratulate (or
        // respect the decision to stop) instead of coaching towards a goal that no longer exists.
        switch goal.status {
        case .achieved:
            return "Goal: \"\(title)\" — ACHIEVED (the user marked it done). Congratulate them when it "
                 + "fits naturally, and ask what's next before proposing any new target yourself."
        case .abandoned:
            return "The user's previous goal \"\(title)\" was set aside by them. Do not nag about it or "
                 + "treat it as a failure; whether and when to set a new goal is their call."
        case .paused:
            return "Goal [id \(goal.id.uuidString)]: \"\(title)\" is PAUSED by the user. Do not push "
                 + "progression or treat protected weeks as misses; existing calendar commitments may still need their decision."
        case .archived:
            return nil
        case .active:
            break
        }

        var parts = ["Goal [id \(goal.id.uuidString)]: \(title)"]
        if goal.kind.isQuantified, let target = goal.target {
            var quantified = String(format: "target %g %@", target, goal.kind.unit)
            if let baseline = goal.baseline {
                quantified += String(format: " (from %g %@)", baseline, goal.kind.unit)
            }
            parts.append(quantified)
        }
        if let weeks = goal.weeksRemaining() {
            if weeks < 0 {
                parts.append("target date has PASSED")
            } else {
                parts.append(String(format: "%.0f weeks remaining", weeks.rounded()))
            }
        }
        if let phase = goal.phase() { parts.append("phase: \(phase)") }
        var lines = [parts.joined(separator: " — ")]
        if let tracking = GoalTrackingStore.shared.snapshot(for: goal.id) {
            lines.append("DETERMINISTIC GOAL STATUS: \(tracking.health.label); "
                         + "this week plan \(tracking.currentWeek.planCompleted)/\(tracking.currentWeek.planPlanned), "
                         + "daily actions \(tracking.currentWeek.actionCompleted)/\(tracking.currentWeek.actionPlanned); "
                         + "current flexible series \(tracking.currentStreak), best \(tracking.bestStreak).")
            lines.append("Reason: \(tracking.reason) Next action: \(tracking.nextAction)")
            lines.append("Treat these as computed facts. Do not calculate a different streak or risk label yourself.")
        }
        let contributions = GoalContributionStore.shared.contributions
            .filter { $0.goalIds.contains(goal.id) }
            .sorted { $0.workout.startTs > $1.workout.startTs }
            .prefix(5)
        if !contributions.isEmpty {
            lines.append("CONFIRMED SUPPORTING ACTIVITIES (not outcome proof): "
                         + contributions.map { $0.workout.sport }.joined(separator: ", "))
        }

        // The rate verdict, decided in code before the model ever sees it.
        let gate = GoalSafetyGate.assess(goal: goal, bodyWeightKg: profile.weightKg)
        if let warning = gate.warning {
            lines.append("GOAL PACE (\(gate.verdict.rawValue)): \(warning)")
        }
        if let ack = goal.acknowledgedRisk {
            let when = ack.date.formatted(date: .abbreviated, time: .omitted)
            lines.append("The user acknowledged this pace on \(when): \"\(ack.reason)\". Respect that "
                         + "decision — coach them through it rather than relitigating it, and keep "
                         + "flagging recovery signals honestly.")
        }
        if goal.kind == .weight {
            lines.append("NOTE: Noop holds no nutrition data. Plan TRAINING around this goal and say "
                         + "plainly that diet is outside what you can see.")
        }
        // The structured WHY (motivation tags): coarse categories the user picked, so the coach can
        // frame advice around what they're actually after (8.4). Not the intimate free-text — that's the
        // opt-in below.
        if !goal.motivationTags.isEmpty {
            let tags = goal.motivationTags.map(\.label).joined(separator: ", ")
            lines.append("What they're after: \(tags). Frame progress and suggestions around these.")
        }
        if goal.shareMotivation {
            let motivation = goal.motivation.trimmingCharacters(in: .whitespacesAndNewlines)
            if !motivation.isEmpty { lines.append("Why it matters to them: \(motivation)") }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Journey (read-only accessors for the Journey page)

    /// The current on-device Readiness verdict, straight from the engine — for surfaces (like the
    /// Journey page) that want to render it with their own styling rather than consume the text block
    /// built for the model. Calls the SAME `ReadinessEngine.evaluate` the coach's context and Today's
    /// synthesis card use, so this can never disagree with either.
    func currentReadiness() -> ReadinessEngine.Readiness {
        ReadinessEngine.evaluate(days: repo.days, today: Repository.logicalDayKey(Date()))
    }

    // MARK: - Plan: inputs, adherence, context

    /// Assemble everything `PlanConsequence` needs from the repository, in one pass. Sports come from
    /// the user's OWN workout history (not a fixed vocabulary), which is what lets the cost figures be
    /// about them rather than about runners in general.
    func planInputs() async -> PlanConsequence.Inputs {
        let days = repo.days   // oldest → newest
        var inputs = PlanConsequence.Inputs()
        inputs.recoveryByDay = Dictionary(days.compactMap { d in d.recovery.map { (d.day, $0) } },
                                          uniquingKeysWith: { _, last in last })
        inputs.recentCharge = days.compactMap { $0.recovery }
        inputs.recentEffort = days.compactMap { $0.strain }

        let sleeps = days.suffix(RecoveryForecaster.baselineWindow).compactMap { $0.totalSleepMin }
        if !sleeps.isEmpty {
            inputs.typicalSleepHours = (sleeps.reduce(0, +) / Double(sleeps.count)) / 60
            inputs.sleepNights = sleeps.count
        }

        // Tag each day with the sports done on it, from the workout rows and the lifts known only from the log.
        let rows = await repo.workoutRows(days: 365)
        let now = Int(Date().timeIntervalSince1970)
        var lifts: [(startTs: Int, endTs: Int?)] = []
        if let store = await repo.storeHandle() {
            lifts = ((try? await store.liftSessions(deviceId: repo.deviceId, fromTs: now - 365 * 86_400, toTs: now)) ?? [])
                .map { ($0.startTs, $0.endTs) }
        }
        inputs.activityDaysBySport = WorkoutFusion.daysBySport(rows, lifts: lifts, day: { dateString($0) })
        return inputs
    }

    /// What the user committed to versus what actually happened.
    ///
    /// GATED ON CONFIDENCE: a day whose Charge is still `.calibrating` is a placeholder, not a
    /// measurement, so it gets no adherence verdict. Grading someone against numbers the app itself
    /// doesn't trust is exactly the kind of confident nonsense this whole phase exists to prevent.
    /// Skips are reported WITH their reason — "didn't train" without "because my knee hurt" is a
    /// scoreboard, not coaching.
    func planAdherenceBlock(days: Int = 7) async -> String {
        let store = CoachPlanStore.shared
        let cal = Calendar.current
        let from = cal.date(byAdding: .day, value: -max(1, days), to: Date()) ?? Date()
        let fromKey = Repository.localDayKey(from)
        let relevant = store.proposals
            .filter { $0.day >= fromKey && $0.status.isDecided }
            .sorted { $0.day > $1.day }
        guard !relevant.isEmpty else {
            return "PLAN: nothing has been proposed or agreed in the last \(days) days."
        }

        let hrvBase = Baselines.foldHistory(repo.days.map(\.avgHrv), cfg: Baselines.hrvCfg)
        let byDay = Dictionary(repo.days.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
        let unresolved = Set(store.reconciliationResolutions.map(\.proposalId))

        var lines = ["PLAN vs WHAT HAPPENED (last \(days) days):"]
        for p in relevant.prefix(14) {
            var line = "  \(p.day): \(p.summary()) — \(p.status.rawValue)"
            if let reason = p.skipReason { line += " (\(reason.label))" }
            if unresolved.contains(p.id) {
                line += " — awaiting the user's confirmation; this is NOT a miss"
            }
            if let actual = p.completionEvidence {
                line += " — matched actual: \(actual.sport)"
                if let duration = actual.durationS {
                    line += " \(Int((duration / 60).rounded())) min"
                }
                if let strain = actual.strain { line += String(format: ", effort %.1f", strain) }
                line += " (\(actual.method.rawValue))"
            }
            // Only quote the day's real Effort when the app actually trusts that day's numbers.
            if let row = byDay[p.day] {
                let confidence = ScoreConfidence.charge(recovery: row.recovery, hrvBaseline: hrvBase)
                if confidence == .calibrating {
                    line += " — that day's data is still calibrating, so don't read progress into it"
                } else if let effort = row.strain {
                    line += String(format: " — actual effort %.1f", effort)
                }
            }
            lines.append(line)
        }

        // The filter-bubble floor. Without this, a run of "not today"s quietly trains the coach into
        // never asking for anything again, which feels supportive and is actually abandonment.
        if store.declineStreak >= CoachPlanStore.declineStreakFloor {
            lines.append("NOTE: the user has declined \(store.declineStreak) suggestions in a row. Don't "
                         + "just keep making them easier — ask what's actually getting in the way "
                         + "(time, motivation, the sessions themselves), and keep offering real work "
                         + "once you know.")
        }
        if let caution = store.recentCautionSkip() {
            lines.append("CAUTION: a recent session was skipped due to \(caution.skipReason?.label ?? "pain/illness"). "
                         + "Do not propose an escalation; check in on it first.")
        }
        return lines.joined(separator: "\n")
    }

    /// Pending proposals + upcoming commitments, so the coach knows what's already on the table instead
    /// of proposing over the top of it. `store` is injectable so the block can be exercised without the
    /// singleton; production always passes the default.
    func planContextBlock(store: CoachPlanStore = .shared) -> String? {
        let today = Repository.localDayKey(Date())
        var lines: [String] = []
        let pending = store.pending.filter { $0.day >= today }
        if !pending.isEmpty {
            lines.append("AWAITING THE USER'S DECISION (you proposed these; they haven't answered):")
            for p in pending.prefix(5) { lines.append("  \(p.day): \(p.summary())") }
        }
        let committed = store.commitments(fromDay: today)
        if !committed.isEmpty {
            lines.append("THE USER HAS COMMITTED TO (do NOT propose any of these again — comment on them, "
                         + "adjust them if asked, but they're already on the table):")
            for p in committed.prefix(7) {
                var line = "  \(p.day): \(p.summary())"
                // Mark the ORIGIN so the coach doesn't re-pitch the user's OWN routine as its idea (#P7 9.8).
                switch p.source {
                case .userCreated: line += " — the user's own session"
                case .userSwapped: line += p.swappedFrom.map { " (swapped from \($0))" } ?? ""
                case .coachProposed: line += p.swappedFrom.map { " (swapped from \($0))" } ?? ""
                }
                if let from = p.rescheduledFrom { line += " (moved from \(from))" }
                lines.append(line)
            }
        }
        if let pattern = Self.skipPatternLine(store.proposals) { lines.append(pattern) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// A factual line about WHY sessions have recently been skipped, when one reason clearly dominates.
    ///
    /// `pain` and `ill` already reached the coach through the CAUTION line in `planAdherenceBlock`,
    /// because those carry a safety implication. The everyday reasons — no time, too tired, not feeling
    /// it — were recorded by the UI and then read by nobody, so the coach kept proposing into the same
    /// wall. This is deliberately a STATEMENT OF FACT, not an instruction: the model is told what
    /// happened, and decides what to do about it. Nothing here hides a sport or shrinks a plan on its
    /// own — `declineStreakFloor` remains the guard against a filter bubble.
    static func skipPatternLine(_ proposals: [PlanProposal], minimum: Int = 3) -> String? {
        let skipped = proposals.filter { $0.status == .skipped }
        var counts: [PlanProposal.SkipReason: Int] = [:]
        for p in skipped {
            // Excludes pain/ill on purpose: those are a safety signal, already surfaced with the weight
            // they deserve. Folding them in here would restate a health concern as a scheduling habit.
            guard let reason = p.skipReason, !reason.triggersCaution else { continue }
            counts[reason, default: 0] += 1
        }
        guard let (reason, count) = counts.max(by: { $0.value < $1.value }), count >= minimum else {
            return nil
        }
        return "PATTERN: the user's last \(count) skipped sessions were \"\(reason.label)\". State this "
            + "plainly if you propose something similar, and ask what would actually fit — do not "
            + "quietly stop suggesting that kind of session."
    }

    // MARK: - Plan tools

    /// `propose_plan`: record a SUGGESTION. Note what this deliberately cannot do — it cannot accept,
    /// schedule, or activate anything. The proposal sits in `.proposed` until the user taps yes, and the
    /// returned string tells the model to say exactly that rather than describing it as settled.
    func proposePlanTool(day: String?, sport: String, intent: String,
                         targetEffort: Double?, rationale: String, time: String?,
                         zone: Int? = nil, durationMin: Int? = nil,
                         goalId: String? = nil, goalIds: [String]? = nil) async -> String {
        let trimmedSport = sport.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSport.isEmpty else { return "Nothing proposed: name the activity." }
        guard let parsedIntent = PlanProposal.Intent(rawValue: intent.lowercased()) else {
            return "Nothing proposed: intent must be one of rest, easy, moderate, hard, mobility."
        }
        let requestedDay = (day ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let dayKey = requestedDay.isEmpty ? Repository.localDayKey(Date()) : requestedDay

        // "HH:mm" on the proposal's own day — a time without its day would silently land on today.
        var when: Date?
        if let time, !time.isEmpty {
            let df = DateFormatter()
            // Fixed: the phone's calendar or 12-hour setting would otherwise change how this format reads.
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = "yyyy-MM-dd HH:mm"
            df.timeZone = .current
            when = df.date(from: "\(dayKey) \(time)")
        }

        let adaptation = CoachRecommendationAdaptation.advice(
            sport: trimmedSport,
            intent: parsedIntent,
            day: dayKey,
            proposedTime: when,
            history: CoachPlanStore.shared.proposals
        )
        if let reason = adaptation.blockReason {
            return "Not proposed because of the user's local feedback: \(reason)"
        }
        if when == nil { when = adaptation.preferredTime }

        // Link only to a validated ACTIVE goal. With one goal the historical implicit behaviour remains;
        // with several the tool must use the opaque id from the goal context or leave a genuinely general
        // session unlinked. Never guess between goals.
        let activeGoals = CoachGoalStore.shared.activeGoals
        let rawGoalIds = (goalIds ?? []) + (goalId.map { [$0] } ?? [])
        var requestedGoals: [UUID] = []
        for raw in rawGoalIds where !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let parsed = UUID(uuidString: raw), activeGoals.contains(where: { $0.id == parsed }) else {
                return "Nothing proposed: goal_ids must name active goals using exact ids from the goal context."
            }
            if !requestedGoals.contains(parsed) { requestedGoals.append(parsed) }
        }
        if requestedGoals.isEmpty, activeGoals.count == 1 {
            requestedGoals = [activeGoals[0].id]
        }
        // Effort is a CONSEQUENCE of intensity × duration, not a number to pick. When the model names a
        // zone and a duration, compute what that session is actually worth against the wearer's OWN
        // bands and use that; a supplied figure survives only if it is within a few points of it.
        let cleanZone = zone.flatMap { (1...5).contains($0) ? $0 : nil }
        let cleanDuration = durationMin.flatMap { $0 > 0 ? min($0, 600) : nil }
        var effort = targetEffort.map { max(0, min($0, 100)) }
        var correction: String?
        if let cleanZone, let cleanDuration,
           let range = EffortFeasibility.sessionEffortRange(
               zone: cleanZone, minutes: Double(cleanDuration),
               zoneSet: ProfileStore().hrZoneSet, restingHR: await recentRestingHR()) {
            let computed = (range.typical * 10).rounded() / 10
            if let given = effort, range.distanceFromTypical(given) <= EffortFeasibility.targetTolerance {
                // Close enough to be the coach's judgement about where in the band to sit — leave it.
            } else {
                if let given = effort {
                    correction = String(format: "Your target of %.0f was replaced with %.0f: ", given, computed)
                        + EffortFeasibility.sentence(zone: cleanZone, minutes: Double(cleanDuration), range: range)
                        + " State \(Int(computed.rounded())), not \(Int(given.rounded()))."
                } else {
                    correction = EffortFeasibility.sentence(zone: cleanZone,
                                                            minutes: Double(cleanDuration), range: range)
                }
                effort = computed
            }
        }

        let proposal = PlanProposal(day: dayKey, time: when, sport: trimmedSport,
                                    intent: parsedIntent,
                                    targetEffort: effort,
                                    zone: cleanZone, durationMin: cleanDuration,
                                    rationale: rationale,
                                    goalIds: requestedGoals)
        guard CoachPlanStore.shared.propose(proposal) else {
            // The user already has this exact session committed for that day (their own routine, or a
            // proposal they accepted) — the store refused the duplicate (#P7 9.8/10.5). Tell the model so
            // it acknowledges what's already there instead of re-pitching it.
            return "Not proposed: the user already has \(trimmedSport) committed for \(dayKey). "
                + "Acknowledge their existing plan rather than suggesting it again as if it were new."
        }
        CoachNotifier.postPlanProposal(proposal)
        let adapted = adaptation.evidenceNote.map { " Local adaptation: \($0)" } ?? ""
        let effortNote = correction.map { " \($0)" } ?? ""
        return "Proposed (NOT scheduled): \(proposal.summary()) on \(dayKey).\(adapted)\(effortNote) "
            + "It's waiting for the user to accept, change or decline it in the app — tell them it's "
            + "there for their yes, and don't refer to it as booked."
    }

    /// The resting HR to reason about a PLANNED session with: the median of the recent daily readings,
    /// matching `AnalyticsEngine`'s own `restForStrain`, so a projection and the eventual score share a
    /// denominator. Falls back to `StrainScorer.defaultRestingHR` before any night is banked.
    func recentRestingHR() async -> Double {
        let recent = repo.days.suffix(14).compactMap { $0.restingHr }.sorted()
        guard !recent.isEmpty else { return StrainScorer.defaultRestingHR }
        return Double(recent[recent.count / 2])
    }

    /// `get_session_outlook`: what a session costs THIS user, and what swapping would change.
    func sessionOutlookTool(sport: String, swapFrom: String?,
                            plannedEffort: Double?, plannedSleepHours: Double?) async -> String {
        let trimmed = sport.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Name the activity to size up." }
        let inputs = await planInputs()
        if let from = swapFrom?.trimmingCharacters(in: .whitespacesAndNewlines), !from.isEmpty {
            return PlanConsequence.compare(from: from, fromEffort: plannedEffort,
                                           to: trimmed, toEffort: plannedEffort,
                                           plannedSleepHours: plannedSleepHours,
                                           inputs: inputs).sentence()
        }
        return PlanConsequence.outlook(sport: trimmed, plannedEffort: plannedEffort,
                                       plannedSleepHours: plannedSleepHours,
                                       inputs: inputs).sentence()
    }

    /// `simulate_day`: the what-if. Returns an honest "not enough history" rather than a made-up number.
    func simulateDayTool(effort: Double?, sleepHours: Double?) async -> String {
        guard let sleepHours else { return "Tell me how many hours you plan to sleep and I'll project it." }
        let inputs = await planInputs()
        return PlanConsequence.simulate(todayEffort: effort.map { max(0, min($0, 100)) },
                                        plannedSleepHours: max(0, sleepHours),
                                        inputs: inputs)
            ?? "There isn't enough recent Charge history to project tomorrow honestly yet."
    }

    /// VO₂max estimate from the same inputs the Fitness Age screen and `IntelligenceEngine.fitnessAgeRows`
    /// use (median resting HR + strain-derived PA index over the last 7 days); nil without a waist
    /// measurement, exactly as `FitnessAgeEngine` specifies. Shared by `goalEvidence()` (goal feasibility)
    /// and `buildContext()` (chat), so the two can never disagree.
    private func estimatedVO2max(days: [DailyMetric], profile: ProfileStore) -> Double? {
        let gate7 = Array(days.suffix(7))
        let rhrs = gate7.compactMap { $0.restingHr }.map(Double.init)
        guard !rhrs.isEmpty, profile.age > 0, profile.waistCm > 0 else { return nil }
        let strains = gate7.compactMap { $0.strain }.filter { $0 >= 30 }
        let meanStrain = strains.isEmpty ? 0 : strains.reduce(0, +) / Double(strains.count)
        let sorted = rhrs.sorted()
        let medianRHR = sorted.count % 2 == 1
            ? sorted[sorted.count / 2]
            : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
        return FitnessAgeEngine.compute(
            age: Double(profile.age), sex: profile.sex, restingHR: medianRHR,
            paIndex: FitnessAgeEngine.physicalActivityIndexFromStrain(
                activeDaysPerWeek: strains.count, meanActiveStrain: meanStrain),
            waistCm: profile.waistCm)?.vo2max
    }

    /// Gather what the app can actually measure about the user's starting point, for the feasibility
    /// check. Every field degrades to nil rather than guessing. VO₂max mirrors
    /// `IntelligenceEngine.fitnessAgeRows`'s assembly (median resting HR + strain-derived PA index over
    /// the recent gate window) and is nil without a waist measurement, exactly as `FitnessAgeEngine`
    /// specifies — it is reported as context, never used to predict.
    func goalEvidence() async -> GoalFeasibility.Evidence {
        let days = repo.days
        let profile = ProfileStore()
        var evidence = GoalFeasibility.Evidence()

        // VO₂max (context only): the same inputs the Fitness Age screen uses.
        evidence.vo2max = estimatedVO2max(days: days, profile: profile)

        // Running base + weekly session count, from the last 30 days of workouts.
        let rows = await repo.workoutRows(days: 30)
        let runDistances = rows
            .filter { $0.sport.lowercased().contains("run") }
            .compactMap { $0.distanceM }
            .map { $0 / 1000 }
        if let longest = runDistances.max(), longest > 0 { evidence.longestRecentRunKm = longest }
        if !rows.isEmpty { evidence.sessionsPerWeek = Double(rows.count) / (30.0 / 7.0) }

        // Recent mean sleep.
        let sleeps = days.suffix(14).compactMap { $0.totalSleepMin }
        if !sleeps.isEmpty {
            evidence.meanSleepHours = (sleeps.reduce(0, +) / Double(sleeps.count)) / 60
        }
        return evidence
    }

    /// Today's date, weekday and rough time of day, so the coach is never guessing what "today" means —
    /// the historical gap that let it not know a workout was 5 days ago or that it's a rest day of the week.
    ///
    /// Internal rather than private because `toolModeContext` (`CoachTools.swift`) needs it too: the tool
    /// path used to carry NO clock at all, so a relative question ("what did I ask you yesterday?") had
    /// nothing to resolve "yesterday" against. Deliberately NOT in the system prompt — that block carries
    /// Anthropic's `cache_control` breakpoint, and a time-of-day string that changes every request would
    /// invalidate the prefix cache on every single turn.
    func clockLine() -> String {
        let now = Date()
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEEE, yyyy-MM-dd"
        let hour = Calendar.current.component(.hour, from: now)
        let partOfDay: String
        switch hour {
        case 0..<5: partOfDay = "late night"
        case 5..<12: partOfDay = "morning"
        case 12..<17: partOfDay = "afternoon"
        case 17..<21: partOfDay = "evening"
        default: partOfDay = "night"
        }
        let line = "Right now: \(df.string(from: now)), \(partOfDay)."
        // After midnight and before sleep the app's day is still the one that began at the last wake.
        let appDay = NoopCycleDay.day(for: now)
        guard appDay != Repository.localDayKey(now), let start = NoopCycleDay.date(appDay) else { return line }
        return line + " The user has not slept yet, so in the app it is still \(df.string(from: start)): "
            + "\"today\" means that day, and logs go there unless the user names another day."
    }

    /// Whole days between `ts` (unix seconds) and now, using calendar day boundaries (not a raw 24h
    /// division), so "yesterday evening" reads as 1 day ago rather than 0.
    func daysAgo(_ ts: Int) -> Int {
        Self.daysAgo(Date(timeIntervalSince1970: TimeInterval(ts)))
    }

    /// The same calendar-day arithmetic for a `Date`. Static and pure so the recall tests can pin the
    /// "yesterday means 1, not 24 hours" behaviour without an engine. `now` is injectable for the same
    /// reason — a test that builds "yesterday" relative to a fixed clock can't flake at midnight.
    static func daysAgo(_ date: Date, now: Date = Date()) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day],
                                  from: cal.startOfDay(for: date),
                                  to: cal.startOfDay(for: now)).day ?? 0
    }

    /// One derived stress line for the coach context: the Baevsky Stress Index over TODAY's R-R, read
    /// through the SAME all-source facade the Stress screen uses, then summarised to a single number
    /// with `StressIndex.stressIndex(rr:)`. Returns nil when there are too few clean beats (the
    /// histogram needs >= 20), so the line is simply absent, never a fabricated value. Summary-only:
    /// the raw R-R never leaves the device.
    ///
    /// `repo.rrIntervals(from:to:)`, NOT `store.rrIntervals(deviceId: repo.deviceId, …)`: pinning the
    /// read to the currently active strap silently drops beats banked under a replaced or second
    /// registered strap, so the coach would describe a different day from the one the Stress screen
    /// shows the wearer.
    func stressIndexLine() async -> String? {
        // From the start of the wearer's day ("Day ends at"), as the Today stress strip reads it.
        let from = Int(NoopCycleDay.dayStart(for: Date()).timeIntervalSince1970)
        let to = Int(Date().timeIntervalSince1970)
        let rr = await repo.rrIntervals(from: from, to: to, limit: Int.max)
        guard let si = StressIndex.stressIndex(rr: rr) else { return nil }
        var line = Self.stressIndexSummary(si: si)

        // Hourly history alongside the single number, the SAME per-hour proxy the Stress screen's
        // timeline shows (`DaytimeStress.analyze`) — so the coach can say WHEN today ran high, not just
        // by how much overall.
        let hr = await repo.hrSamples(from: from, to: to, limit: Int.max)
        let tz = TimeZone.current.secondsFromGMT(for: Date())
        let daytime = DaytimeStress.analyze(hr: hr, rr: rr, tzOffsetSeconds: tz)
        if let daytimeLine = Self.daytimeStressLine(daytime) { line += "\n" + daytimeLine }
        return line
    }

    /// Pure formatter for the derived stress line, kept separate so it is unit-testable without a store.
    /// One summary number, labelled, with a plain-English note that it's an autonomic-balance proxy.
    static func stressIndexSummary(si: Double) -> String {
        "Stress (SI): \(Int(si.rounded())) (Baevsky Stress Index over today's R-R; higher means more sympathetic / under load; an autonomic-balance proxy, not a clinical figure)."
    }

    /// Pure formatter for the hourly daytime-stress history: nil once nothing scored yet today (too
    /// little HR — same gate `DaytimeStress` applies), otherwise each scored hour's 0–3 level, the peak
    /// hour, and a sustained-high call-out when the most recent scored hours all sit in the HIGH band.
    nonisolated static func daytimeStressLine(_ result: DaytimeStress.Result) -> String? {
        let scored = result.scored
        guard !scored.isEmpty else { return nil }
        let points = scored.map { String(format: "%02d:00 %.1f", $0.hour, $0.level ?? 0) }
            .joined(separator: ", ")
        var line = "Daytime stress (hourly, 0-3 proxy): \(points)"
        if let peak = result.peak {
            line += String(format: "; peak %02d:00 (%.1f)", peak.hour, peak.level ?? 0)
        }
        if result.sustainedHigh {
            line += "; sustained HIGH for the last \(result.sustainedRun) scored hours"
        }
        return line
    }

    /// A SUMMARY-ONLY block of the new on-device signals: the user's strongest n-of-1 links and dose or
    /// timing slopes (the stored report of the one effect engine, `PersonalInsights`), and a one-line
    /// roll-up of their Lab Book markers. Plain sentences, never raw readings: this rides the same text
    /// channel as the metrics summary, so the no-raw-egress posture holds. Gated by the caller on the
    /// second opt-in; returns "" when there's nothing worth adding. `limit` caps each of the two lists
    /// (the `get_personal_patterns` tool parameter).
    func onDeviceSignalsBlock(limit: Int = 4, includeLabBook: Bool = true,
                              includeSensitiveLogs: Bool = false) async -> String {
        var lines: [String] = []

        // 1. Strongest habit→outcome links and dose/timing slopes: the same stored report the measure
        // sheets and Compare show, limited to what the wearer shared.
        let tender = SveaDataGrant.tender.rawValue
        let grants = Set(SveaDataGrants.load().allowed.map(\.rawValue))
        let report = await repo.personalInsights()
        let shared = { (tags: [String]) in Set(tags).isSubset(of: grants) && (includeSensitiveLogs || !tags.contains(tender)) }
        let findings = report.findings.filter { shared($0.tags) }
        if !findings.isEmpty {
            lines.append("STRONGEST PERSONAL PATTERNS (next morning, adjusted; an early sign has 7 to 9 days on its smaller side):")
            for f in findings.prefix(max(1, limit)) { lines.append("  • " + f.sentence()) }
        }
        let slopes = report.slopes.filter { shared($0.tags) }
        if !slopes.isEmpty {
            lines.append("")
            lines.append("HOW MUCH AND WHEN (on the days it happened, adjusted the same way):")
            for s in slopes.prefix(max(1, limit)) { lines.append("  • " + s.sentence()) }
        }

        // 2. Lab Book markers roll-up (count + latest of a few, never the full history).
        if includeLabBook, let store = await repo.storeHandle() {
            var markerSummaries: [String] = []
            for category in LabMarkerCategory.allCases {
                let rows = (try? await store.labMarkers(category: category.rawValue)) ?? []
                let byKey = Dictionary(grouping: rows, by: { $0.markerKey })
                for (key, kRows) in byKey {
                    guard let latest = kRows.sorted(by: { $0.takenAt < $1.takenAt }).last else { continue }
                    let name = MarkerCatalog.definition(for: key)?.displayName ?? key
                    let value = latest.value.map { "\(LabBookFormat.value($0, key: key)) \(latest.unit)" } ?? latest.valueText ?? "—"
                    markerSummaries.append("\(name) \(value)")
                }
            }
            if !markerSummaries.isEmpty {
                lines.append("")
                lines.append("LAB BOOK (the user's own logged health numbers — not medical advice; do not interpret as clinical findings):")
                lines.append("  " + markerSummaries.prefix(8).joined(separator: ", "))
            }
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Context builder

    /// Build a compact plain-text summary of the user's recent data: last ~14 days of
    /// recovery/strain/sleep-hours/HRV/restingHR where present, plus 30-day averages, plus a few
    /// recent workouts. Kept well under ~1500 tokens. If there's no data, it says so.
    func buildContext(includeGoals: Bool = true) -> String {
        let days = repo.days // oldest → newest
        var lines: [String] = [clockLine(), "", "USER BIOMETRIC SUMMARY (the user's own wearable data):"]

        // Profile + goal (NOOP AI): the same values the app's HR zones and calorie math use, so the
        // coach can prescribe zones/loads for THIS user. Consent-gated like the rest — buildContext()
        // is only reached with data access on.
        let profile = ProfileStore()
        var profileParts = ["age \(profile.age)", profile.sex,
                            "\(Int(profile.weightKg.rounded())) kg",
                            "\(Int(profile.heightCm.rounded())) cm",
                            "HRmax \(profile.hrMax) bpm"]
        lines.append("Profile: " + profileParts.joined(separator: ", "))
        // The goal as a REAL goal: weeks remaining, required change, phase, and the safety verdict —
        // not the bare sentence the old free-text field could only offer.
        if includeGoals, let goalsBlock = goalsBlock(profile: profile) { lines.append(goalsBlock) }

        guard !days.isEmpty else {
            // Keep the profile/goal line (already appended) so the coach can still personalise zones
            // and advice while there's no wearable history yet.
            lines.append("No wearable data is available yet. Acknowledge this and give general, "
                         + "encouraging guidance while inviting the user to sync their device so future "
                         + "advice can reference real numbers.")
            return lines.joined(separator: "\n")
        }

        // Last ~14 days, newest first for readability.
        let recent = Array(days.suffix(14)).reversed()
        lines.append("")
        lines.append("Recent days (newest first) — charge(0-100), effort(0-100), rest/sleep(h), HRV(ms), RHR(bpm):")
        for d in recent {
            lines.append("  " + dayLine(d))
        }

        // 30-day averages.
        let last30 = Array(days.suffix(30))
        // A strap day's stored calories are a total holding the resting burn; `DayEnergy` splits them.
        let energySources = repo.energySources
        let body = UserProfile(weightKg: profile.weightKg, heightCm: profile.heightCm, age: Double(profile.age),
                               sex: profile.sex, stepTicksPerStep: profile.stepTicksPerStep)
        lines.append("")
        lines.append("30-day averages:")
        lines.append("  charge: \(avgInt(last30.compactMap { $0.recovery }))"
                     + ", effort: \(avgOne(last30.compactMap { $0.strain }))"
                     + ", sleep: \(avgSleepHours(last30))h"
                     + ", HRV: \(avgInt(last30.compactMap { $0.avgHrv })) ms"
                     + ", RHR: \(avgInt(last30.compactMap { $0.restingHr.map(Double.init) })) bpm")
        // Additional vitals when present (#124, the coach used to see only recovery/strain/sleep/HRV/RHR).
        lines.append("  SpO2: \(avgInt(last30.compactMap { $0.spo2Pct }))%"
                     + ", respiration: \(avgOne(last30.compactMap { $0.respRateBpm }))/min"
                     + ", skin-temp deviation: \(avgOne(last30.compactMap { $0.skinTempDevC }))°C"
                     + ", steps: \(avgInt(last30.compactMap { $0.steps.map(Double.init) }))/day"
                     + ", active energy: \(avgInt(last30.compactMap { DayEnergy.activeKcal($0, sources: energySources, profile: body) }))kcal/day"
                     + ", total burn: \(avgInt(last30.compactMap { DayEnergy.totalKcal($0, sources: energySources, profile: body) }))kcal/day")
        if let vo2max = estimatedVO2max(days: days, profile: profile) {
            lines.append(String(format: "Estimated VO2max: %.1f ml/kg/min", vo2max))
        }

        return lines.joined(separator: "\n")
    }

    /// Append recent workouts to an existing context string. Async (workouts are read from the store),
    /// so callers that want workouts in the context can await this and feed the result to `send`'s
    /// flow via the chat, kept separate so `buildContext()` stays synchronous per the spec.
    func recentWorkoutsBlock(limit: Int = 6, days: Int = 30) async -> String {
        let window = max(1, min(days, 3_650))
        let rows = await repo.workoutRows(days: window) // newest first
        guard !rows.isEmpty else { return "Workout history: none recorded in the last \(window) days." }
        var lines: [String] = []
        if let mostRecent = rows.first {
            let n = daysAgo(mostRecent.startTs)
            let ago = n <= 0 ? "today" : (n == 1 ? "1 day ago" : "\(n) days ago")
            lines.append("Last trained: \(ago) (\(mostRecent.sport)).")
        }
        let oldest = rows.last.map { dateString($0.startTs) } ?? "—"
        let newest = rows.first.map { dateString($0.startTs) } ?? "—"
        lines.append("WORKOUT HISTORY: \(rows.count) sessions, \(oldest) → \(newest), searched \(window) days.")

        var sportCountByName: [String: Int] = [:]
        for row in rows {
            sportCountByName[row.sport, default: 0] += 1
        }
        var sportCounts: [(name: String, count: Int)] = []
        for (name, count) in sportCountByName {
            sportCounts.append((name: name, count: count))
        }
        sportCounts.sort { left, right in
            if left.count == right.count { return left.name < right.name }
            return left.count > right.count
        }
        if !sportCounts.isEmpty {
            lines.append("Sports: " + sportCounts.prefix(12)
                .map { "\($0.name) \($0.count)" }
                .joined(separator: ", "))
        }
        var sourceCountByLabel: [String: Int] = [:]
        for row in rows {
            sourceCountByLabel[CoachLocalSourceLabel.label(row.source), default: 0] += 1
        }
        var sourceCounts: [(label: String, count: Int)] = []
        for (label, count) in sourceCountByLabel {
            sourceCounts.append((label: label, count: count))
        }
        sourceCounts.sort { left, right in left.label < right.label }
        if !sourceCounts.isEmpty {
            lines.append("Local sources: " + sourceCounts
                .map { "\($0.label) \($0.count)" }
                .joined(separator: ", "))
        }
        lines.append("Newest sessions:")
        for w in rows.prefix(limit) {
            var parts = ["  \(dateString(w.startTs)) \(w.sport)"]
            if let dur = w.durationS { parts.append("\(Int((dur / 60).rounded())) min") }
            if let s = w.strain { parts.append("effort \(String(format: "%.1f", s))") }
            if let hr = w.avgHr { parts.append("avg HR \(hr)") }
            if let kcal = w.energyKcal { parts.append("\(Int(kcal.rounded())) kcal") }
            if let dist = w.distanceM { parts.append("\(String(format: "%.1f", dist / 1000)) km") }
            lines.append(parts.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Formatting helpers

    private func dayLine(_ d: DailyMetric) -> String {
        var parts: [String] = [d.day + ":"]
        parts.append("charge " + (d.recovery.map { "\(Int($0.rounded()))" } ?? "—"))
        parts.append("effort " + (d.strain.map { String(format: "%.1f", $0) } ?? "—"))
        parts.append("rest " + (d.totalSleepMin.map { String(format: "%.1fh", $0 / 60) } ?? "—"))
        parts.append("HRV " + (d.avgHrv.map { "\(Int($0.rounded()))ms" } ?? "—"))
        parts.append("RHR " + (d.restingHr.map { "\($0)bpm" } ?? "—"))
        return parts.joined(separator: ", ")
    }

    func avgOne(_ xs: [Double]) -> String {
        guard !xs.isEmpty else { return "—" }
        return String(format: "%.1f", xs.reduce(0, +) / Double(xs.count))
    }

    func avgInt(_ xs: [Double]) -> String {
        guard !xs.isEmpty else { return "—" }
        return "\(Int((xs.reduce(0, +) / Double(xs.count)).rounded()))"
    }

    private func avgSleepHours(_ days: [DailyMetric]) -> String {
        let mins = days.compactMap { $0.totalSleepMin }
        guard !mins.isEmpty else { return "—" }
        return String(format: "%.1f", (mins.reduce(0, +) / Double(mins.count)) / 60)
    }

    private func dateString(_ ts: Int) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
    }
}

/// What the person was looking at when they asked: a short name for the chip, and the figures that screen
/// shows, for the model. It rides one question only; the message keeps just the name.
struct CoachScreenContext: Equatable {
    let label: String
    let text: String

    /// The block the question carries, marked as what the screen shows so the model quotes it as such.
    var block: String { "WHAT THE USER IS LOOKING AT (\(label)), as the screen shows it:\n\(text)" }
}
