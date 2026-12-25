import SwiftUI
import StrandAnalytics

/// Profile › Cycle tracking, the first time it is turned on: natural or hormonal, the last period (or "I don't
/// remember"), the usual lengths, and Apple Health. Health is asked here and nowhere else, for the cycle types only,
/// and what it holds is brought in before the sheet closes. A Settings sheet: the standard cards, no glass.
/// Opened again from Profile › Your cycle while tracking is on (`editing`): the same answers, without the last period.
struct NoopCycleSetupSheet: View {
    var editing = false
    /// Called once tracking is on, or the changes are saved.
    let started: () -> Void
    let close: () -> Void

    @Environment(AppModel.self) private var model
    @State private var mode = CycleLog.mode.rawValue
    @State private var remembers = true
    @State private var lastStart = Calendar.current.date(byAdding: .day, value: -14, to: Date()) ?? Date()
    @State private var cycleLength = CycleLog.cycleLength
    @State private var periodLength = CycleLog.periodLength
    @State private var useHealth: Bool
    @State private var starting = false

    init(editing: Bool = false, started: @escaping () -> Void, close: @escaping () -> Void) {
        self.editing = editing
        self.started = started
        self.close = close
        _useHealth = State(initialValue: editing ? CycleLog.savesToHealth : CycleHealth.available)
    }

    /// How far back the last start can be set: a longer gap is "I don't remember".
    private static let earliestStart = 90

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                Text("Aura follows your cycle from what you log and from your nights: skin temperature, resting heart rate and HRV. It all stays on this phone.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopSettingsColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, NoopSpace.xxs)

                NoopSectionLabel("Your cycle").padding(.horizontal, NoopSpace.xxs)
                NoopProfileCard {
                    VStack(alignment: .leading, spacing: NoopSpace.xs) {
                        NoopTabs(options: [("Natural", CycleLog.Mode.natural.rawValue), ("Hormonal", CycleLog.Mode.hormonal.rawValue)],
                                 selection: $mode)
                        Text(mode == CycleLog.Mode.hormonal.rawValue
                             ? LocalizedStringKey("The pill, a hormonal IUD, an implant, a ring, a patch or a shot. They even out the body's cycle signals, so Aura shows your logs and your nights without predictions.")
                             : LocalizedStringKey("No hormonal birth control. Aura learns your cycle and forecasts your next period as a window of days."))
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopSettingsColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity)
                    }
                    .padding(.vertical, NoopSpace.s)
                }

                if !editing {
                NoopSectionLabel("Last period").padding(.horizontal, NoopSpace.xxs)
                NoopProfileCard {
                    HStack(spacing: NoopSpace.s) {
                        NoopRowTitle(text: "Started on")
                        Spacer(minLength: NoopSpace.xs)
                        DatePicker("Started on", selection: $lastStart, in: Self.startRange, displayedComponents: .date)
                            .labelsHidden()
                            .datePickerStyle(.compact)
                            .disabled(!remembers)
                            .opacity(remembers ? 1 : 0.4)
                    }
                    .frame(minHeight: NoopSettingsRow.minHeight)
                    Divider().overlay(NoopHTMLColor.border)
                    HStack(spacing: NoopSpace.s) {
                        NoopRowTitle(text: "I don’t remember")
                        Spacer(minLength: NoopSpace.xs)
                        NoopSwitch(isOn: !remembers, label: String(localized: "I don’t remember")) {
                            noopWithAnimation(NoopMotion.fade) { remembers.toggle() }
                        }
                    }
                    .frame(minHeight: NoopSettingsRow.minHeight)
                }
                }

                NoopSectionLabel("Usually").padding(.horizontal, NoopSpace.xxs)
                NoopProfileCard {
                    stepper("Cycle length", value: $cycleLength, in: CycleLog.cycleLengths)
                    Divider().overlay(NoopHTMLColor.border)
                    stepper("Period length", value: $periodLength, in: CycleLog.periodLengths)
                }
                Text("A guess is fine. Aura uses your own periods once it has two.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopSettingsColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, NoopSpace.xxs)

                if CycleHealth.available {
                    NoopProfileCard {
                        HStack(spacing: NoopSpace.s) {
                            VStack(alignment: .leading, spacing: 2) {
                                NoopRowTitle(text: "Apple Health")
                                Text("Bring in the periods other apps saved, and save what you log here. Cycle data only.")
                                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopSettingsColor.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: NoopSpace.xs)
                            NoopSwitch(isOn: useHealth, label: String(localized: "Apple Health")) { useHealth.toggle() }
                        }
                        .padding(.vertical, NoopSpace.s)
                    }
                }

                NoopActionButton(title: editing ? "Save" : starting ? "Setting up…" : "Start tracking", enabled: !starting) { start() }
                    .padding(.top, NoopSpace.xs)
                Text(CyclePhaseEngine.awarenessLine.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopSettingsColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, NoopSpace.xxs)
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.bottom, NoopSpace.xl).padding(.top, NoopSpace.xs)
        }
        .scrollIndicators(.hidden)
        .noopSheetHeader { NoopSheetHeader(title: editing ? "Your cycle" : "Cycle tracking", close: close) }
        .background(NoopCanvasFill())
    }

    private static var startRange: ClosedRange<Date> {
        let now = Date()
        return (Calendar.current.date(byAdding: .day, value: -earliestStart, to: now) ?? now)...now
    }

    private func stepper(_ title: String, value: Binding<Int>, in range: ClosedRange<Int>) -> some View {
        HStack(spacing: 10) {
            NoopRowTitle(text: title)
            Spacer(minLength: 4)
            Text(String(localized: "\(value.wrappedValue) days"))
                .font(NoopHTMLFont.outfit(NoopType.body)).monospacedDigit()
                .contentTransition(.numericText(value: Double(value.wrappedValue)))
            HStack(spacing: 4) {
                Button { step(value, -1, range) } label: { Image(systemName: "minus") }
                    .accessibilityLabel(String(localized: "Fewer days"))
                Button { step(value, 1, range) } label: { Image(systemName: "plus") }
                    .accessibilityLabel(String(localized: "More days"))
            }
            .font(.system(size: 10, weight: .semibold))
            .buttonStyle(NoopA5StepButtonStyle())
        }
        .frame(minHeight: NoopSettingsRow.minHeight)
    }

    private func step(_ value: Binding<Int>, _ by: Int, _ range: ClosedRange<Int>) {
        let next = min(range.upperBound, max(range.lowerBound, value.wrappedValue + by))
        guard next != value.wrappedValue else { return }
        NoopHaptics.play(.tick)
        noopWithAnimation(NoopMotion.swap) { value.wrappedValue = next }
    }

    /// Saves the answers, logs the last start, asks Health and brings its history in, then turns tracking on.
    private func start() {
        starting = true
        NoopHaptics.play(.add)
        let defaults = UserDefaults.standard
        defaults.set(mode, forKey: CycleLog.modeKey)
        defaults.set(cycleLength, forKey: CycleLog.cycleLengthKey)
        defaults.set(periodLength, forKey: CycleLog.periodLengthKey)
        let savedBefore = CycleLog.savesToHealth
        defaults.set(useHealth, forKey: CycleLog.healthKey)
        if editing {
            Task {
                if useHealth, !savedBefore, await CycleHealth.askAccess() {
                    await CycleHealth.importHistory(repo: model.repo)
                    await CycleHealth.syncAll(repo: model.repo)
                }
                await model.refreshCycleStatus()
                started()
                // Natural or hormonal decides whether Charge allows for the luteal shift.
                await model.cycleTrackingChanged()
            }
            return
        }
        let day = remembers ? Repository.localDayKey(lastStart) : nil
        Task {
            if let day { await model.repo.setCycleEntry(item: CycleLog.periodItem, day: day, amount: nil) }
            let healthGranted = useHealth ? await CycleHealth.askAccess() : false
            if healthGranted { await CycleHealth.importHistory(repo: model.repo) }
            defaults.set(true, forKey: AppModel.cycleAwarenessKey)
            // The last start was logged before Health was asked: saved now.
            if healthGranted { await CycleHealth.syncAll(repo: model.repo) }
            NoopPageLayout.place("tile-cycle", page: "today", catalog: NoopAct2Screens.todaySections,
                                 after: [NoopTodayTile.weight.section.id, NoopTodayTile.workout.section.id])
            await model.refreshCycleStatus()
            started()
            // The recent nights scored again with the luteal shift, after the sheet has gone.
            await model.cycleTrackingChanged()
        }
    }
}
