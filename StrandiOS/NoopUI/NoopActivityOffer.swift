import SwiftUI
import StrandAnalytics
import WhoopStore

/// "Workout, or just a busy hour?" A light detection, one heart rate alone cannot tell from moving around
/// (one wearer's 21 days, 23 Nov 2026), is asked about here instead of being logged. The answer logs it or
/// dismisses it, and moves the wearer's own line between asking and logging (`PersonalStepsLine`).
/// Shown on Today and on Fitness, one question at a time.
struct NoopActivityOffer: View {
    @Environment(Repository.self) private var repo
    @Environment(AppModel.self) private var model
    @AppStorage(Repository.autoLogActivitiesKey) private var enabled = true
    @State private var question: UnsureActivity?
    @State private var saving = false
    @State private var saveFailed = false
    @State private var rejected: DetectedWorkout?
    /// A rejection whose "what was it" sheet has not been answered; kept with no label if it is cancelled.
    @State private var unansweredRejection: DetectedWorkout?
    private let study = NoopActivityStudy.shared

    var body: some View {
        #if NOOP_ACTIVITY_STUDY
        NoopActivityStudyCard()
        #endif
        // A stack that is always there: an empty Group drops its modifiers, so `.task` below never ran and no
        // question could ever load.
        VStack(spacing: 0) {
            if enabled, let question {
                NoopNoticeCard(tint: NoopHTMLColor.green, eyebrow: "Workout, or a busy hour?",
                               title: windowLabel(question.row),
                               message: String(localized: "Your heart rate was up, at about \(Int(question.stepsPerMin.rounded())) steps a minute. Count it as a workout?"),
                               decline: "Just busy", accept: saving ? "Saving…" : "Workout", enabled: !saving,
                               onDecline: { answer(question, workout: false) },
                               onAccept: { answer(question, workout: true) },
                               card: .busyHour(start: Date(timeIntervalSince1970: TimeInterval(question.row.startTs))
                                                   .formatted(date: .omitted, time: .shortened),
                                               stepsPerMin: Int(question.stepsPerMin.rounded()), avgHr: question.row.avgHr)) {
                    Image(systemName: "figure.run").font(.system(size: 15, weight: .semibold))
                }
            }
        }
        .task(id: repo.refreshSeq) { question = Repository.unsureActivities.last }
        .sheet(item: $rejected, onDismiss: {
            // Cancelling the study's question must not lose the "no" itself.
            if let detected = unansweredRejection { study.add(Self.rejection(detected)) }
            unansweredRejection = nil
        }) { detected in
            NoopActivityStudyEntrySheet(entry: Self.rejection(detected),
                                        title: "What was it really?", isNew: true) {
                unansweredRejection = nil
                study.add($0)
            }
                .noopSheet()
        }
        .alert("Activity wasn’t saved", isPresented: $saveFailed) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("The question is still there. Check the active device and try again.")
        }
    }

    private func answer(_ item: UnsureActivity, workout: Bool) {
        guard !saving else { return }
        saving = true
        Task { @MainActor in
            defer { saving = false }
            guard await repo.answerUnsure(item, workout: workout) else { saveFailed = true; return }
            NoopHaptics.play(.tick)
            let row = item.row
            if workout {
                study.add(.init(kind: .offerConfirmed, label: row.sport, startTs: row.startTs, endTs: row.endTs,
                                detectedStartTs: row.startTs, detectedEndTs: row.endTs))
            } else if study.isRunning {
                let detected = DetectedWorkout(startSec: row.startTs, endSec: row.endTs, avgBpm: row.avgHr ?? 0,
                                               peakBpm: row.maxHr ?? 0, durationMin: (row.endTs - row.startTs) / 60)
                rejected = detected
                unansweredRejection = detected
            }
            withAnimation(NoopMotion.settle) { question = Repository.unsureActivities.last }
            if workout {
                // Show the change first; the rescore can take many seconds.
                await repo.refresh()
                await model.intelligence.analyzeRecent()
                await repo.refresh()
            }
        }
    }

    private static func rejection(_ detected: DetectedWorkout) -> NoopActivityStudy.Entry {
        .init(kind: .offerRejected, label: "", startTs: detected.startSec, endTs: detected.endSec,
              detectedStartTs: detected.startSec, detectedEndTs: detected.endSec)
    }

    private func windowLabel(_ row: WorkoutRow) -> String {
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
        let end = Date(timeIntervalSince1970: TimeInterval(row.endTs))
        let day: String
        if Calendar.current.isDateInToday(start) { day = String(localized: "Today") }
        else if Calendar.current.isDateInYesterday(start) { day = String(localized: "Yesterday") }
        else { day = DateFormatter.localizedString(from: start, dateStyle: .medium, timeStyle: .none) }
        return String(localized: "\(day) · \(AppClock.hourMinuteFormatter().string(from: start))–\(AppClock.hourMinuteFormatter().string(from: end)) · \((row.endTs - row.startTs) / 60) min")
    }
}
