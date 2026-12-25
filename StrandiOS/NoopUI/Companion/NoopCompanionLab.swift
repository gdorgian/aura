#if os(iOS)
import Biscuit
import StrandDesign
import SwiftUI

/// Developer tools' page for meeting Biscuit: every mood, outfit and action, and a day played through in a minute.
/// Poke it to make it giggle.
struct NoopCompanionLab: View {
    var navigation: NoopNavigation

    @State private var biscuit = BiscuitController(mood: .happy)
    private let pokes = NoopBiscuitPokes.shared
    private let style = NoopBiscuitStyle.shared
    @Environment(\.auraDayStore) private var dayStore
    @Environment(\.noopPageHidden) private var pageHidden
    @State private var playingDay = false
    @State private var dayStep = 0

    /// A day, start to finish: what it would wear and feel at each turn.
    private static let day: [(String, BiscuitMood, Set<BiscuitOutfit>)] = [
        ("07:10 · recovery is green", .happy, []),
        ("18:05 · mid-workout", .focused, [.coach]),
        ("18:50 · trained, streak safe", .proud, []),
        ("22:40 · bedtime", .sleepy, [.nightcap]),
        ("01:00 · night", .asleep, [.nightcap]),
        ("Day 30 · milestone", .radiant, [.crown])
    ]

    var body: some View {
        NoopUtilityPage(back: "Developer tools", title: style.cleanName,
                        lead: String(localized: "\(style.cleanName.noopLocalized), the companion. One character, whose face follows how you are and whose outfit follows what you're doing. Poke it."),
                        navigation: navigation, fallback: .lab) {
            BiscuitView(controller: biscuit)
                .biscuitReactions(biscuit)
                // Its frames rest with the page; a pause resumes where it stopped.
                .onChange(of: pageHidden, initial: true) { _, hidden in biscuit.isPaused = hidden }
                .frame(height: 260)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)

            Text((pokes.line ?? (playingDay ? Self.day[dayStep].0 : biscuit.mood.title)).noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .contentTransition(.opacity)
                .frame(maxWidth: .infinity, alignment: .leading)

            NoopActionButton(title: playingDay ? "Stop the day" : "Play a day",
                             systemImage: playingDay ? "stop.fill" : "play.fill",
                             variant: .secondary, size: .medium) { playingDay.toggle() }
                .padding(.top, 6)

            NoopSectionLabel("Mood").padding(.top, 14)
            chips(BiscuitMood.allCases, isOn: { $0 == biscuit.mood }, label: \.title) { pick in
                playingDay = false
                biscuit.mood = pick
            }

            NoopSectionLabel("Outfit").padding(.top, 10)
            chips(BiscuitOutfit.allCases, isOn: { biscuit.outfits.contains($0) }, label: \.title) { pick in
                playingDay = false
                if biscuit.outfits.contains(pick) { biscuit.outfits.remove(pick) } else { biscuit.outfits.insert(pick) }
            }

            NoopSectionLabel("Action").padding(.top, 10)
            chips(BiscuitAnimation.allCases, isOn: { _ in false }, label: \.title) { biscuit.play($0) }

            NoopSectionLabel("Moment").padding(.top, 10)
            chips(BiscuitMoment.allCases, isOn: { _ in false }, label: \.title) { pick in
                if pick.holds, biscuit.moment == pick { biscuit.endMoment() } else { biscuit.perform(pick) }
            }
        }
        .task(id: playingDay) { await playDay() }
        .task(id: style.revision) {
            biscuit.bodyColor = pokes.coat(recovery: dayStore?.record.rings.recovery)
            style.apply(to: biscuit)
        }
    }

    private func chips<T: Identifiable>(_ all: [T], isOn: @escaping (T) -> Bool, label: KeyPath<T, String>,
                                        pick: @escaping (T) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: NoopSpace.xs) {
                ForEach(all) { item in
                    NoopChip(title: item[keyPath: label], isOn: isOn(item)) { pick(item) }
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollClipDisabled()
        .noopRowFade(bleed: NoopSpace.gutter)
    }

    private func playDay() async {
        guard playingDay else { return }
        var step = 0
        while !Task.isCancelled {
            let (_, mood, outfits) = Self.day[step]
            dayStep = step
            biscuit.mood = mood
            biscuit.outfits = outfits
            try? await Task.sleep(for: .seconds(3.6))
            step = (step + 1) % Self.day.count
        }
    }
}
#endif
