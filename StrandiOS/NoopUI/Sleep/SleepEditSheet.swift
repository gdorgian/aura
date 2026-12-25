import Foundation
import SwiftUI
import StrandDesign
import StrandAnalytics

extension String {
    /// A stored "HH:mm" in the wearer's own clock (12- or 24-hour, as `AppClock` decides).
    /// Anything that is not a clock is returned unchanged.
    var noopClock: String {
        let parts = split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
              (0..<24).contains(h), (0..<60).contains(m),
              let date = Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date()) else { return self }
        return AppClock.hourMinute(date)
    }
}

extension NoopRestRecord.EditTarget: Identifiable {
    var id: Int { detectedStartTs }
}

/// Correct a night: the time in bed, when sleep began and ended, and the stage minutes between, or delete a
/// night the strap misread. A night whose in-bed time alone changed is staged again from the strap; one
/// whose sleep times or stages were set keeps them as typed. Either way the day is re-scored.
struct NoopSleepEditSheet: View {
    let edit: NoopRestRecord.EditTarget

    @Environment(Repository.self) private var repo
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var bed: Date
    @State private var wake: Date
    @State private var fell: Date
    @State private var woke: Date
    /// Light, deep and REM minutes; awake is what is left of the asleep window.
    @State private var light: Double
    @State private var deep: Double
    @State private var rem: Double
    @State private var stagesTouched = false
    @State private var working = false
    @State private var saveFailed = false
    @State private var confirmDelete = false
    @State private var confirmReset = false
    /// The stored night's stages, decoded once; they prefill the minutes for any asleep window.
    private let template: [StageSegment]
    private let fellAtOpen: Date
    private let wokeAtOpen: Date

    init(edit: NoopRestRecord.EditTarget) {
        self.edit = edit
        template = AnalyticsEngine.decodeStages(edit.stagesJSON)
        let bounds = SleepNightEdit.sleepBounds(template)
        let fellTs = min(max(bounds?.fellAsleep ?? edit.bedTs, edit.bedTs), edit.wakeTs)
        let wokeTs = min(max(bounds?.wokeUp ?? edit.wakeTs, fellTs), edit.wakeTs)
        fellAtOpen = Date(timeIntervalSince1970: TimeInterval(fellTs))
        wokeAtOpen = Date(timeIntervalSince1970: TimeInterval(wokeTs))
        _bed = State(initialValue: Date(timeIntervalSince1970: TimeInterval(edit.bedTs)))
        _wake = State(initialValue: Date(timeIntervalSince1970: TimeInterval(edit.wakeTs)))
        _fell = State(initialValue: fellAtOpen)
        _woke = State(initialValue: wokeAtOpen)
        // An imported night has minutes but no timeline.
        let m = template.isEmpty
            ? (SleepStageTotals.minutes(fromStagesJSON: edit.stagesJSON) ?? .init())
            : SleepNightEdit.minutes(in: template, from: fellTs, to: wokeTs)
        _light = State(initialValue: m.light)
        _deep = State(initialValue: m.deep)
        _rem = State(initialValue: m.rem)
    }

    private var asleepWindowMin: Double { max(0, woke.timeIntervalSince(fell) / 60) }
    private var awake: Double { asleepWindowMin - light - deep - rem }
    private var asleepTouched: Bool { fell != fellAtOpen || woke != wokeAtOpen }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                window(top: ("In bed", "bed.double.fill", Self.asleep, $bed),
                       bottom: ("Out of bed", "figure.walk", Self.awake, $wake),
                       minutes: wake.timeIntervalSince(bed) / 60, label: "in bed", problem: bedProblem)
                window(top: ("Fell asleep", "moon.stars.fill", Self.asleep, $fell),
                       bottom: ("Woke up", "sun.horizon.fill", Self.awake, $woke),
                       minutes: light + deep + rem, label: "asleep", problem: asleepProblem)
                stages
                Text("Change only the time in bed on a night you have not edited and Aura fits the stages to the new times. Times asleep and stage minutes you set are kept as you set them. The day is re-scored.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
                NoopActionButton(title: working ? "Saving…" : "Save", enabled: valid && !working) {
                    Task { await save() }
                }
                .environment(\.noopAccent, NoopAccent.of(Self.asleep))
                if edit.userEdited {
                    VStack(alignment: .leading, spacing: NoopSpace.xs) {
                        NoopActionButton(title: "Reset to measured", systemImage: "arrow.uturn.backward",
                                         variant: .secondary, enabled: !working) {
                            confirmReset = true
                        }
                        Text("Edited. Reset brings back the night as it was measured.")
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                // Couch time or lying awake read as sleep: one tap marks it awake. Nothing is deleted, the day
                // is re-scored, and it comes back from Settings > Sleep > Deleted sleep (4 Nov 2026).
                VStack(alignment: .leading, spacing: NoopSpace.xs) {
                    NoopActionButton(title: "This wasn't sleep", systemImage: "sofa", variant: .secondary, enabled: !working) {
                        Task { await markNotSleep() }
                    }
                    Text("On the couch or lying awake? Aura counts this time as awake and learns from it. Bring it back any time in Settings › Sleep › Deleted sleep.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                        .fixedSize(horizontal: false, vertical: true)
                }
                NoopActionButton(title: "Delete this night", variant: .destructive, enabled: !working) {
                    confirmDelete = true
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .noopSheetHeader {
            NoopSheetHeader(title: "Edit sleep", closeLabel: "Cancel") { dismiss() }
        }
        .onChange(of: fell) { restage() }
        .onChange(of: woke) { restage() }
        .confirmationDialog("Delete this night?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await delete() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It will not be detected again, and the day is re-scored without it.") }
        .alert("Your change was not saved", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: { Text("A sync may have updated this night. Close this page, open the night again and make the change once more.") }
        .confirmationDialog("Reset to measured?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { Task { await reset() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your changes to this night are removed, and the day is re-scored.") }
    }

    /// The night's two colours: the indigo of falling asleep and the dawn of waking.
    private static let asleep = Color(hex: 0x6F7FE8)
    private static let awake = NoopHTMLColor.warm

    private var valid: Bool { bedProblem == nil && asleepProblem == nil }

    /// Why Save is off, in words, so a dim button is never a puzzle.
    private var bedProblem: String? {
        let span = wake.timeIntervalSince(bed)
        if wake > Date() { return String(localized: "Getting up can't be in the future.") }
        if span < 20 * 60 { return String(localized: "A night needs at least 20 minutes.") }
        if span > 20 * 3600 { return String(localized: "That's longer than 20 hours.") }
        return nil
    }

    private var asleepProblem: String? {
        if fell < bed || woke > wake { return String(localized: "Sleep has to sit inside the time in bed.") }
        if woke <= fell { return String(localized: "Waking has to come after falling asleep.") }
        if light + deep + rem <= 0 { return String(localized: "Give the night some sleep.") }
        if awake < -0.5 {
            return String(localized: "The stages are \(NoopRestRecord.duration(-awake)) longer than the time asleep.")
        }
        return nil
    }

    /// Until a stage is set by hand, the minutes follow the asleep window over the stored stages.
    private func restage() {
        guard !stagesTouched, !template.isEmpty else { return }
        let m = SleepNightEdit.minutes(in: template, from: Int(fell.timeIntervalSince1970),
                                       to: Int(woke.timeIntervalSince1970))
        light = m.light; deep = m.deep; rem = m.rem
    }

    /// Two times and the span between them, as a short timeline.
    private func window(top: (String, String, Color, Binding<Date>), bottom: (String, String, Color, Binding<Date>),
                        minutes: Double, label: String, problem: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            timeRow(top.0, symbol: top.1, color: top.2, top.3)
            HStack(spacing: 14) {
                Capsule()
                    .fill(LinearGradient(colors: [top.2, NoopHTMLColor.aqua, bottom.2], startPoint: .top, endPoint: .bottom))
                    .frame(width: 3, height: 54)
                    .padding(.leading, 19)
                VStack(alignment: .leading, spacing: 0) {
                    Text(minutes > 0 ? NoopRestRecord.duration(minutes) : "—")
                        .font(NoopHTMLFont.outfit(NoopType.title2, weight: .light))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(problem ?? label.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: problem == nil ? .regular : .semibold))
                        .foregroundStyle(problem == nil ? NoopHTMLColor.copy : NoopHTMLColor.warm)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            timeRow(bottom.0, symbol: bottom.1, color: bottom.2, bottom.3)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [Self.asleep.opacity(0.20), NoopHTMLColor.aqua.opacity(0.06), Self.awake.opacity(0.12)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Self.asleep.opacity(0.25), lineWidth: 0.5))
        .animation(.smooth(duration: 0.3), value: minutes)
    }

    /// Light, deep and REM in five-minute steps; awake is the rest of the time asleep, so the four always
    /// add up to it.
    private var stages: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel("Stages")
            stageRow("Light", color: NoopTodayNightCard.stageColors[1], $light)
            stageRow("Deep", color: NoopTodayNightCard.stageColors[3], $deep)
            stageRow("REM", color: NoopTodayNightCard.stageColors[2], $rem)
            HStack(spacing: NoopSpace.s) {
                Image(systemName: "circle.fill").font(NoopHTMLFont.sans(NoopType.eyebrow))
                    .foregroundStyle(NoopTodayNightCard.stageColors[0])
                VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                    Text("Awake").font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                    Text("The rest of the time asleep")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                }
                Spacer(minLength: 0)
                Text(NoopRestRecord.duration(max(0, awake)))
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(awake < -0.5 ? NoopHTMLColor.warm : NoopHTMLColor.ink)
                    .monospacedDigit()
            }
        }
    }

    private func stageRow(_ name: String, color: Color, _ minutes: Binding<Double>) -> some View {
        HStack(spacing: NoopSpace.s) {
            Image(systemName: "circle.fill").font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(color)
            Text(name.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
            Spacer(minLength: 0)
            Text(NoopRestRecord.duration(minutes.wrappedValue))
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .monospacedDigit()
                .contentTransition(.numericText())
            NoopIconButton(systemImage: "minus", size: .small, label: String(localized: "Less \(name.noopLocalized)")) {
                stagesTouched = true
                minutes.wrappedValue = max(0, minutes.wrappedValue - 5)
            }
            NoopIconButton(systemImage: "plus", size: .small, label: String(localized: "More \(name.noopLocalized)")) {
                stagesTouched = true
                minutes.wrappedValue += max(0, min(5, awake))
            }
        }
    }

    private func timeRow(_ label: String, symbol: String, color: Color, _ date: Binding<Date>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Circle().fill(color))
                .shadow(color: color.opacity(0.45), radius: 10, y: 2)
            VStack(alignment: .leading, spacing: 4) {
                Text(label.noopLocalized.noopCaps)
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                    .noopCapsTracking(1.3)
                    .foregroundStyle(color)
                DatePicker("", selection: date, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .tint(color)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 64)
    }

    private func save() async {
        working = true
        // Sleep times and stages go along when set here, and always on an edited night, so a later in-bed
        // change keeps them. An in-bed change alone on a measured night re-stages from the strap as before.
        let keepStages = stagesTouched || edit.userEdited
        let setAsleep = asleepTouched || keepStages
        let saved = await repo.editSleepTimes(detectedStartTs: edit.detectedStartTs, oldEndTs: edit.wakeTs,
                                              storedStagesJSON: edit.stagesJSON,
                                              newStartTs: Int(bed.timeIntervalSince1970), newEndTs: Int(wake.timeIntervalSince1970),
                                              fellAsleep: setAsleep ? Int(fell.timeIntervalSince1970) : nil,
                                              wokeUp: setAsleep ? Int(woke.timeIntervalSince1970) : nil,
                                              stageMinutes: keepStages
                                                  ? SleepStageTotals.Minutes(awake: max(0, awake), light: light, deep: deep, rem: rem) : nil)
        await finish(saved: saved)
    }

    private func reset() async {
        working = true
        let saved = await repo.resetSleepEdit(detectedStartTs: edit.detectedStartTs, endTs: edit.wakeTs)
        await finish(saved: saved)
    }

    /// Closes after a write that landed. One that did not keeps the page open, with what was typed, and says so.
    private func finish(saved: Bool) async {
        guard saved else {
            working = false
            saveFailed = true
            return
        }
        await rescoreAfterClose()
    }

    private func markNotSleep() async {
        working = true
        NoopHaptics.play(.tick)
        await repo.markNotSleep(start: edit.detectedStartTs, end: edit.wakeTs, source: "sleep")
        NoopHaptics.play(.save)
        await rescoreAfterClose()
    }

    private func delete() async {
        working = true
        await repo.deleteSleepSession(detectedStartTs: edit.detectedStartTs, endTs: edit.wakeTs)
        await rescoreAfterClose()
    }

    /// Closes once the write has landed, then re-scores behind it, as the activity sheet does: a forced
    /// rescore can take many seconds. The caller's Task is not the view's, so it runs on after the close.
    private func rescoreAfterClose() async {
        dismiss()
        await model.intelligence.analyzeRecent()
        await repo.refresh(changedSince: min(bed, Date(timeIntervalSince1970: TimeInterval(edit.detectedStartTs))))
    }
}
