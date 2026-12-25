#if os(iOS)
import SwiftUI
import StrandFitness

/// A quest's medal: a disc in its tier's metal with the area's symbol, a check once done.
struct NoopQuestMedal: View {
    let tier: WeeklyQuests.Tier
    let area: WeeklyQuests.Area?
    let complete: Bool
    var size: CGFloat = 42

    var body: some View {
        let tone = NoopQuestText.colour(tier)
        ZStack {
            Circle().fill(complete
                          ? AnyShapeStyle(LinearGradient(colors: [tone, tone.opacity(0.62)], startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(tone.opacity(0.13)))
            Circle().strokeBorder(tone.opacity(complete ? 0.9 : 0.45), lineWidth: size * 0.045)
            Image(systemName: complete || area == nil ? "checkmark" : NoopQuestText.symbol(area!))
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(complete ? NoopHTMLColor.canvas : tone)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: size, height: size)
        .shadow(color: complete ? tone.opacity(0.45) : .clear, radius: size * 0.18)
        .accessibilityHidden(true)
    }
}

/// How quests are written.
enum NoopQuestText {
    static func medal(_ t: WeeklyQuests.Tier) -> String {
        switch t {
        case .bronze: String(localized: "Bronze")
        case .silver: String(localized: "Silver")
        case .gold: String(localized: "Gold")
        }
    }

    static func colour(_ t: WeeklyQuests.Tier) -> Color {
        switch t {
        case .bronze: Color(hex: 0xD08B57)
        case .silver: Color(hex: 0xC5D0DB)
        case .gold: NoopHTMLColor.gold
        }
    }

    static func symbol(_ a: WeeklyQuests.Area) -> String {
        switch a {
        case .move: "figure.run"
        case .strength: "dumbbell.fill"
        case .sleep: "moon.stars.fill"
        case .recover: "leaf.fill"
        case .hydrate: "drop.fill"
        }
    }

    static func title(_ q: WeeklyQuests.Quest) -> String {
        let n = Int(q.target.rounded())
        switch q.kind {
        case .sessions: return n == 1 ? String(localized: "Train once") : String(localized: "Train \(n) times")
        case .minutes: return String(localized: "Train for \(NoopGoalsText.amount(q.target, .time))")
        case let .distance(sport): return distanceTitle(sport, NoopGoalsText.amount(q.target, .distance))
        case .lifts: return n == 1 ? String(localized: "Lift once") : String(localized: "Lift \(n) times")
        case let .earlyNights(by): return String(localized: "Asleep by \(clock(by)) on \(n) nights")
        case let .longNights(minutes): return String(localized: "Sleep \(NoopGoalsText.amount(Double(minutes * 60), .time)) on \(n) nights")
        case let .stepDays(steps): return String(localized: "\(steps.formatted()) steps on \(n) days")
        case .easyAfterHard: return n == 1 ? String(localized: "Follow a hard day with an easy one") : String(localized: "Follow \(n) hard days with easy ones")
        case .waterDays: return n == 1 ? String(localized: "Hit your water on 1 day") : String(localized: "Hit your water on \(n) days")
        case .tallyReps: return String(localized: "Log \(n) reps in Tally")
        case .tallyDays: return n == 1 ? String(localized: "Log a Tally set on 1 day") : String(localized: "Log a Tally set on \(n) days")
        }
    }

    /// Under the bar: the conclusion first. Done, one step left, eased, a comeback, or how far along.
    @MainActor static func status(_ r: NoopGoalsStore.QuestReading) -> String {
        let q = r.quest
        if r.complete {
            return String(localized: "Done.")
        }
        let progress = String(localized: "\(amount(r.done, q.kind)) of \(amount(q.target, q.kind))")
        if q.eased { return String(localized: "\(progress) · eased, your body asked for rest") }
        if oneStepLeft(r) { return "\(progress) · \(remainingLine(r))" }
        if q.comeback { return String(localized: "\(progress) · back to your usual") }
        return progress
    }

    /// One session, night or day short, or under a tenth of the target to go.
    static func oneStepLeft(_ r: NoopGoalsStore.QuestReading) -> Bool {
        let left = r.quest.target - r.done
        // Nothing done yet is not close, however small the quest.
        guard r.done > 0 else { return false }
        switch r.quest.kind {
        case .minutes, .distance, .tallyReps: return left > 0 && left <= r.quest.target * 0.15
        default: return left > 0 && left <= 1
        }
    }

    private static func remainingLine(_ r: NoopGoalsStore.QuestReading) -> String {
        let left = r.quest.target - r.done
        switch r.quest.kind {
        case .sessions: return String(localized: "one more session")
        case .lifts: return String(localized: "one more lift")
        case .minutes: return String(localized: "\(NoopGoalsText.amount(left, .time)) to go")
        case .distance: return String(localized: "\(NoopGoalsText.amount(left, .distance)) to go")
        case .earlyNights, .longNights: return String(localized: "one more night")
        case .stepDays, .tallyDays: return String(localized: "one more day")
        case .tallyReps: return String(localized: "\(Int(left.rounded(.up))) reps to go")
        case .easyAfterHard: return String(localized: "one more easy day")
        case .waterDays: return String(localized: "one more water day")
        }
    }

    private static func amount(_ v: Double, _ k: WeeklyQuests.Kind) -> String {
        switch k {
        case .minutes: NoopGoalsText.amount(v, .time)
        case .distance: NoopGoalsText.amount(v, .distance)
        default: "\(Int(v.rounded()))"
        }
    }

    /// A clock time from minutes after 18:00, in the wearer's own 12 or 24-hour style.
    static func clock(_ minuteAfterSix: Int) -> String {
        let cal = Calendar.current
        let six = cal.date(bySettingHour: 18, minute: 0, second: 0, of: Date()) ?? Date()
        return six.addingTimeInterval(TimeInterval(minuteAfterSix * 60)).formatted(.dateTime.hour().minute())
    }

    /// One sentence per sport, so each language puts the verb and the distance in its own order.
    private static func distanceTitle(_ sport: String, _ amount: String) -> String {
        switch sport {
        case "Running": String(localized: "Run \(amount)")
        case "Cycling": String(localized: "Ride \(amount)")
        case "Walking": String(localized: "Walk \(amount)")
        case "Swimming": String(localized: "Swim \(amount)")
        case "Hiking": String(localized: "Hike \(amount)")
        case "Rowing": String(localized: "Row \(amount)")
        default: "\(sport) \(amount)"
        }
    }
}
#endif
