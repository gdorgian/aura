#if os(iOS)
import StrandFitness
import SwiftUI
import UIKit

/// What this week's challenge says, from the quests, the focus and the stamps.
struct NoopYouChallenge: Equatable {
    enum State: Equatable {
        /// Three quests, none chosen.
        case quests
        case allDone(chestWaits: Bool)
        case focus
        case focusDone(chestWaits: Bool)
    }

    let state: State
    let stamps: Int

    init(quests: [NoopGoalsStore.QuestReading], focus: NoopGoalsStore.QuestReading?, stamps: Int, waiting: [String], weekStart: Date?) {
        self.stamps = stamps
        if let focus {
            state = focus.complete ? .focusDone(chestWaits: waiting.contains("focus-\(stamps)")) : .focus
        } else if quests.count == 3, quests.allSatisfy(\.complete) {
            state = .allDone(chestWaits: weekStart.map { waiting.contains("qa-\(Int($0.timeIntervalSince1970))") } ?? false)
        } else {
            state = .quests
        }
    }

    @MainActor static var now: NoopYouChallenge {
        let goals = NoopGoalsStore.shared
        return .init(quests: goals.quests, focus: goals.focusReading, stamps: goals.focusWinCount,
                     waiting: AuraRewards.shared.waiting.map(\.id), weekStart: goals.questWeek?.start)
    }

    /// The stamp the next chest comes with: 1, 4, then every fourth (`AuraFocusWeek.chestIDs`).
    static func nextChest(after stamps: Int) -> Int { stamps < 1 ? 1 : (stamps / 4 + 1) * 4 }

    /// The four stamps shown: the row the stamp being earned is in, or the one just earned.
    static func row(stamps: Int, justEarned: Bool) -> ClosedRange<Int> {
        let at = max(1, justEarned ? stamps : stamps + 1)
        let first = (at - 1) / 4 * 4 + 1
        return first...(first + 3)
    }

    static func pays(_ stamp: Int) -> Bool { stamp == 1 || stamp.isMultiple(of: 4) }

    /// The quest named on You with no focus chosen: the one furthest along that is not done.
    static func leading(_ quests: [NoopGoalsStore.QuestReading]) -> NoopGoalsStore.QuestReading? {
        quests.filter { !$0.complete }.max { $0.fraction < $1.fraction }
    }

    /// "Dec 21–27", in the app's language.
    static func dates(_ week: DateInterval) -> String {
        let last = week.end.addingTimeInterval(-1)
        return (week.start..<last).formatted(Date.IntervalFormatStyle(locale: AppClock.activeLocale).day().month(.abbreviated))
    }

    static func daysLeft(_ now: Date, calendar cal: Calendar) -> Int {
        guard let week = cal.dateInterval(of: .weekOfYear, for: now) else { return 1 }
        return max(1, cal.dateComponents([.day], from: cal.startOfDay(for: now), to: week.end).day ?? 1)
    }
}

/// The card's foot: this week's quest or focus, and the chests waiting to be opened.
struct NoopYouChallengeLine: View {
    let open: () -> Void
    let openReward: (AuraRewards.Waiting) -> Void
    private let goals = NoopGoalsStore.shared
    private let rewards = AuraRewards.shared

    @MainActor static var shows: Bool { !NoopGoalsStore.shared.quests.isEmpty || AuraRewards.shared.waitingCount > 0 }

    var body: some View {
        let count = rewards.waitingCount
        HStack(alignment: .center, spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: 0) {
                if let words {
                    Button(action: open) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: NoopSpace.xs) {
                                Text(verbatim: words.title).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                                    .multilineTextAlignment(.leading)
                                NoopChevron()
                            }
                            Text(verbatim: words.line).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                                .multilineTextAlignment(.leading).monospacedDigit()
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Opens the weekly challenge")
                }
                if count > 0 {
                    Button(action: openFirst) {
                        HStack(spacing: NoopSpace.xs) {
                            Text(count == 1 ? String(localized: "Open chest") : String(localized: "\(count) chests waiting"))
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopYouGold.ink)
                                .multilineTextAlignment(.leading).monospacedDigit()
                            NoopFixedChevron(direction: .right, color: NoopYouGold.ink)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityHint("Opens a chest")
                }
            }
            Button { if count > 0 { openFirst() } else { open() } } label: {
                NoopChestArt(tier: tier, size: 86, waiting: count > 0)
                    .overlay(alignment: .topTrailing) {
                        if count > 0 {
                            Text(verbatim: count.formatted()).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold)).monospacedDigit()
                                .foregroundStyle(Color(hex: 0x452509))
                                .padding(.horizontal, 6).frame(minWidth: 22, minHeight: 22)
                                .background(Color(hex: 0xFFDEA3), in: Capsule())
                                .offset(x: 2, y: -6)
                        }
                    }
            }
            .buttonStyle(NoopHTMLPressStyle())
            // The words beside it open the same.
            .accessibilityHidden(true)
        }
        .noopAnimation(NoopMotion.swap, value: count)
    }

    /// The enamel of the chest a tap opens; the weekly chest's when none waits.
    private var tier: RewardChest.Tier {
        switch rewards.waiting.first {
        case let .chest(chest): chest.tier
        case let .premium(look): look.rarity
        default: .rare
        }
    }

    private func openFirst() {
        guard let first = rewards.waiting.first else { return }
        openReward(first)
    }

    private var words: (title: String, line: String)? {
        guard !goals.quests.isEmpty else { return nil }
        let monday = String(localized: "New quests arrive on Monday.")
        if let focus = goals.focusReading {
            return focus.complete ? (String(localized: "Focus complete"), String(localized: "New focus available Monday."))
                : (thisWeek(focus.quest), String(localized: "Weekly focus · \(NoopQuestText.status(focus))"))
        }
        let done = goals.quests.filter(\.complete).count
        guard let next = NoopYouChallenge.leading(goals.quests) else { return (String(localized: "All three quests done"), monday) }
        guard done > 0 else { return (thisWeek(next.quest), NoopQuestText.status(next)) }
        return (String(localized: "\(done) of \(goals.quests.count) quests done"), "\(NoopQuestText.title(next.quest)) · \(NoopQuestText.status(next))")
    }

    private func thisWeek(_ quest: WeeklyQuests.Quest) -> String { String(localized: "\(NoopQuestText.title(quest)) this week") }
}

// MARK: - The sheet

/// Weekly challenge: this week's three quests, or the one chosen as a focus with its stamps.
struct NoopYouChallengeSheet: View {
    let close: () -> Void
    private let goals = NoopGoalsStore.shared
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    @State private var picking: Picking?

    private enum Picking: String, Identifiable {
        case focus, swap
        var id: String { rawValue }
    }

    var body: some View {
        let challenge = NoopYouChallenge.now
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                when
                switch challenge.state {
                case .quests:
                    heading("This week's quests", goals.focusOptions.isEmpty ? "Finish all three for a chest."
                            : "Finish all three for a chest or pick one as your focus.")
                    card { questRows(goals.quests, dimmed: false); swapRow }
                    if !goals.focusOptions.isEmpty { focusPanel(challenge.stamps) }
                case .allDone(let waits):
                    heading("All three quests done", "You earned this week's quest chest.")
                    card { questRows(goals.quests, dimmed: false) }
                    if waits { chestPanel("Quest chest", foot: "New quests arrive on Monday.") }
                    else { note("New quests arrive on Monday.") }
                case .focus:
                    heading("Your focus", goals.focusReading.map { Self.rule($0.quest) } ?? "")
                    card {
                        focusRow
                        hairline
                        note("You can choose a new focus or swap a quest on Monday.").padding(.vertical, NoopSpace.s)
                    }
                    stampPanel(challenge.stamps, justEarned: false, waits: false)
                    others
                case .focusDone(let waits):
                    heading("Focus complete", waits ? String(localized: "You earned stamp \(challenge.stamps) and a weekly chest.")
                            : String(localized: "You earned stamp \(challenge.stamps) this week."))
                    card { focusRow }
                    stampPanel(challenge.stamps, justEarned: true, waits: waits)
                    others
                }
                Text(goals.questWeek?.starter == true
                     ? "First quests, the same for everyone. From your third week they come from your own weeks."
                     : "Picked from your last weeks. Finish one more than you usually do, and they grow with you.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, NoopSpace.xxs)
            }
            .padding(.horizontal, NoopSpace.l).padding(.top, NoopSpace.xs).padding(.bottom, NoopSpace.xl)
            .noopThemeCards(theme, .move, neon: .workout)
        }
        .scrollIndicators(.hidden)
        .noopSheetHeader { NoopSheetHeader(title: "Weekly challenge", close: close) }
        .background(NoopCanvasFill())
        .environment(\.noopAccent, NoopAccent(fill: NoopYouGold.ink, ink: NoopYouGold.onGold))
        .noopAnimation(NoopMotion.swap, value: challenge)
        .sheet(item: $picking) { which in
            NoopYouQuestPicker(swapping: which == .swap) { picking = nil }.noopFloatingSheet(height: 480)
        }
    }

    // MARK: Top

    private var when: some View {
        let left = NoopYouChallenge.daysLeft(Date(), calendar: NoopGoalsStore.cal)
        return HStack {
            if let week = NoopGoalsStore.cal.dateInterval(of: .weekOfYear, for: Date()) {
                Text(verbatim: NoopYouChallenge.dates(week)).foregroundStyle(NoopHTMLColor.copy)
            }
            Spacer(minLength: NoopSpace.xs)
            Text(left == 1 ? String(localized: "Last day") : String(localized: "\(left) days left")).foregroundStyle(NoopYouGold.ink)
        }
        .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    private func heading(_ title: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xxs) {
            Text(title.noopLocalized).font(NoopHTMLFont.outfit(NoopType.title3, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                .accessibilityAddTraits(.isHeader)
            Text(line.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, NoopSpace.xxs)
    }

    /// What counts towards a focus, for its kind of quest.
    static func rule(_ quest: WeeklyQuests.Quest) -> String {
        switch quest.kind {
        case .sessions, .minutes, .distance, .lifts: String(localized: "Only workouts after you chose this focus count.")
        case .earlyNights, .longNights: String(localized: "Only nights after you chose this focus count.")
        case .stepDays, .tallyDays, .tallyReps, .waterDays, .easyAfterHard: String(localized: "Daily totals count from the day after you chose.")
        }
    }

    // MARK: Quests

    private func questRows(_ quests: [NoopGoalsStore.QuestReading], dimmed: Bool) -> some View {
        ForEach(quests) { reading in
            if reading.id != quests.first?.id { hairline }
            NoopYouQuestRow(reading: reading, focus: false).opacity(dimmed ? 0.7 : 1)
        }
    }

    @ViewBuilder private var focusRow: some View {
        if let focus = goals.focusReading { NoopYouQuestRow(reading: focus, focus: true) }
    }

    @ViewBuilder private var others: some View {
        let rest = goals.quests.filter { $0.quest.kind != goals.focusReading?.quest.kind }
        if !rest.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text("Other quests").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: NoopSpace.xs)
                Text("Progress only").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            .padding(.horizontal, NoopSpace.xxs).padding(.top, NoopSpace.xs)
            card { questRows(rest, dimmed: true) }
        }
    }

    @ViewBuilder private var swapRow: some View {
        let can = goals.canSwapQuest && goals.quests.contains { !$0.complete }
        hairline
        Button { picking = .swap } label: {
            HStack(spacing: NoopSpace.s) {
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 14, weight: .semibold)).accessibilityHidden(true)
                Text("Swap a quest").font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                Spacer(minLength: NoopSpace.xs)
                Text(can ? "1 available" : "Used this week").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            .foregroundStyle(can ? AnyShapeStyle(NoopHTMLColor.blueLight) : AnyShapeStyle(NoopQuietInk()))
            .frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle()).disabled(!can)
    }

    // MARK: Focus and stamps

    private func focusPanel(_ stamps: Int) -> some View {
        panel("scope", "Weekly focus") {
            text(stamps == 0 ? "Finish your first focus for a stamp and a chest. The next chests come at stamps 4, 8 and 12."
                 : "Choose one goal for a stamp instead of the three-quest chest.")
            stampRow(stamps, justEarned: false)
            NoopActionButton(title: "Choose a focus") { picking = .focus }
        }
    }

    private func stampPanel(_ stamps: Int, justEarned: Bool, waits: Bool) -> some View {
        let next = NoopYouChallenge.nextChest(after: stamps)
        return panel("star", "Weekly stamps") {
            stampRow(stamps, justEarned: justEarned)
            if waits {
                hairline
                chestLine("Your chest is ready")
                Text("Your next chest comes at stamp \(next).").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopYouGold.ink)
                NoopActionButton(title: "Back to You", action: close)
            } else if justEarned {
                Text("New focus available Monday.").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopYouGold.ink)
            } else if next == stamps + 1 {
                text(String(localized: "Finish your focus to earn stamp \(next). Open your chest on the You page."))
            }
        }
    }

    private func stampRow(_ stamps: Int, justEarned: Bool) -> some View {
        let more = NoopYouChallenge.nextChest(after: stamps) - stamps
        let words = VStack(alignment: .trailing, spacing: 2) {
            Text(stamps == 1 ? String(localized: "1 stamp") : String(localized: "\(stamps) stamps"))
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            Text(more == 1 ? String(localized: "1 more for a chest") : String(localized: "\(more) more for a chest"))
                .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
        }
        let marks = HStack(spacing: 6) {
            ForEach(Array(NoopYouChallenge.row(stamps: stamps, justEarned: justEarned)), id: \.self) { stamp in
                ZStack {
                    if stamp <= stamps {
                        Circle().fill(NoopYouGold.ink.opacity(0.16))
                        Circle().strokeBorder(NoopYouGold.ink.opacity(0.4), lineWidth: 1)
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(NoopYouGold.ink)
                    } else {
                        let pays = NoopYouChallenge.pays(stamp)
                        Circle().strokeBorder(pays ? NoopYouGold.ink.opacity(0.8) : Color.white.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [2.5, 2.5]))
                        Text(verbatim: stamp.formatted()).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(pays ? NoopYouGold.ink : NoopHTMLColor.copy)
                            .minimumScaleFactor(0.7).lineLimit(1).padding(3)
                    }
                }
                .frame(width: 32, height: 32)
            }
        }
        .accessibilityHidden(true)
        return ViewThatFits(in: .horizontal) {
            HStack { marks; Spacer(minLength: NoopSpace.xs); words }
            VStack(alignment: .leading, spacing: NoopSpace.xs) { marks; words }
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    // MARK: Chest

    private func chestPanel(_ title: String, foot: String) -> some View {
        panel("shippingbox", "Your chest is ready") {
            chestLine(title)
            Text(foot.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopYouGold.ink)
            NoopActionButton(title: "Back to You", action: close)
        }
    }

    private func chestLine(_ title: String) -> some View {
        HStack(spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text("Open it on the You page.").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            NoopChestArt(tier: .rare, size: 78, waiting: true)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Parts

    private var hairline: some View { Rectangle().fill(NoopHTMLColor.borderStrong).frame(height: 0.5) }

    private func card(@ViewBuilder _ rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0, content: rows)
            .padding(.horizontal, NoopSpace.m).frame(maxWidth: .infinity, alignment: .leading)
            .modifier(NoopStackSurface(radius: NoopRadius.card))
    }

    private func panel(_ symbol: String, _ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: NoopSpace.xs) {
                Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(NoopYouGold.ink).accessibilityHidden(true)
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            content()
        }
        .padding(NoopSpace.m).frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(radius: NoopRadius.card))
    }

    private func text(_ words: String) -> some View {
        Text(words.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ words: String) -> some View { NoopYouNote(words: words) }
}

private struct NoopYouNote: View {
    let words: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
            Image(systemName: "info.circle").font(.system(size: 13, weight: .semibold)).foregroundStyle(NoopYouGold.ink).accessibilityHidden(true)
            Text(words.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One quest: its area in a ring, what it asks, a bar and how far along it is.
private struct NoopYouQuestRow: View {
    let reading: NoopGoalsStore.QuestReading
    let focus: Bool

    var body: some View {
        let tone = NoopQuestText.colour(reading.quest.tier)
        HStack(spacing: NoopSpace.s) {
            NoopQuestMedal(tier: reading.quest.tier, area: reading.quest.area, complete: reading.complete, size: 42)
            VStack(alignment: .leading, spacing: 5) {
                Text(NoopQuestText.title(reading.quest)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                NoopProgressBar(progress: reading.fraction, color: tone, height: 4)
                HStack(alignment: .firstTextBaseline) {
                    Text(NoopQuestText.status(reading)).foregroundStyle(reading.complete ? NoopYouColor.good : NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: NoopSpace.xs)
                    if focus { Text("Weekly focus").foregroundStyle(NoopYouGold.ink) }
                }
                .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit()
            }
        }
        .padding(.vertical, NoopSpace.s)
        .accessibilityElement(children: .combine)
    }
}

/// Choose your focus, and Swap a quest: one list, one choice, one button.
private struct NoopYouQuestPicker: View {
    let swapping: Bool
    let close: () -> Void
    private let goals = NoopGoalsStore.shared
    @State private var picked = 0

    private struct Option { let quest: WeeklyQuests.Quest; let line: String }

    private var options: [Option] {
        if swapping { return goals.quests.filter { !$0.complete }.map { Option(quest: $0.quest, line: NoopQuestText.status($0)) } }
        let left = NoopYouChallenge.daysLeft(Date(), calendar: NoopGoalsStore.cal)
        return goals.focusOptions.map { quest in
            let whole = goals.quests.contains { $0.quest.kind == quest.kind && $0.quest.target == quest.target }
            return Option(quest: quest, line: whole ? String(localized: "Starts at zero")
                          : left == 1 ? String(localized: "Adjusted for the last day") : String(localized: "Adjusted for \(left) days left"))
        }
    }

    var body: some View {
        let options = options
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            NoopSheetHeader(title: swapping ? "Swap a quest" : "Choose your focus", close: close).padding(.top, NoopSpace.l)
            Text(swapping ? "Pick an unfinished quest. Aura will replace it with one at the same tier."
                 : "Pick one quest to earn a stamp. Your progress starts when you choose.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(Array(options.enumerated()), id: \.offset) { i, option in
                    if i > 0 { Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5) }
                    Button { NoopHaptics.play(.tick); picked = i } label: { row(option, on: i == picked) }
                        .buttonStyle(NoopHTMLPressStyle())
                        .accessibilityAddTraits(i == picked ? .isSelected : [])
                }
            }
            .padding(.horizontal, NoopSpace.m)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            NoopYouNote(words: swapping ? "This uses your only swap until Monday." : "You can't swap quests or change your focus until Monday.")
            NoopActionButton(title: swapping ? "Swap this quest" : "Start focus", enabled: options.indices.contains(picked)) {
                guard options.indices.contains(picked) else { return }
                NoopHaptics.play(.add)
                noopWithAnimation(NoopMotion.swap) {
                    if swapping { goals.swapQuest(options[picked].quest.tier) } else { goals.chooseFocus(options[picked].quest) }
                }
                close()
            }
        }
        .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.xl)
        .environment(\.noopAccent, NoopAccent(fill: NoopYouGold.ink, ink: NoopYouGold.onGold))
    }

    private func row(_ option: Option, on: Bool) -> some View {
        HStack(spacing: NoopSpace.s) {
            Image(systemName: NoopQuestText.symbol(option.quest.area)).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(NoopQuestText.colour(option.quest.tier)).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(NoopQuestText.title(option.quest)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text(verbatim: option.line).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: NoopSpace.xs)
            Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 21))
                .foregroundStyle(on ? AnyShapeStyle(NoopYouGold.ink) : AnyShapeStyle(NoopQuietInk())).accessibilityHidden(true)
        }
        .frame(minHeight: 60).contentShape(Rectangle())
    }
}
#endif
