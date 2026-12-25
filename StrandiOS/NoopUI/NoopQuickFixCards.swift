import SwiftUI
import WhoopStore

// Quick fixes on Today when Aura is unsure (roadmap step 8, 4 Nov 2026): one detected activity, or a
// night long enough to hide time awake, asked in one tap where the wearer already is. They join the
// notices' queue, so Today still shows one question at a time.

/// A night of ten hours or more, or two and a half over the wearer's need, often holds an evening on
/// the couch or a lie-in awake. Asked once per night, on the day it ended, until 8 pm.
enum NoopLongNight {
    static let answeredKey = "noop.longNight.answered"

    static func isDue(_ night: NoopRestRecord.Night?, needMin: Double, now: Date = Date()) -> Bool {
        guard let night, Calendar.current.isDate(night.endDate, inSameDayAs: now),
              Calendar.current.component(.hour, from: now) < 20,
              night.asleepMin >= 600 || (needMin > 0 && night.asleepMin >= needMin + 150) else { return false }
        return !(UserDefaults.standard.stringArray(forKey: answeredKey) ?? []).contains(night.dayKey)
    }

    /// The night answered, from the card or its sheet: all of it sleep, or a part to fix.
    @MainActor static func answer(_ night: NoopRestRecord.Night, allSleep: Bool) {
        NoopHaptics.play(allSleep ? .save : .tick)
        markAnswered(night.dayKey)
    }

    static func markAnswered(_ day: String) {
        let days = (UserDefaults.standard.stringArray(forKey: answeredKey) ?? []).filter { $0 != day }
        UserDefaults.standard.set(Array((days + [day]).suffix(30)), forKey: answeredKey)
    }
}

struct NoopLongNightCard: View {
    let night: NoopRestRecord.Night
    let onAllSleep: () -> Void
    let onFix: () -> Void
    /// A tap opens the two answers in a small sheet (`NoopLongNightSheet`).
    let onAsk: () -> Void

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.night, eyebrow: "Quick check",
                       title: NoopLongNightSheet.title(night), message: NoopLongNightSheet.message,
                       decline: "Fix it", accept: "All sleep",
                       onDecline: { NoopLongNight.answer(night, allSleep: false); onFix() },
                       onAccept: { NoopLongNight.answer(night, allSleep: true); onAllSleep() },
                       onOpen: onAsk, card: .longNight) {
            Image(systemName: "moon.zzz.fill").font(.system(size: 15, weight: .semibold))
        }
    }
}

/// The long night's two answers, opened by a tap on its card.
struct NoopLongNightSheet: View {
    let night: NoopRestRecord.Night
    let onAllSleep: () -> Void
    let onFix: () -> Void

    static let height: CGFloat = 330
    static let message = "Was all of it sleep? If part was on the couch or awake in bed, fix it so the night counts right."
    static func title(_ night: NoopRestRecord.Night) -> String {
        String(localized: "A long night: \(AuraShareText.duration(night.asleepMin))")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            Text(Self.title(night))
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular))
                .foregroundStyle(NoopHTMLColor.ink)
            Text(Self.message.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            NoopActionButton(title: "All sleep") { NoopLongNight.answer(night, allSleep: true); onAllSleep() }
            NoopActionButton(title: "Fix it", variant: .secondary) { NoopLongNight.answer(night, allSleep: false); onFix() }
        }
        .padding(NoopSpace.l)
        .environment(\.noopAccent, NoopAccent.of(NoopHTMLColor.night))
    }
}

/// One detected activity, answered in Today's stack with the To review list's own three answers. Two or more
/// keep the summary card that opens the list.
struct NoopActivityQuickFixCard: View {
    let row: WorkoutRow
    let onChange: () -> Void
    let onDone: () -> Void
    @Environment(Repository.self) private var repo
    @Environment(AppModel.self) private var model
    @State private var working = false
    private let tint = NoopHTMLColor.volt

    /// A single activity from the last two days is worth asking about in place.
    static func quick(_ rows: [WorkoutRow], now: Date = Date()) -> WorkoutRow? {
        guard rows.count == 1, let row = rows.first,
              now.timeIntervalSince1970 - TimeInterval(row.startTs) < 48 * 3600 else { return nil }
        return row
    }

    private var named: Bool { !row.sport.isEmpty && row.sport.lowercased() != "detected" }

    /// The two answers, a tap on the card to change the sport, a swipe for later.
    var body: some View {
        NoopNoticeCard(tint: tint, eyebrow: "Quick check",
                       title: named ? String(localized: "Looks like \(row.sport)") : String(localized: "Aura spotted an activity"),
                       message: NoopToReviewCard.when(row) + " " + String(localized: "Tap here to pick another sport."),
                       decline: "Not a workout",
                       accept: named ? String(localized: "Yes, \(row.sport)") : String(localized: "What was it?"),
                       enabled: !working,
                       onDecline: { answer { await repo.dismissDetected(row) } },
                       onAccept: {
                           guard named else { onChange(); return }
                           answer(rescore: true) { await repo.relabelDetected(row, sport: row.sport) }
                       },
                       onOpen: onChange, card: .activity(row, sport: named ? row.sport : "Other")) {
            NoopSportIcon(sport: named ? row.sport : "Other", size: 11, color: NoopHTMLColor.voltInk)
        }
    }

    /// `rescore` runs after the card is done: a forced rescore can take many seconds, and waiting on it
    /// kept the buttons dimmed.
    private func answer(rescore: Bool = false, _ work: @escaping () async -> Void) {
        working = true
        NoopHaptics.play(.tick)
        Task {
            await work()
            await repo.refresh()
            NoopHaptics.play(.save)
            working = false
            onDone()
            guard rescore else { return }
            await model.intelligence.analyzeRecent()
            NoopFitnessModel.markChanged()
        }
    }
}
