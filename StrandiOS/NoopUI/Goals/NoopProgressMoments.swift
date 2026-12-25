#if os(iOS)
import SwiftUI
import StrandFitness

// MARK: - What to show

/// What a small banner carries: a medal of Tier I to III or a First, the sport medals of those tiers that wait, or a step
/// toward a tier.
enum ProgressBanner {
    case medal(ProgressRules.Moment)
    case sports([AuraSportMedals.Progress])
    case step(ProgressRules.StepBanner)
}

/// What the progression has to show on the next look, wherever the wearer is.
enum ProgressShow: Identifiable, Equatable {
    /// A sport medal of Tier IV or V, by its award id.
    case sport(String)
    /// A rung, a Tier IV or V, a rare medal or the Welcome backfill: one full screen, its chest inside it.
    case moment(ProgressRules.Moment, chest: RewardChest?)
    /// A chest earned outside a moment (all three quests, the water streak), shown once on its own screen.
    case chest(RewardChest)

    var id: String {
        switch self {
        case let .sport(key): key
        case let .moment(m, _): "moment-\(m.id)"
        case let .chest(c): "chest-\(c.id)"
        }
    }
}

/// The one celebration queue (U3): it replaces the training streak's day moment and milestones. One event is one
/// moment with one haptic sequence (`ProgressRules.moments` merges a rung with its Always On tier and a session's tiers
/// into one). Full screens: one a day, the rest wait; banners (Tier I to III, a First, a step toward a tier): two a
/// day, the rest go to the bell only. A sport medal follows the same rule, after the trophies. A chest a
/// moment paid opens inside that moment and is never shown again on its own. Never at night.
///
/// Counts and marks are bookkeeping (`UserDefaults.bookkeeping`): they never cross a backup.
@MainActor
struct ProgressMoments {
    let progress: NoopProgressStore
    let goals: NoopGoalsStore
    let defaults: UserDefaults
    /// A Tier I to III, a First or a step: a banner (or, past the day's two, the bell only).
    let banner: (ProgressBanner, _ quiet: Bool) -> Void

    static let fullPerDay = 1
    static let bannersPerDay = 2

    private static let dayKey = "noop.progress.queue.day"
    private static let fullKey = "noop.progress.queue.full"
    private static let bannersKey = "noop.progress.queue.banners"

    /// "Full Nights Tier II"; nil for an id that is no trophy tier.
    static func awardName(_ id: String) -> String? {
        ProgressRules.trophyTier(id).map { NoopTrophyLook.name($0.trophy, tier: $0.tier) }
    }

    /// Late evening to early morning: nothing rises over the screen.
    static func isNight(_ now: Date, calendar cal: Calendar = .current) -> Bool {
        let h = cal.component(.hour, from: now)
        return h >= 22 || h < 6
    }

    /// A moment that takes the whole screen: a streak rung, Tier IV or V, a rare medal, the Welcome backfill.
    static func isFull(_ m: ProgressRules.Moment) -> Bool {
        if m.rung != nil { return true }
        return m.awards.contains { id in
            guard let (t, tier) = ProgressRules.trophyTier(id) else { return false }
            return t.family == .rare || ProgressRules.takesScreen(tier: tier)
        }
    }

    /// The next thing to show, or nil. Banners are posted and marked as they are handed out.
    func next(now: Date = Date()) -> ProgressShow? {
        guard !Self.isNight(now) else { return nil }
        rollDay(now)
        // A workout can be confirmed on the phone before a strap supplies the first wear reading.
        guard progress.loaded else { return progress.awaitsTrophies ? nil : nextSport() }
        for m in progress.moments {
            if Self.isSober(m) { silence(m); continue }
            if Self.isFull(m) {
                guard defaults.integer(forKey: Self.fullKey) < Self.fullPerDay else { continue }
                return .moment(m, chest: m.chest.flatMap { c in goals.chests.first { $0.id == c.id && $0.openedAt == nil } })
            }
            post(.medal(m))
            progress.markSeen(m)
            // Its chest waits in the collection; it is not thrown on its own screen too.
            if let c = m.chest { goals.markPresented(c.id) }
        }
        let sport = nextSport()
        // Steps toward a tier: the small banner only, no chest, never a full screen.
        for s in progress.stepBanners { post(.step(s)) }
        progress.markStepsSeen(progress.stepBanners.map(\.id))
        if let sport { return sport }
        if let chest = goals.chestToPresent() { return .chest(chest) }
        return nil
    }

    /// Sport medals: one banner for all the small ones, then a big one for the whole screen, after any trophy moment.
    private func nextSport() -> ProgressShow? {
        let cues = progress.sportCues(momentWaits: progress.moments.contains { Self.isFull($0) && !Self.isSober($0) },
                                      screenFree: defaults.integer(forKey: Self.fullKey) < Self.fullPerDay)
        if !cues.banner.isEmpty {
            post(.sports(cues.banner))
            progress.acknowledgeSportMedals(cues.banner.compactMap(\.key))
        }
        return cues.full?.key.map(ProgressShow.sport)
    }

    /// Clear Run alone: its tiers are Sober's milestones, and a chip marks each of those (22 Dec 2026).
    static func isSober(_ m: ProgressRules.Moment) -> Bool {
        m.rung == nil && !m.awards.isEmpty && m.awards.allSatisfy { ProgressRules.trophyTier($0)?.trophy.isPrivate == true }
    }

    /// Counted, but never shown: one milestone, one reward. Its chest waits in the collection.
    private func silence(_ m: ProgressRules.Moment) {
        progress.markSeen(m)
        if let c = m.chest { goals.markPresented(c.id) }
    }

    private func post(_ b: ProgressBanner) {
        let banners = defaults.integer(forKey: Self.bannersKey)
        banner(b, banners >= Self.bannersPerDay)
        defaults.set(banners + 1, forKey: Self.bannersKey)
    }

    /// The show has been seen: its moments are spent and its chests count as presented.
    func shown(_ show: ProgressShow) {
        switch show {
        case let .moment(m, chest):
            progress.markSeen(m)
            if let id = chest?.id ?? m.chest?.id { goals.markPresented(id) }
            defaults.set(defaults.integer(forKey: Self.fullKey) + 1, forKey: Self.fullKey)
        case let .sport(key):
            progress.acknowledgeSportMedals([key])
            defaults.set(defaults.integer(forKey: Self.fullKey) + 1, forKey: Self.fullKey)
        case let .chest(c):
            goals.markPresented(c.id)
        }
    }

    private func rollDay(_ now: Date) {
        let today = Repository.localDayKey(now)
        guard defaults.string(forKey: Self.dayKey) != today else { return }
        defaults.set(today, forKey: Self.dayKey)
        defaults.set(0, forKey: Self.fullKey)
        defaults.set(0, forKey: Self.bannersKey)
    }
}

// MARK: - Host

/// The queue, held by the shell so it comes wherever the wearer opens the app. Waits while a workout, a finish sheet
/// or any sheet is up, and checks again once they close, after each data refresh and on each return to the front.
private struct NoopProgressMomentsHost: ViewModifier {
    var repo: Repository
    var navigation: NoopNavigation
    /// A workout or the shell's own session sheet.
    let sessionUp: Bool

    private let goals = NoopGoalsStore.shared
    private let progress = NoopProgressStore.shared

    /// Read here, not in the shell's body: there the + sheet's flag redrew the whole shell on every open and close.
    private var busy: Bool {
        sessionUp || navigation.overlay != nil || navigation.cardioFinish != nil
            || navigation.fitnessSheet != nil || navigation.addSheetPresented || navigation.soberUrge != nil || navigation.chipUp
    }
    @State private var shown: ProgressShow?

    private var queue: ProgressMoments {
        ProgressMoments(progress: progress, goals: goals, defaults: .bookkeeping(moving: []), banner: Self.banner)
    }

    func body(content: Content) -> some View {
        content
            // `loaded` too: a sport medal kept from an earlier day waits for the trophies to be read.
            .task(id: "\(repo.refreshSeq)-\(progress.loaded)-\(progress.moments.count)-\(progress.stepBanners.count)-\(progress.pendingSportMedals.compactMap(\.key).joined(separator: ","))") { await check() }
            // On becoming active, not on entering the foreground: a check that ran in the background waited for this.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                Task { await check() }
            }
            .onChange(of: busy) { _, now in if !now { Task { await check() } } }
            // One after another: a chest or the next moment comes once this one is closed.
            .onChange(of: shown) { old, now in
                navigation.celebrating = now != nil
                if let old, now == nil {
                    // Back on the bar, Biscuit is proud of the medal; a chest alone is not one.
                    if case .chest = old {} else { NoopBiscuitStage.note(.trophy) }
                    queue.shown(old)
                    Task { await check() }
                }
            }
            .fullScreenCover(item: $shown) { show in
                switch show {
                case let .moment(m, chest):
                    NoopProgressMomentView(moment: m, chest: chest) { shown = nil }
                case let .sport(key):
                    NoopSportMedalMoment(key: key) { shown = nil }
                case let .chest(c):
                    NoopRewardsCover(first: .chest(c)) { shown = nil }
                }
            }
    }

    private func check() async {
        guard !busy, shown == nil else { return }
        // A beat after arriving, so the day (and Today's recovery count-up) has settled before anything rises over it.
        try? await Task.sleep(for: .milliseconds(1_200))
        // Only on screen: a sync in the background would raise a moment and play it unseen.
        guard !Task.isCancelled, !busy, shown == nil, UIApplication.shared.applicationState == .active else { return }
        await goals.refresh(repo: repo)
        if let goal = goals.nextGoalMoment() {
            NoopHaptics.play(goal == .goalReached ? .goalReached : .ahead)
            if goal == .goalReached { NoopBiscuitStage.note(.goal) }
        }
        guard !Task.isCancelled, !busy, shown == nil, UIApplication.shared.applicationState == .active else { return }
        if let next = ProgressMedals.next(medals: ProgressMedals.shown(),
                                          queue: { queue.next() },
                                          chest: { goals.chestToPresent() }) { shown = next }
    }

    /// A banner on Today and a line in the bell's Progress group; past the day's two, the bell only. One haptic.
    private static func banner(_ b: ProgressBanner, quiet: Bool) {
        switch b {
        case let .medal(m):
            let names = m.awards.compactMap { ProgressMoments.awardName($0) }
            NoopBiscuitStage.note(m.awards.contains { $0.hasPrefix("new-best") } ? .best : .trophy)
            guard let first = names.first else { return }
            AlertInbox.post(.progress, id: m.id, title: first,
                            message: names.count > 1 ? names.dropFirst().joined(separator: " · ") : String(localized: "A new medal on your You page."),
                            quiet: quiet)
            if !quiet { NoopHaptics.play(m.awards.contains { $0.hasPrefix("new-best") } ? .newBest : .goalReached) }
        case let .sports(medals):
            guard let first = medals.first else { return }
            NoopBiscuitStage.note(.trophy)
            AlertInbox.post(.progress, id: first.key, title: NoopTrophyLook.name(first),
                            message: medals.count > 1 ? medals.dropFirst().map { NoopTrophyLook.name($0) }.joined(separator: " · ")
                                : String(localized: "A new medal on your You page."),
                            quiet: quiet)
            if !quiet { NoopHaptics.play(.goalReached) }
        case let .step(s):
            guard let t = TrophyCatalog.named(s.step.trophy) else { return }
            AlertInbox.post(.progress, id: "step-\(s.id)", title: NoopTrophyLook.name(t),
                            message: String(localized: "\(s.step.step) of \(TrophyProgress.stepsPerTier) on the way to \(NoopTrophyLook.name(t, tier: s.step.tier))"),
                            quiet: quiet)
            if !quiet { NoopHaptics.play(.streakCheck) }
        }
    }
}

extension View {
    /// The progression's moments, banners and chests, over whatever page is showing.
    func noopProgressMoments(repo: Repository, navigation: NoopNavigation, sessionUp: Bool) -> some View {
        modifier(NoopProgressMomentsHost(repo: repo, navigation: navigation, sessionUp: sessionUp))
    }
}

// MARK: - A moment

/// One event, one screen: the ring rolls to the rung, the medal lands, and the chest it paid waits with "Open". The
/// chest opens in place, so the event never takes three screens.
struct NoopProgressMomentView: View {
    let moment: ProgressRules.Moment
    let chest: RewardChest?
    let done: () -> Void

    private let progress = NoopProgressStore.shared
    @Environment(\.auraDayStore) private var dayStore
    @State private var opening = false
    @State private var landed = false
    @State private var sharing = false
    @AppStorage(NoopFlameSkin.storageKey) private var skinId = NoopFlameSkin.ember.id
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if opening, let chest {
            NoopRewardsCover(first: .chest(chest), done: done)
        } else {
            ZStack {
                NoopHTMLColor.canvas.ignoresSafeArea()
                VStack(spacing: NoopSpace.xl) {
                    Spacer(minLength: NoopSpace.xxl)
                    if let rung = moment.rung {
                        NoopStreakRing(count: rung, lastRung: ProgressRules.rungs(through: rung - 1).last ?? 0, nextRung: rung,
                                       skin: NoopFlameSkin.named(skinId), size: .hero, rollingFrom: rung - 1)
                    }
                    ForEach(moment.awards.prefix(moment.rung == nil ? 1 : 0), id: \.self) { id in
                        if let p = progress.trophies.first(where: { id.hasPrefix($0.id + ".") }) {
                            NoopTrophyLook.medal(p, size: .hero)
                                .scaleEffect(landed || reduceMotion ? 1 : 0.6)
                                .opacity(landed || reduceMotion ? 1 : 0)
                        }
                    }
                    VStack(spacing: NoopSpace.xs) {
                        ForEach(moment.awards, id: \.self) { id in
                            if let name = ProgressMoments.awardName(id) {
                                Text(name).font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            }
                        }
                        if let rung = moment.rung {
                            Text("\(rung) days in a row with your band on.")
                                .font(NoopHTMLFont.sans(NoopType.body)).foregroundStyle(NoopHTMLColor.copy)
                        }
                    }
                    .multilineTextAlignment(.center)
                    .opacity(landed || reduceMotion ? 1 : 0)
                    Spacer(minLength: NoopSpace.xl)
                    if let chest {
                        NoopChestBadge(tier: chest.tier)
                        NoopActionButton(title: String(localized: "Open")) { opening = true }
                            .padding(.horizontal, NoopSpace.l)
                    }
                    NoopActionButton(title: chest == nil ? String(localized: "Continue") : String(localized: "Later"), variant: chest == nil ? .primary : .secondary) { done() }
                        .padding(.horizontal, NoopSpace.l)
                }
                .padding(.bottom, NoopSpace.l)
            }
            // The card this moment earned leads the share sheet.
            .overlay(alignment: .topTrailing) {
                NoopIconButton(systemImage: "square.and.arrow.up", label: "Share") { sharing = true }
                    .padding(NoopSpace.l)
                    .opacity(landed || reduceMotion ? 1 : 0)
            }
            .auraShareSheet(isPresented: $sharing) {
                .build(origin: moment.rung == nil ? .today : .streak, record: dayStore?.record,
                       event: moment.rung == nil ? moment.awards.first.map { AuraShareEvent.tier($0) } : .rung)
            }
            .task {
                let tier = moment.awards.first.flatMap { NoopRewardSound.medalTier($0) }
                NoopRewardSound.preload([NoopRewardSound.Cue.tick] + (tier.map { [NoopRewardSound.Cue.medal($0)] } ?? []))
                // The rung's ring rolls 350 ms in (`NoopStreakRing`); its tick goes with the roll.
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 350))
                if moment.rung != nil { NoopRewardSound.play(.tick) }
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 100))
                NoopHaptics.play(.milestone)
                if let tier { NoopRewardSound.play(.medal(tier)) }
                noopWithAnimation(.spring(duration: 0.5, bounce: 0.3)) { landed = true }
            }
        }
    }
}
#endif
