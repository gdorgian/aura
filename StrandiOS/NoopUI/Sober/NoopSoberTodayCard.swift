#if os(iOS)
import SwiftUI
import StrandAnalytics

/// Sober on Today (22 Dec 2026): the dial, small, with the time free, and the urge button within reach. A tap opens the
/// page with this counter in front. With only a cut-down goal, its week.
struct NoopSoberTodayCard: View {
    let navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    private let store = SoberStore.shared
    /// Locked: "Sober" in the place of the habit, its symbol and its colour.
    private var hides: Bool { SoberLock.shared.hides }

    private func tint(_ target: DetoxLog.Target) -> Color { hides ? NoopIntakeTone.detox : target.tint }
    private func symbol(_ target: DetoxLog.Target) -> String { hides ? "leaf.fill" : target.symbol }
    private func title(_ target: DetoxLog.Target) -> String { (hides ? "Sober" : target.title).noopLocalized }

    /// Its own mark, apart from the offer's (`noop.layout.today.offered.detox`): a wearer who once turned the offer down
    /// had the counter on Nutrition, and it needs a place now.
    static let placedKey = "noop.sober.todayPlaced"
    static var placedOnce: Bool { UserDefaults.standard.bool(forKey: placedKey) }
    /// Puts the card on Today, under the day, the first time there is a counter. Taken off after that, it stays off.
    static func placeOnce() {
        guard !placedOnce else { return }
        UserDefaults.standard.set(true, forKey: placedKey)
        UserDefaults.standard.set(true, forKey: "noop.layout.today.offered.detox")
        NoopPageLayout.place("detox", page: "today", catalog: NoopAct2Screens.todaySections, after: ["day"])
    }

    var body: some View {
        // One modifier owns the reads whatever the card shows, so an empty card still learns of a new counter.
        VStack(spacing: 0) {
            if let counter = store.shown.counters.first {
                running(counter).modifier(NoopStackSurface(tint: tint(counter.target)))
            } else if let goal = store.shown.goals.first {
                week(goal).modifier(NoopStackSurface(tint: tint(goal.target)))
            } else if store.loaded, store.shown.resting.isEmpty {
                // On a break there is nothing here: the wearer asked for quiet.
                invitation.modifier(NoopStackSurface(tint: NoopIntakeTone.detox))
            }
        }
        .modifier(NoopSoberReads())
    }

    private func running(_ counter: DetoxLog.State) -> some View {
        NoopSectionClock(.periodic(from: .now, by: 60)) { context in
            let now = Int(context.date.timeIntervalSince1970)
            let seconds = counter.seconds(now: now)
            HStack(spacing: NoopSpace.m) {
                Button {
                    NoopHaptics.play(.tick)
                    navigation.openSober(counter.id)
                } label: {
                    HStack(spacing: NoopSpace.m) {
                        NoopSoberDialFace(dial: SoberMath.Dial(since: counter.since, now: now), tint: tint(counter.target), size: 68)
                            .overlay {
                                Image(systemName: symbol(counter.target))
                                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(tint(counter.target))
                            }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title(counter.target))
                                .noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(tint(counter.target))
                                .lineLimit(1)
                            Text(verbatim: NoopSoberText.free(seconds: counter.waits(now: now) ?? seconds))
                                .noopCardFont(.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            Text(verbatim: line(counter, now: now))
                                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                                .lineLimit(2).minimumScaleFactor(0.85)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityHint("Opens Sober")
                urge(counter.id)
            }
        }
        .padding(NoopSpace.cardPadding)
    }

    /// Money or hours say what kind of habit it is, so locked it is the number alone.
    private func amount(_ value: Double, _ goal: SoberGoal.State) -> String {
        hides ? value.formatted(.number.precision(.fractionLength(0...1))) : NoopSoberGoalText.amount(value, goal.setup)
    }

    private func week(_ goal: SoberGoal.State) -> some View {
        let today = NoopCycleDay.day()
        return HStack(spacing: NoopSpace.m) {
            Button {
                NoopHaptics.play(.tick)
                navigation.openSober(goal.id)
            } label: {
                HStack(spacing: NoopSpace.m) {
                    NoopSoberWeekFace(goal: goal, today: today, tint: tint(goal.target), size: 68)
                        .overlay { Image(systemName: symbol(goal.target)).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint(goal.target)) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title(goal.target))
                            .noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(tint(goal.target))
                            .lineLimit(1)
                        Text(verbatim: amount(goal.usedThisWeek, goal))
                            .noopCardFont(.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        Text(String(localized: "of \(amount(goal.setup.limit, goal)) this week"))
                            .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                            .lineLimit(2).minimumScaleFactor(0.85)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityHint("Opens Sober")
            urge(goal.id)
        }
        .padding(NoopSpace.cardPadding)
    }

    private func urge(_ id: String) -> some View {
        Button {
            NoopHaptics.play(.tick)
            navigation.openSoberUrge(id, repo: repo)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: "wind").font(.system(size: 18, weight: .semibold))
                Text("Urge").noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(NoopHTMLColor.ink)
            .padding(.horizontal, NoopSpace.xxs)
            .frame(minWidth: 60, minHeight: 60)
            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel("I have an urge")
    }

    /// A chip Sober would give if it were opened now.
    private var chipWaits: Bool {
        store.sample == nil && !NoopChipMarks().due(store.shown, now: Int(Date().timeIntervalSince1970), peeking: true).isEmpty
    }

    /// Before it runs, that it waits; a chip to be given; with more counters, how many; else the next milestone.
    private func line(_ counter: DetoxLog.State, now: Int) -> String {
        if counter.waits(now: now) != nil { return String(localized: "until you start") }
        if chipWaits { return String(localized: "A chip is waiting for you.") }
        let next = String(localized: "Next: \(NoopSoberText.milestone(SoberMath.next(since: counter.since, now: now)))")
        let more = store.shown.counters.count + store.shown.goals.count - 1
        return more > 0 ? next + " · +\(more)" : next
    }

    private var invitation: some View {
        NoopDiscRow(symbol: "leaf.fill", tint: NoopIntakeTone.detox, title: "Sober",
                    detail: "What do you want to be free of?") {
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.noopCardFaint)
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .noopPressableCard { navigation.openSober() }
    }
}
#endif
