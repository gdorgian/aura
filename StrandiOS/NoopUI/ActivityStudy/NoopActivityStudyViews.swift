import SwiftUI
import StrandAnalytics
import WhoopStore

/// The study's line on Today and Fitness while it runs. Absent otherwise.
struct NoopActivityStudyCard: View {
    private let study = NoopActivityStudy.shared
    @Environment(AppModel.self) private var model
    @State private var open = false

    var body: some View {
        Group {
            // Stays until the study is deleted: a finished week still has an export to reach.
            if let state = study.state {
                Button { open = true } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(state.endedTs != nil ? "Activity study finished"
                                 : study.isDue ? "Your activity study is done"
                                 : String(localized: "Activity study · day \(NoopActivityStudyScreen.day(state))"))
                                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Text(state.endedTs != nil ? (state.exportedTs != nil ? "Exported. Delete it when you are done" : "Export your data")
                                 : study.isDue ? "Export your week"
                                 : state.recording != nil ? "Recording motion at 100 Hz"
                                 : NoopActivityStudyScreen.answers(state.entries.count))
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopHTMLColor.copy)
                        }
                        Spacer(minLength: 0)
                        NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                    }
                    .padding(.horizontal, NoopSpace.cardPadding).frame(minHeight: 60)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .padding(.bottom, 10)
            }
        }
        .task(id: study.isRunning) {
            await study.resume(ble: model.ble, bonded: model.live.bonded)
            if study.isDue, study.state?.promptShown == false {
                study.markPromptShown()
                open = true
            }
        }
        .sheet(isPresented: $open) { NoopActivityStudyScreen().noopSheet() }
    }
}

/// Everything about the study in one sheet: start it, answer it, export it.
struct NoopActivityStudyScreen: View {
    private let study = NoopActivityStudy.shared
    @Environment(AppModel.self) private var model
    @Environment(Repository.self) private var repo
    @Environment(\.dismiss) private var dismiss
    @State private var wear = NoopActivityStudy.wearPositions[0]
    @State private var unanswered: [WorkoutRow] = []
    @State private var reviewing: WorkoutRow?
    @State private var entrySheet: EntrySheet?
    @State private var exporting = false
    @State private var summary: NoopActivityStudyExport.Summary?
    @State private var message: String?
    @State private var confirmDelete = false
    @State private var confirmFinish = false

    private struct EntrySheet: Identifiable {
        let id = UUID()
        let entry: NoopActivityStudy.Entry
        let isNew: Bool
    }

    static func day(_ state: NoopActivityStudy.State) -> Int {
        min((Int(Date().timeIntervalSince1970) - state.startedTs) / 86_400 + 1, ActivityStudyPlan.durationDays)
    }

    static func answers(_ count: Int) -> String {
        count == 0 ? String(localized: "Nothing logged yet") : count == 1 ? String(localized: "1 answer so far") : String(localized: "\(count) answers so far")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let state = study.state {
                    if state.endedTs == nil { running(state) } else { finished(state) }
                } else {
                    intro
                }
            }
            .padding(.horizontal, 20).padding(.top, NoopSpace.s).padding(.bottom, 24)
        }
        .noopSheetHeader {
            NoopSheetHeader(title: "Activity study") { dismiss() }
        }
        .task(id: study.state?.entries.count) { await loadUnanswered() }
        .sheet(item: $entrySheet) { item in
            NoopActivityStudyEntrySheet(entry: item.entry, title: item.isNew ? "What did you do?" : "Edit answer",
                                        isNew: item.isNew) { saved in
                if item.isNew { study.add(saved) } else { study.update(saved) }
            } onDelete: {
                study.remove(item.entry)
            }
            .noopSheet()
        }
        .sheet(item: Binding(get: { reviewing.map(Reviewing.init) }, set: { reviewing = $0?.row })) { item in
            NoopActivityConfirmSheet(row: item.row) { Task { await loadUnanswered() } }.noopSheet()
        }
        .alert("Activity study", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
        .confirmationDialog("Finish the study now?", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("Finish") { Task { await study.finish(ble: model.ble) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("No new answers can be added after this. Your answers stay here to export.") }
        .confirmationDialog("Delete this study?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    if await !study.delete(ble: model.ble) { message = "The study could not be deleted. Try again." }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This removes your answers and the study's 100 Hz files. Your workouts and health data stay.") }
    }

    private struct Reviewing: Identifiable {
        let row: WorkoutRow
        var id: Int { row.startTs }
    }

    // MARK: States

    private var intro: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Teach detection what your week looks like")
                .font(NoopHTMLFont.outfit(NoopType.title3)).foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("For \(ActivityStudyPlan.durationDays) days, Aura shows each activity it spots, one at a time, and asks what it was. You add what it missed. Each answer keeps all the strap's data from 30 minutes before to 30 minutes after.")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 10) {
                NoopSectionLabel("Where you wear the strap")
                NoopFlowLayout(spacing: 8) {
                    ForEach(NoopActivityStudy.wearPositions, id: \.self) { item in
                        NoopChip(title: item, isOn: item == wear) { wear = item }
                    }
                }
            }
            Text("Everything stays on this phone. Nothing is sent unless you export it and choose where it goes.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                .fixedSize(horizontal: false, vertical: true)
            NoopActionButton(title: "Start the week", systemImage: "play.fill") {
                study.start(deviceId: model.ble.deviceId, wearPosition: wear)
            }
        }
    }

    private func running(_ state: NoopActivityStudy.State) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            progress(state)
            if study.isDue {
                Text("Your week is done. Export it, then finish the study to turn off anything it switched on.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                exportSection(state)
            }
            recordSection(state)
            NoopActionButton(title: "Add something it missed", systemImage: "plus", variant: .secondary) {
                let now = Int(Date().timeIntervalSince1970)
                entrySheet = EntrySheet(entry: .init(kind: .missed, label: "", startTs: now - 1_800, endTs: now), isNew: true)
            }
            if !unanswered.isEmpty { unansweredSection }
            answersSection(state)
            if !study.isDue { exportSection(state) }
            NoopActionButton(title: "Finish early", variant: .plain) { confirmFinish = true }
        }
    }

    private func finished(_ state: NoopActivityStudy.State) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Study finished").font(NoopHTMLFont.outfit(NoopType.title3)).foregroundStyle(NoopHTMLColor.ink)
            Text(state.entries.count == 1 ? String(localized: "1 answer") : String(localized: "\(state.entries.count) answers"))
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            exportSection(state)
            answersSection(state)
            NoopActionButton(title: "Delete this study", variant: .destructive) { confirmDelete = true }
        }
    }

    // MARK: Sections

    private func progress(_ state: NoopActivityStudy.State) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Day \(Self.day(state)) of \(ActivityStudyPlan.durationDays)")
                    .font(NoopHTMLFont.outfit(NoopType.title3)).foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
                Spacer()
                Text(Self.answers(state.entries.count))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            HStack(spacing: 4) {
                ForEach(1...ActivityStudyPlan.durationDays, id: \.self) { day in
                    Capsule().fill(day <= Self.day(state) ? NoopHTMLColor.blueLight : NoopHTMLColor.border).frame(height: 4)
                }
            }
            .accessibilityHidden(true)
        }
    }

    private func recordSection(_ state: NoopActivityStudy.State) -> some View {
        let recording = state.recording
        return VStack(alignment: .leading, spacing: 10) {
            NoopSectionLabel("100 Hz motion")
            Text(recording != nil
                 ? "Recording. It uses more strap battery and stops by itself after three hours."
                 : model.ble.isWhoop5
                 ? "Tap before an activity for the finest motion data. It uses more strap battery."
                 : "This needs a WHOOP 5/MG. The study still works without it.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            if let recording {
                NoopActionButton(title: "Stop and label", systemImage: "stop.fill", variant: .destructive) {
                    Task {
                        await study.stopRecording(ble: model.ble)
                        entrySheet = EntrySheet(entry: .init(kind: .recorded, label: "", startTs: recording.startTs,
                                                             endTs: Int(Date().timeIntervalSince1970)), isNew: true)
                    }
                }
            } else if model.ble.isWhoop5 {
                NoopActionButton(title: "Start recording", systemImage: "record.circle", variant: .secondary) {
                    if !study.startRecording(ble: model.ble, bonded: model.live.bonded) {
                        message = "The strap is not connected, or another raw capture is running."
                    }
                }
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: recording != nil)
    }

    private var unansweredSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            NoopSectionLabel("Waiting for an answer", color: NoopHTMLColor.warm)
            VStack(spacing: 0) {
                ForEach(unanswered, id: \.startTs) { row in
                    Button { reviewing = row } label: {
                        listRow(title: "Detected activity", detail: Self.when(row.startTs, row.endTs))
                    }
                    .buttonStyle(NoopPlainHitStyle())
                }
            }
            .padding(.horizontal, 14)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        }
    }

    private func answersSection(_ state: NoopActivityStudy.State) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            NoopSectionLabel("Your answers")
            if state.entries.isEmpty {
                Text("Offers appear on Today and Fitness after your strap syncs. Workouts you log this week count too.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 0) {
                    ForEach(state.entries.sorted { $0.startTs > $1.startTs }) { entry in
                        Button {
                            entrySheet = EntrySheet(entry: entry, isNew: false)
                        } label: {
                            listRow(title: entry.label.isEmpty ? "Needs a label" : entry.label,
                                    detail: Self.kind(entry.kind) + " · " + Self.when(entry.startTs, entry.endTs))
                        }
                        .buttonStyle(NoopPlainHitStyle())
                        .disabled(state.endedTs != nil)
                    }
                }
                .padding(.horizontal, 14)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            }
        }
    }

    private func exportSection(_ state: NoopActivityStudy.State) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            NoopActionButton(title: exporting ? "Preparing export…" : "Export my data",
                             systemImage: "square.and.arrow.up",
                             variant: study.isDue || state.endedTs != nil ? .primary : .secondary,
                             enabled: !exporting) {
                exporting = true
                Task {
                    summary = await NoopActivityStudyExport.run(study: study, model: model, repo: repo)
                    if summary == nil { message = "The export could not be created or shared." }
                    exporting = false
                }
            }
            Text("A ZIP of your answers and sensor data. No name, strap ID or location, but real dates and times. You choose where it goes.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                .fixedSize(horizontal: false, vertical: true)
            if let summary {
                Text(Self.result(summary))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func listRow(title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Text(detail.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
        }
        .padding(.vertical, 10).frame(minHeight: 56).contentShape(Rectangle())
    }

    // MARK: Data and wording

    private func loadUnanswered() async {
        guard let state = study.state, state.endedTs == nil else { unanswered = []; return }
        unanswered = await repo.workoutRows(days: 14)
            .filter { row in
                row.endTs >= state.startedTs && WorkoutSource.classify(row.source) == .detected
                    && (row.sport.isEmpty || row.sport.lowercased() == "detected")
            }
            .sorted { $0.startTs > $1.startTs }
    }

    private static func kind(_ kind: NoopActivityStudy.EntryKind) -> String {
        switch kind {
        case .offerConfirmed: "Confirmed"
        case .offerRejected: "Not an activity"
        case .missed: "Missed"
        case .recorded: "Recorded"
        }
    }

    private static func when(_ start: Int, _ end: Int) -> String {
        let from = Date(timeIntervalSince1970: TimeInterval(start))
        let to = Date(timeIntervalSince1970: TimeInterval(end))
        return from.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            + ", \(AppClock.hourMinuteFormatter().string(from: from))–\(AppClock.hourMinuteFormatter().string(from: to))"
    }

    private static func result(_ summary: NoopActivityStudyExport.Summary) -> String {
        let minutes = summary.unrecordedImuSeconds / 60
        let strap = summary.labels == 0 ? "Nothing to check about 100 Hz data yet."
            : minutes > 0 ? String(localized: "The strap kept \(minutes) min of 100 Hz data you did not ask for.")
            : String(localized: "No 100 Hz data arrived without a recording so far.")
        let answers = summary.labels == 1 ? String(localized: "1 answer") : String(localized: "\(summary.labels) answers")
        let controls = summary.controls == 1 ? String(localized: "1 everyday window") : String(localized: "\(summary.controls) everyday windows")
        return String(localized: "\(answers) and \(controls). \(strap)")
    }
}

/// One answer: what it was and when. Saved only to the study; it never creates or changes a workout.
struct NoopActivityStudyEntrySheet: View {
    @State private var entry: NoopActivityStudy.Entry
    @State private var start: Date
    @State private var end: Date
    let title: String
    let isNew: Bool
    let onSave: (NoopActivityStudy.Entry) -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    static let choices = ["Strength", "Running", "Walking", "Cycling", "Swimming", "HIIT", "Yoga", "Stairs",
                          "Housework", "Driving", "Riding a scooter", "Sauna", "Stress", "Nothing in particular"]

    init(entry: NoopActivityStudy.Entry, title: String, isNew: Bool,
         onSave: @escaping (NoopActivityStudy.Entry) -> Void, onDelete: @escaping () -> Void = {}) {
        _entry = State(initialValue: entry)
        _start = State(initialValue: Date(timeIntervalSince1970: TimeInterval(entry.startTs)))
        _end = State(initialValue: Date(timeIntervalSince1970: TimeInterval(entry.endTs)))
        self.title = title
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
    }

    private var label: String { entry.label.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !label.isEmpty && end > start }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("What was it?", text: $entry.label)
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .padding(.horizontal, 14).frame(minHeight: 48)
                        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    NoopFlowLayout(spacing: 8) {
                        ForEach(Self.choices, id: \.self) { item in
                            NoopChip(title: item, isOn: item.caseInsensitiveCompare(label) == .orderedSame) { entry.label = item }
                        }
                    }
                }
                VStack(spacing: 0) {
                    timeRow("Started", $start)
                    Divider().overlay(NoopHTMLColor.border)
                    timeRow("Ended", $end)
                }
                .padding(.horizontal, 14)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                if end <= start {
                    Text("The end has to come after the start.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopPageInk(NoopHTMLColor.red))
                }
                TextField("Anything worth knowing (optional)", text: $entry.note, axis: .vertical)
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .padding(14)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                NoopActionButton(title: "Save", enabled: canSave) {
                    entry.label = label
                    entry.startTs = Int(start.timeIntervalSince1970)
                    entry.endTs = Int(end.timeIntervalSince1970)
                    onSave(entry)
                    dismiss()
                }
                if !isNew {
                    NoopActionButton(title: "Delete answer", variant: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, NoopSpace.s).padding(.bottom, 24)
        }
        .noopSheetHeader {
            NoopSheetHeader(title: title, closeLabel: "Cancel") { dismiss() }
        }
    }

    private func timeRow(_ title: String, _ date: Binding<Date>) -> some View {
        HStack {
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
            Spacer()
            DatePicker("", selection: date, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                .labelsHidden().tint(NoopHTMLColor.volt)
        }
        .frame(minHeight: 52)
    }
}
