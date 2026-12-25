#if os(iOS)
import SwiftUI
import StrandTraining

/// The program builder's finer choices, behind its one Advanced row: warm-ups, sets to failure, drop sets,
/// supersets, a cool-down and exercises to leave out (`ProgramGenerator.Extras`).
struct NoopFitnessProgramAdvanced: View {
    @Binding var extras: ProgramGenerator.Extras
    /// The other answers, for the exercises they allow.
    let input: ProgramGenerator.Input
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    NoopSectionLabel("Warm-up sets")
                    NoopTabs(options: [(String(localized: "None"), .none), (String(localized: "First lift"), .firstLift),
                                       (String(localized: "Every big lift"), .bigLifts)], selection: $extras.warmups)
                    note("Light sets before the heavy ones. They never count as work.")
                }
                NoopSessionCard {
                    VStack(alignment: .leading, spacing: 14) {
                        NoopToggleRow(title: "Last set to failure",
                                      subtitle: input.level == .beginner
                                          ? "On single-joint exercises only while you are a beginner. Never on squats or deadlifts."
                                          : "Where it is safe to stop mid-rep. Never on squats, deadlifts, lunges, or barbell presses and rows.",
                                      isOn: $extras.lastSetToFailure)
                        NoopToggleRow(title: "Drop sets",
                                      subtitle: "On the last set of single-joint exercises: take off about 20% and go on without rest.",
                                      isOn: $extras.dropSets)
                        NoopToggleRow(title: "Supersets",
                                      subtitle: "Pairs two exercises that share no muscle, so one rests while the other works.",
                                      isOn: $extras.supersets)
                        NoopToggleRow(title: "Cool-down",
                                      subtitle: "Five minutes of stretching at the end of each day.",
                                      isOn: $extras.coolDown)
                    }
                }
                VStack(alignment: .leading, spacing: 14) {
                    NoopSectionLabel("Leave out")
                    note("Tap an exercise you do not want. The next suitable one takes its place.")
                    ForEach(ProgramGenerator.choices(input), id: \.group) { part in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(NoopFitnessExercisePicker.areaName(part.group.title).noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                            NoopFlowLayout(spacing: 6) {
                                ForEach(part.exercises, id: \.id) { e in
                                    let out = extras.excluded.contains(e.id)
                                    NoopChip(title: e.title.noopLocalized, systemImage: out ? "xmark" : nil, isOn: out) {
                                        if out { extras.excluded.remove(e.id) } else { extras.excluded.insert(e.id) }
                                    }
                                    .accessibilityHint(out ? Text("Left out") : Text("In the program"))
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 28)
        }
        .noopSheetHeader { NoopSheetHeader(title: "Advanced") { dismiss() } }
    }

    private func note(_ text: String) -> some View {
        Text(text.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
            .fixedSize(horizontal: false, vertical: true)
    }

    /// What is switched on, for the builder's row; nil when everything is as it comes.
    static func summary(_ e: ProgramGenerator.Extras) -> String? {
        var parts: [String] = []
        if e.warmups != .firstLift { parts.append(e.warmups == .none ? String(localized: "No warm-up sets") : String(localized: "More warm-up sets")) }
        if e.lastSetToFailure { parts.append(String(localized: "Last set to failure")) }
        if e.dropSets { parts.append(String(localized: "Drop sets")) }
        if e.supersets { parts.append(String(localized: "Supersets")) }
        if e.coolDown { parts.append(String(localized: "Cool-down")) }
        if !e.excluded.isEmpty { parts.append(String(localized: "\(e.excluded.count) left out")) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
#endif
