#if os(iOS)
import SwiftUI
import StrandFitness

/// The Progress card (plan U2, E3): the streak ring on the left; on the right Next up in one line, from the trophy
/// the wearer pinned or the nearest one, with its bar, and a chest dot while a chest waits. With medals off
/// Today leaves it out, and on Fitness it is this week's quest or the streak. The whole card opens You. On Today it sits in the card stack as clear glass
/// over the sky; on Fitness it is a plain card.
struct NoopProgressCard: View {
    var navigation: NoopNavigation
    var inStack = true
    @AppStorage(ProgressMedals.key) private var medalsOn = true

    var body: some View {
        let snap = NoopProgressSnapshot.current
        let chase = medalsOn ? snap.chase : nil
        let quest = medalsOn ? nil : NoopGoalsStore.shared.focusReading ?? NoopYouChallenge.leading(NoopGoalsStore.shared.quests)
        let line = line(snap, chase, quest)
        HStack(spacing: NoopSpace.m) {
            if snap.wearOn { NoopProgressStreakRing(count: snap.streak, size: .small) }
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                HStack(spacing: NoopSpace.xs) {
                    NoopSectionLabel("Next up")
                    Spacer(minLength: 0)
                    if snap.rewardsWaiting > 0 {
                        // A background or a look has no tier of its own.
                        let tier = snap.biggestWaiting ?? .epic
                        NoopChestDot(tier: tier)
                        Text(snap.rewardsWaiting == 1 ? String(localized: "Chest waiting") : String(localized: "\(snap.rewardsWaiting) chests"))
                            .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).foregroundStyle(.noopAct(tier.color))
                            .lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
                Text(verbatim: line)
                    .noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let chase, let fraction = chase.toNext {
                    NoopProgressBar(progress: fraction, color: NoopTrophyLook.enamel(chase.trophy), height: 6).noopAnimation(NoopMotion.driftLonger, value: fraction).padding(.top, NoopSpace.xxs)
                } else if let quest {
                    NoopProgressBar(progress: quest.fraction, color: NoopQuestText.colour(quest.quest.tier), height: 6).padding(.top, NoopSpace.xxs)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            NoopChevron()
        }
        .padding(NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(on: inStack))
        .background { if !inStack { Color.clear.noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)) } }
        .noopPressableCard { navigation.push(.youPage) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Progress"))
        .accessibilityValue(Text(verbatim: snap.wearOn ? String(localized: "\(snap.streak)-day streak") + ". " + line : line))
        .accessibilityHint("Opens You")
    }

    /// The step that can fall next; before any data, the first trophy and how to earn it.
    private func line(_ snap: NoopProgressSnapshot, _ chase: TrophyProgress?, _ quest: NoopGoalsStore.QuestReading?) -> String {
        if !medalsOn {
            if let quest { return "\(NoopQuestText.title(quest.quest)) · \(NoopQuestText.status(quest))" }
            return snap.wearOn ? String(localized: "Your streak and this week's challenge") : String(localized: "Weekly challenge")
        }
        if let chase, let next = NoopTrophyLook.nextLine(chase) { return next }
        if snap.trophies.isEmpty || (snap.wearOn && snap.streak == 0) { return String(localized: "Wear your band tonight: First Night") }
        return String(localized: "Every trophy in sight is yours.")
    }
}
#endif
