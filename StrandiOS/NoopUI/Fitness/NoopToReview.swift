import SwiftUI
import WhoopStore

/// Detected activities waiting for the wearer (3 Nov 2026): what Aura saw and what it thinks it was, to
/// confirm, change or throw out as a false alarm (a shower's pulse, a hot room). Every answer is a labelled
/// example the personal model learns from, as in `NoopActivityConfirmSheet`.
enum NoopToReview {
    static let lookbackDays = 14

    static func rows(_ repo: Repository) async -> [WorkoutRow] {
        let pending: (WorkoutRow) -> Bool = { WorkoutSource.classify($0.source) == .detected }
        // Heart rate is read only for the activities waiting here: none waiting, no reads.
        return await repo.workoutRows(days: lookbackDays, reconcileOnly: pending)
            .filter(pending)
            .sorted { $0.startTs > $1.startTs }
    }

    /// The same list out of a longer history already read with its heart rate.
    static func pending(_ rows: [WorkoutRow], now: Date) -> [WorkoutRow] {
        let from = Int(now.timeIntervalSince1970) - lookbackDays * 86_400
        return rows.filter { $0.startTs >= from && WorkoutSource.classify($0.source) == .detected }
            .sorted { $0.startTs > $1.startTs }
    }
}

struct NoopToReviewCard: View {
    let rows: [WorkoutRow]
    let onOpen: (WorkoutRow) -> Void
    let onChanged: () -> Void
    @Environment(Repository.self) private var repo
    @Environment(AppModel.self) private var model
    @State private var working: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                NoopSectionLabel("To review")
                Spacer()
                Text(rows.count == 1 ? String(localized: "1 activity") : String(localized: "\(rows.count) activities"))
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            VStack(spacing: 0) {
                ForEach(Array(rows.prefix(5).enumerated()), id: \.element.startTs) { index, row in
                    if index > 0 { Divider().overlay(NoopHTMLColor.border) }
                    item(row)
                }
            }
            .padding(.horizontal, 14)
            .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous), inset: 14)
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                .strokeBorder(NoopHTMLColor.volt.opacity(0.22), lineWidth: 0.6))
            Text("Aura spotted these from your heart rate. Confirm what they were, change them, or throw out a false alarm, and detection learns from it.")
                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 22)
    }

    private func item(_ row: WorkoutRow) -> some View {
        let named = !row.sport.isEmpty && row.sport.lowercased() != "detected"
        return VStack(alignment: .leading, spacing: 10) {
            Button { onOpen(row) } label: {
                HStack(spacing: 12) {
                    NoopSportIcon(sport: named ? row.sport : "Other", size: 18, color: NoopHTMLColor.volt)
                        .frame(width: 36, height: 36)
                        .background(NoopHTMLColor.volt.opacity(0.12), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(named ? "Looks like \(row.sport)" : "An activity")
                            .noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        Text(Self.when(row))
                            .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(NoopHTMLColor.chevronDim)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            HStack(spacing: 8) {
                NoopActionButton(title: named ? String(localized: "Yes, \(row.sport)") : String(localized: "What was it?"), variant: .primary, size: .small, fullWidth: true) {
                    guard named else { onOpen(row); return }
                    // Confirmed, it counts toward the day: re-score, as the confirm sheet does.
                    answer(row, rescore: true) { await repo.relabelDetected(row, sport: row.sport) }
                }
                if named {
                    NoopActionButton(title: "Change", variant: .secondary, size: .small, fullWidth: true) { onOpen(row) }
                }
                NoopActionButton(title: "Not a workout", variant: .secondary, size: .small, fullWidth: true) {
                    answer(row) { await repo.dismissDetected(row) }
                }
            }
            .disabled(working == row.startTs)
            .opacity(working == row.startTs ? 0.5 : 1)
        }
        .padding(.vertical, 12)
    }

    /// `rescore` runs after the row has left the list: a forced rescore can take many seconds, and waiting
    /// on it kept the buttons dimmed.
    private func answer(_ row: WorkoutRow, rescore: Bool = false, _ work: @escaping () async -> Void) {
        working = row.startTs
        NoopHaptics.play(.tick)
        Task {
            await work()
            await repo.refresh()
            NoopHaptics.play(.save)
            working = nil
            onChanged()
            guard rescore else { return }
            await model.intelligence.analyzeRecent()
            NoopFitnessModel.markChanged()
        }
    }

    static func when(_ row: WorkoutRow) -> String {
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
        let end = Date(timeIntervalSince1970: TimeInterval(row.endTs))
        let day = Calendar.current.isDateInToday(start) ? String(localized: "Today")
            : Calendar.current.isDateInYesterday(start) ? String(localized: "Yesterday")
            : start.formatted(.dateTime.weekday(.wide))
        let minutes = max(1, (row.endTs - row.startTs) / 60)
        return String(localized: "\(day), \(start.formatted(date: .omitted, time: .shortened))–\(end.formatted(date: .omitted, time: .shortened)) · \(minutes) min")
    }
}

/// On Today: detected activities are waiting in Fitness.
struct NoopToReviewTodayCard: View {
    let count: Int
    let onReview: () -> Void
    let onLater: () -> Void

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.volt,
                       title: count == 1 ? String(localized: "1 activity to review") : String(localized: "\(count) activities to review"),
                       message: "Aura spotted them from your heart rate. Confirm what they were, or throw out a false alarm.",
                       decline: "Later", accept: "Review",
                       onDecline: { NoopHaptics.play(.cancel); onLater() },
                       onAccept: { NoopHaptics.play(.tick); onReview() },
                       onOpen: onReview,
                       card: .activitiesToReview(count: count)) {
            Image(systemName: "figure.run").font(.system(size: 15, weight: .semibold))
        }
    }
}
