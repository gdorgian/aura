#if os(iOS)
import Observation
import StrandAnalytics
import StrandDesign
import SwiftUI

/// Today's time-of-day cards and which of them the wearer turned off, in Settings › Look and feel › Cards on Today.
@MainActor @Observable
final class NoopTimedCards {
    static let shared = NoopTimedCards()

    enum Card: String, CaseIterable, Identifiable {
        case supplements = "stacks", weighIn = "weigh-in", water, caffeine, workoutBefore = "workout.before",
             workoutAfter = "workout.after", evening, alarm, windDown = "winddown"
        var id: String { rawValue }

        var title: String {
            switch self {
            case .supplements: "Supplements"
            case .weighIn: "Weigh-in"
            case .water: "Water"
            case .caffeine: "Last caffeine"
            case .workoutBefore: "Before a workout"
            case .workoutAfter: "After a workout"
            case .evening: "Evening log"
            case .alarm: "Tomorrow's alarm"
            case .windDown: "Wind-down"
            }
        }

        var symbol: String {
            switch self {
            case .supplements: NoopSettingsGlyph.pills.rawValue
            case .weighIn: NoopSettingsGlyph.scale.rawValue
            case .water: NoopSettingsGlyph.water.rawValue
            case .caffeine: NoopSettingsGlyph.cup.rawValue
            case .workoutBefore: NoopSettingsGlyph.shoe.rawValue
            case .workoutAfter: NoopSettingsGlyph.flag.rawValue
            case .evening: NoopSettingsGlyph.write.rawValue
            case .alarm: NoopSettingsGlyph.alarm.rawValue
            case .windDown: NoopSettingsGlyph.sleep.rawValue
            }
        }

        var tint: Color {
            switch self {
            case .supplements: NoopHTMLColor.warm
            case .weighIn: Color(hex: 0xF5A97A)
            case .water: NoopIntakeTone.water
            case .caffeine: NoopIntakeTone.caffeine
            case .workoutBefore, .workoutAfter: NoopHTMLColor.volt
            case .evening, .alarm, .windDown: NoopHTMLColor.night
            }
        }

        /// What its put-aways are kept under: each supplement slot counts its own.
        @MainActor var clockKeys: [String] {
            self == .supplements ? NoopStacksStore.Slot.allCases.map(NoopStacksStore.cardKey) : [rawValue]
        }
    }

    /// The cards turned off, by raw value: a card added later starts on.
    static let offKey = "noop.today.cards.off"
    private(set) var off = Set(UserDefaults.standard.stringArray(forKey: offKey) ?? [])

    func isOn(_ card: Card) -> Bool { !off.contains(card.rawValue) }

    func toggle(_ card: Card) {
        off.formSymmetricDifference([card.rawValue])
        UserDefaults.standard.set(off.sorted(), forKey: Self.offKey)
    }

    // MARK: When each appears, in words

    /// A line for each card, with today's time where one is known.
    static func lines(repo: Repository) async -> [Card: String] {
        let person = await NoopHabitClock.person(repo: repo)
        func clock(_ date: Date) -> String { AppClock.hourMinute(date) }
        var out: [Card: String] = [
            .water: String(localized: "During the day, when you fall behind your goal."),
            .workoutBefore: String(localized: "An hour and a half before a planned workout, or before the time you usually train."),
            .workoutAfter: String(localized: "For an hour and a half after a workout ends."),
            .windDown: String(localized: "In the last hour before lights out."),
        ]
        let slots = await NoopStacksStore.shared.windows(repo: repo, person: person)
        out[.supplements] = slots.isEmpty ? String(localized: "After you wake, once you add a stack.")
            : slots.map { slot in
                let time = clock(slot.window.from)
                return switch slot.slot {
                case .morning: String(localized: "After you wake, about \(time).")
                case .midday: String(localized: "Midday, about \(time).")
                case .evening: String(localized: "Before bed, about \(time).")
                }
            }.joined(separator: " ")
        let weighIn = await NoopWeighInReminder.window(repo: repo, person: person)
        out[.weighIn] = weighIn.map { String(localized: "After you wake, about \(clock($0.from)).") }
            ?? String(localized: "After you wake, until the day or the week has enough weigh-ins.")
        let answered = await NoopDayCards.log(repo: repo)
        out[.caffeine] = DayCardTiming.caffeine(logged: answered.caffeine, lead: LogTimeline.lateCaffeineLead, person: person)
            .map { String(localized: "About \(clock($0.from)), an hour before your last good time for caffeine.") }
            ?? String(localized: "An hour before your last good time for caffeine, once you log a cup.")
        // Tonight's answers aside: an evening already logged still has its usual time.
        out[.evening] = DayCardTiming.evening(answered: answered.evenings.filter { person.day(of: $0) != person.day }, person: person)
            .map { String(localized: "Before bed, about \(clock($0.from)), when nothing is answered yet.") }
            ?? String(localized: "Before bed, once you have used the journal in an evening.")
        let alarm = NoopAlarmReminder.window(repo: repo, person: person).window
        out[.alarm] = String(localized: "Before bed, about \(clock(alarm.from)), when no alarm is set.")
        return out
    }
}

/// Settings › Look and feel › Cards on Today: a switch for each time-of-day card, and when it appears.
struct NoopTimedCardsRows: View {
    /// Water's row leaves with water tracking.
    let cards: [NoopTimedCards.Card]
    @Environment(Repository.self) private var repo
    @State private var lines: [NoopTimedCards.Card: String] = [:]
    /// How many times in a row each card was put away; a card put away three times comes less often.
    @State private var putAway: [NoopTimedCards.Card: Int] = [:]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(cards) { card in
                if card != cards.first { Divider().overlay(NoopHTMLColor.border).padding(.leading, NoopSettingsRow.separatorInset) }
                row(card)
            }
        }
        .task {
            putAway = Dictionary(uniqueKeysWithValues: NoopTimedCards.Card.allCases.map { card in
                (card, card.clockKeys.map { NoopHabitClock.putAways($0).count }.max() ?? 0)
            })
            lines = await NoopTimedCards.lines(repo: repo)
        }
    }

    private func row(_ card: NoopTimedCards.Card) -> some View {
        let on = NoopTimedCards.shared.isOn(card)
        return HStack(spacing: 13) {
            NoopSettingsTile(symbol: card.symbol, tint: card.tint)
            VStack(alignment: .leading, spacing: 2) {
                NoopRowTitle(text: card.title)
                // A space holds the line until the times are read.
                Text(verbatim: lines[card] ?? " ").modifier(Detail())
                if on, let rare = rare(card) {
                    Text(verbatim: rare).modifier(Detail())
                    Button("Show it as before") {
                        NoopHaptics.play(.tick)
                        card.clockKeys.forEach(NoopHabitClock.bringBack)
                        withAnimation(NoopMotion.reveal) { putAway[card] = 0 }
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .frame(minHeight: 44)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            NoopSwitch(isOn: on, label: card.title) {
                NoopHaptics.play(.tick)
                NoopTimedCards.shared.toggle(card)
            }
        }
        .padding(.vertical, NoopSettingsRow.verticalPadding)
        .frame(minHeight: NoopSettingsRow.minHeight)
    }

    private func rare(_ card: NoopTimedCards.Card) -> String? {
        switch HabitClock.rhythm(putAway: putAway[card] ?? 0).everyDays {
        case 1: nil
        case 2: String(localized: "You put it away a few times, so it comes every other day.")
        default: String(localized: "You put it away a few times, so it comes once a week.")
        }
    }

    private struct Detail: ViewModifier {
        func body(content: Content) -> some View {
            content.font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopSettingsColor.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
