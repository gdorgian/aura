import StrandDesign
import SwiftUI
import WhoopStore

/// Add a workout tracked elsewhere, edit a logged one, or review a detected one, in Aura's own design
/// (1 Nov 2026). The Mac app keeps `ManualWorkoutSheet`; both build the row through the same
/// `WorkoutSource` rules, so a session saves the same whichever sheet wrote it.
struct NoopManualWorkoutSheet: View {
    /// The row being edited, or nil for a new workout.
    let editing: WorkoutRow?
    /// An unsaved detector proposal uses the editor without implying an existing row.
    let reviewingSuggestion: Bool
    let onSave: (_ row: WorkoutRow, _ replacing: WorkoutRow?) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""

    @State private var sport: String
    @State private var start: Date
    @State private var end: Date
    @State private var avgHrText: String
    /// The Avg HR field as the sheet opened, to tell a typed value from the strap's figure it showed.
    private let initialAvgHrText: String
    @State private var kcalText: String
    /// The calories field as the sheet opened, to tell a typed value from the estimate it showed.
    private let initialKcalText: String
    @State private var distanceText: String

    private enum Field: Hashable { case sport, avgHr, calories, distance }
    @FocusState private var focused: Field?

    init(editing: WorkoutRow? = nil, reviewingSuggestion: Bool = false, sport: String? = nil, startingAt: Date? = nil,
         onSave: @escaping (_ row: WorkoutRow, _ replacing: WorkoutRow?) -> Void) {
        self.editing = editing
        self.reviewingSuggestion = reviewingSuggestion
        self.onSave = onSave
        // The locale-stable name: the field is saved as it reads, and a translated word would split a sport.
        _sport = State(initialValue: editing.map { WorkoutSource.editableSport($0.sport) } ?? sport ?? "")
        // A new workout is 45 minutes ending now, or starting at the chosen moment if that has already ended.
        let defaultEnd = startingAt.map { min($0.addingTimeInterval(45 * 60), Date()) } ?? Date()
        _start = State(initialValue: editing.map { Date(timeIntervalSince1970: TimeInterval($0.startTs)) }
                       ?? defaultEnd.addingTimeInterval(-45 * 60))
        _end = State(initialValue: editing.map { Date(timeIntervalSince1970: TimeInterval($0.endTs)) } ?? defaultEnd)
        let avgHrStart = editing?.avgHr.map(String.init) ?? ""
        initialAvgHrText = avgHrStart
        _avgHrText = State(initialValue: avgHrStart)
        let kcalStart = editing?.energyKcal.map { String(Int($0.rounded())) } ?? ""
        initialKcalText = kcalStart
        _kcalText = State(initialValue: kcalStart)
        let system = UnitPrefs.resolveDistance(
            system: UnitSystem(rawValue: UserDefaults.standard.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric,
            override: UserDefaults.standard.string(forKey: UnitPrefs.distanceSystemKey) ?? "")
        _distanceText = State(initialValue: editing?.distanceM.map { Self.distanceEntry($0, system: system) } ?? "")
    }

    private static func distanceEntry(_ meters: Double, system: UnitSystem) -> String {
        let km = meters / 1000
        var text = String(format: "%.2f", locale: AppLanguage.activeLocale, system == .imperial ? km * UnitFormatter.milesPerKilometer : km)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    private var title: String {
        reviewingSuggestion ? "Review activity" : editing == nil ? "Add workout" : "Edit workout"
    }
    private var subtitle: String {
        reviewingSuggestion ? "Nothing is saved until you confirm"
            : editing == nil ? "A session you tracked elsewhere" : "Adjust this session"
    }
    private var saveTitle: String { editing == nil ? "Add" : "Save" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                hero
                sportSection
                timeSection
                numbersSection
                if let note { noteRow(note, tint: NoopHTMLColor.warm) }
                if avgHrEditedNote {
                    noteRow("Avg HR is shown as typed. The HR graph, zones and Effort stay from the recorded session.",
                            tint: NoopHTMLColor.copy)
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.l)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollDismissesKeyboard(.interactively)
        .noopSheetHeader {
            NoopSheetHeader(title: title, subtitle: subtitle, closeLabel: "Cancel") { dismiss() } trailing: {
                NoopSheetAction(title: saveTitle, enabled: builtRow != nil) { save() }
            }
        }
        .keyboardDoneToolbar($focused)
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
    }

    // MARK: Hero

    /// The session as it will read: its sport's icon, its name, and its length over its clock times,
    /// in Fitness's volt, so the form below has something to fill in rather than a blank page.
    private var hero: some View {
        let name = sport.trimmingCharacters(in: .whitespaces)
        let tint = NoopHTMLColor.volt
        let fmt = AppClock.hourMinuteFormatter()
        return HStack(spacing: 14) {
            Image(systemName: name.isEmpty ? "figure.mixed.cardio" : NoopFitnessCardioLive.symbol(for: name))
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.voltInk)
                .frame(width: 54, height: 54)
                .background(Circle().fill(LinearGradient(colors: [tint, NoopHTMLColor.aqua], startPoint: .topLeading, endPoint: .bottomTrailing)))
                .shadow(color: tint.opacity(0.4), radius: 12, y: 3)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 2) {
                Text(name.isEmpty ? String(localized: "Pick a sport") : name.noopLocalized)
                    .font(NoopHTMLFont.outfit(NoopType.body + 2, weight: .regular))
                    .foregroundStyle(name.isEmpty ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.85)
                HStack(spacing: 6) {
                    Text(durationLabel.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(tint)
                        .contentTransition(.numericText())
                    Text("\(fmt.string(from: start)) – \(fmt.string(from: end))")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.copy)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(NoopThemeFade([tint.opacity(0.16), NoopHTMLColor.aqua.opacity(0.07)], from: .topLeading, to: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(tint.opacity(0.25), lineWidth: 0.5))
        .animation(.smooth(duration: 0.3), value: sport)
        .animation(.smooth(duration: 0.3), value: end)
        .accessibilityElement(children: .combine)
    }

    // MARK: Sport

    /// Recents while empty, matches while typing, nothing once the name is an exact one.
    private var suggestions: [String] {
        let trimmed = sport.trimmingCharacters(in: .whitespaces)
        if WorkoutCatalog.sport(named: sport) != nil { return [] }
        if trimmed.isEmpty {
            let recent = RecentSportsPrefs.recent()
            return Array((recent + WorkoutCatalog.matching("").map(\.name).filter { !recent.contains($0) }).prefix(8))
        }
        return Array(WorkoutCatalog.matching(sport).map(\.name).prefix(8))
    }

    private var sportSection: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel("Sport")
            TextField("", text: $sport, prompt: Text("e.g. Running").foregroundStyle(NoopQuietInk()))
                .focused($focused, equals: .sport)
                .font(NoopHTMLFont.sans(NoopType.body))
                .foregroundStyle(NoopHTMLColor.ink)
                .submitLabel(.done)
                .modifier(NoopWorkoutFieldStyle())
                .accessibilityLabel("Sport")
            if focused == .sport, !suggestions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(suggestions, id: \.self) { name in
                        Button {
                            sport = name
                            focused = nil
                        } label: {
                            Text(name.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.footnote))
                                .foregroundStyle(NoopHTMLColor.ink)
                                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                                .padding(.horizontal, NoopSpace.s)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                        .accessibilityLabel("Pick \(name)")
                    }
                }
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
            }
        }
    }

    // MARK: Time

    private var timeSection: some View {
        VStack(spacing: 0) {
            timeRow(String(localized: "point.start", defaultValue: "Start", comment: "Noun: when or where something starts, beside its end"), selection: startBinding)
            Divider().overlay(NoopHTMLColor.border)
            timeRow("End", selection: $end)
            Divider().overlay(NoopHTMLColor.border)
            HStack {
                Text("Duration")
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                Text(durationLabel.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.ink)
                Stepper("Duration", value: durationBinding, in: 1...(24 * 60), step: 5)
                    .labelsHidden()
                    .accessibilityLabel("Duration in minutes")
            }
            .frame(minHeight: 52)
        }
        .padding(.horizontal, NoopSpace.m)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func timeRow(_ label: String, selection: Binding<Date>) -> some View {
        HStack {
            Text(label.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.ink)
            Spacer()
            DatePicker(label, selection: selection, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
                .accessibilityLabel("\(label) date and time")
        }
        .frame(minHeight: 52)
    }

    // MARK: Numbers

    private var numbersSection: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            numberField("Distance", text: $distanceText, unit: distanceUnit, field: .distance)
            HStack(spacing: NoopSpace.s) {
                numberField("Avg HR", text: $avgHrText, unit: "bpm", field: .avgHr)
                numberField("Calories", text: $kcalText, unit: "kcal", field: .calories)
            }
        }
    }

    private func numberField(_ label: String, text: Binding<String>, unit: String, field: Field) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel(label)
            HStack(spacing: 6) {
                TextField("", text: text, prompt: Text("optional").foregroundStyle(NoopQuietInk()))
                    .keyboardType(field == .distance ? .decimalPad : .numberPad)
                    .focused($focused, equals: field)
                    .font(NoopHTMLFont.sans(NoopType.body))
                    .monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.ink)
                Text(unit.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
            }
            .modifier(NoopWorkoutFieldStyle())
            .accessibilityLabel("\(label) in \(unit), optional")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func noteRow(_ text: String, tint: Color) -> some View {
        Text(text.noopLocalized)
            .font(NoopHTMLFont.sans(NoopType.footnote))
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: The row

    private var distanceSystem: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceSystemRaw)
    }
    private var distanceUnit: String { UnitFormatter.distanceUnit(distanceSystem) }

    /// Moving the start keeps the length and carries the end, never past now.
    private var startBinding: Binding<Date> {
        Binding(get: { start }, set: { picked in
            let span = end.timeIntervalSince(start)
            let newStart = min(picked, Date().addingTimeInterval(-span))
            end = WorkoutSource.endAfterStartMove(oldStart: start, oldEnd: end, newStart: newStart)
            start = newStart
        })
    }

    private var durationBinding: Binding<Int> {
        Binding(get: { min(24 * 60, max(1, WorkoutSource.spanDurationMin(start: start, end: end))) },
                set: { end = WorkoutSource.endForDuration(start: start, durationMin: $0) })
    }

    private var durationLabel: String {
        let minutes = durationBinding.wrappedValue
        let h = minutes / 60, m = minutes % 60
        if h > 0 && m > 0 { return NoopDurationText.short(minutes: minutes) }
        return h > 0 ? String(localized: "\(h)h", comment: "Whole hours, e.g. 2h") : NoopDurationText.short(minutes: m)
    }

    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespaces) }
    private var avgHr: Int? { Int(trimmed(avgHrText)) }
    private var kcal: Double? { Double(trimmed(kcalText)) }
    private var distanceMeters: Double? {
        guard let value = Double(trimmed(distanceText).replacingOccurrences(of: ",", with: ".")), value >= 0 else { return nil }
        return (distanceSystem == .imperial ? value / UnitFormatter.milesPerKilometer : value) * 1000
    }

    private var builtRow: WorkoutRow? {
        if !trimmed(avgHrText).isEmpty && avgHr == nil { return nil }
        if !trimmed(kcalText).isEmpty && kcal == nil { return nil }
        if !trimmed(distanceText).isEmpty && distanceMeters == nil { return nil }
        let kcalTyped = WorkoutRow.kcalTypedAfterEdit(initialText: initialKcalText, currentText: kcalText,
                                                      wasTyped: editing?.kcalTyped)
        let avgHrTyped = WorkoutRow.avgHrTypedAfterEdit(initialText: initialAvgHrText, currentText: avgHrText,
                                                        wasTyped: editing?.avgHrTyped)
        guard let base = WorkoutSource.buildManualRowFromSpan(start: start, end: end, sport: sport, avgHr: avgHr,
                                                              energyKcal: kcal, distanceM: distanceMeters,
                                                              kcalTyped: kcalTyped,
                                                              avgHrTyped: avgHrTyped) else { return nil }
        // An edit keeps what the strap captured (max HR, strain, zones).
        return WorkoutSource.preservingCaptured(base, from: editing)
    }

    private var avgHrEditedNote: Bool {
        guard let editing, let built = builtRow else { return false }
        return (editing.strain != nil || editing.zonesJSON != nil) && built.avgHr != editing.avgHr
    }

    /// Why Add is off, by name. An empty sport says nothing: the field already asks for it.
    private var note: String? {
        guard builtRow == nil else { return nil }
        if start > Date() { return "Start can't be in the future." }
        if end <= start { return "End must be after the start." }
        if end > Date() { return "End can't be in the future." }
        if Int(end.timeIntervalSince1970) - Int(start.timeIntervalSince1970) < WorkoutSource.minManualSpanSeconds {
            return "A workout must be at least 1 minute."
        }
        if !trimmed(avgHrText).isEmpty, !(25...250).contains(avgHr ?? -1) { return "Average HR must be 25-250 bpm." }
        if !trimmed(kcalText).isEmpty, (kcal ?? -1) < 0 || (kcal ?? 0) > 20_000 { return "Calories must be 0-20,000." }
        if !trimmed(distanceText).isEmpty, (distanceMeters ?? -1) < 0 || (distanceMeters ?? 0) > 1_000_000 {
            return distanceSystem == .imperial ? "Distance must be 0-621 mi." : "Distance must be 0-1,000 km."
        }
        return trimmed(sport).isEmpty ? nil : "Check the values and try again."
    }

    private func save() {
        guard let row = builtRow else { return }
        RecentSportsPrefs.recordSelection(row.sport)
        onSave(row, editing)
        dismiss()
    }
}

private struct NoopWorkoutFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, NoopSpace.s)
            .frame(minHeight: 48)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                .strokeBorder(NoopHTMLColor.borderStrong, lineWidth: 1))
    }
}
