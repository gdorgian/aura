import SwiftUI
import Charts
import WhoopStore
import StrandAnalytics

// MARK: - Your nutrition goal
//
// One choice up top (lose, keep, gain, recomp), the goal weight and how fast; everything else follows and is
// shown, not hidden. The maintenance line says where it came from: the strap's measured days, or the formula
// until there are enough of them. The forecast says when the goal weight comes, as a range
// (`WeightPlanForecast`), and the goal weight is the same one Svea's body-weight goal holds.

struct NoopNutritionGoalsSheet: View {
    let targets: NutritionTargets
    let weightKg: Double
    /// The aim a Maintenance tile asked for, read once as the sheet opens, so the sheet's checks and goal weight
    /// follow it.
    @MainActor static var pendingAim: NutritionGoals.Aim?

    @Environment(\.dismiss) private var dismiss
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @State private var goals = NutritionGoals.load()
    @State private var ownGoal = false
    @State private var ownText = ""
    /// The smoothed weight now and its last eight weeks, once read: what the plan starts from and draws.
    @State private var trendKg: Double?
    @State private var history: [(date: Date, value: Double)] = []
    /// The goal weight was filled in for the wearer, not chosen: it follows the trend once that is read.
    @State private var goalIsDefault = false
    @State private var planningFast = false

    private var units: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }
    private var nowKg: Double { trendKg ?? weightKg }
    private var allowsDeficit: Bool {
        WeightPlanForecast.allowsDeficit(weightKg: nowKg, heightCm: profile.heightCm, ageYears: profile.age)
    }
    private static let losePaces = [0.0025, 0.005, 0.0075, 0.01]
    private static let gainPaces = [0.001, 0.0025, 0.005]

    private var preview: NutritionTargets {
        var g = goals
        g.calorieOverride = ownGoal ? Double(ownText.filter(\.isNumber)).flatMap { $0 >= 800 ? $0 : nil } : nil
        return NutritionTargets.make(goals: g, burned: [], bmr24h: nil, weightKg: nowKg, allowsDeficit: allowsDeficit)
            .with(maintenance: targets.maintenance, goals: g, weightKg: nowKg, allowsDeficit: allowsDeficit)
    }

    private var forecast: WeightPlanForecast.Forecast? {
        guard goals.aim == .lose || goals.aim == .gain, goals.aim != .lose || allowsDeficit,
              let goal = goals.goalWeightKg, let pace = goals.paceFraction,
              goals.aim == .lose ? goal < nowKg : goal > nowKg else { return nil }
        return WeightPlanForecast.forecast(startKg: nowKg, goalKg: goal, fractionPerWeek: pace,
                                           maintenanceKcal: targets.maintenance.kcal,
                                           breaks: goals.aim == .lose ? (goals.breaks ?? .off).pattern : nil,
                                           planDay: planDay)
    }

    /// How far into the break pattern today is: from the saved start when the pattern is unchanged, else today.
    private var planDay: Int {
        let saved = NutritionGoals.load()
        guard saved.breaks == goals.breaks, let start = saved.planStart,
              let n = NutritionGoals.days(from: start, to: Repository.localDayKey(Date())) else { return 0 }
        return max(0, n)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                // One number up top and the choices as a calm list, each choice's reasons inside it (four open rows
                // of chips with a note under each were hard on the eyes).
                resultCard.noopSheetEntrance(0)
                aimSection.noopSheetEntrance(1)
                if goals.aim == .lose || goals.aim == .gain { planSection.noopSheetEntrance(2) }
                choicesList.noopSheetEntrance(3)
                if ownGoal {
                    TextField("", text: $ownText, prompt: Text("e.g. 2200").foregroundStyle(NoopQuietInk()))
                        .keyboardType(.numberPad)
                        .font(NoopHTMLFont.sans(NoopType.body))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .padding(.horizontal, NoopSpace.s)
                        .frame(minHeight: 52)
                        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                Text("Not medical advice. Under 1,200 kcal a day, talk to a doctor or dietitian first.".noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        // The number pad has no return key; dragging the form down is the way out.
        .scrollDismissesKeyboard(.interactively)
        .noopSheetHeader {
            NoopSheetHeader(title: "Your goal", closeLabel: "Cancel") { dismiss() } trailing: {
                NoopSheetAction(title: "Save") { save() }
            }
        }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
        .noopAnimation(NoopMotion.reveal, value: ownGoal)
        .onAppear {
            if let aim = Self.pendingAim { Self.pendingAim = nil; if aim != goals.aim { goals.aim = aim } }
            ownGoal = goals.calorieOverride != nil
            ownText = goals.calorieOverride.map { String(Int($0)) } ?? ""
            if let shared = CoachGoalStore.shared.activeGoal(for: .weight)?.target, shared > 0 { goals.goalWeightKg = shared }
            if goals.paceFraction == nil, goals.aim == .lose || goals.aim == .gain {
                // An older save's kcal pace, as the nearest share of body weight a week.
                let share = goals.pace * 7 / WeightPlanForecast.kcalPerKg / max(40, weightKg)
                let options = goals.aim == .lose ? Self.losePaces : Self.gainPaces
                goals.paceFraction = options.min { abs($0 - share) < abs($1 - share) }
            }
            if goals.goalWeightKg == nil, goals.aim == .lose || goals.aim == .gain {
                goals.goalWeightKg = Self.roundedGoal(weightKg * (goals.aim == .lose ? 0.95 : 1.03), units: units)
                goalIsDefault = true
            }
        }
        .task { await readTrend() }
    }

    private func readTrend() async {
        guard let store = await repo.storeHandle() else { return }
        let logged = (try? await store.bodyMeasurements(deviceId: repo.deviceId)) ?? []
        let rows = await NoopFitnessBodyScreen.mergingHealth(logged, store: store)
        let samples = rows.filter { $0.kind == .weight }.map { (date: Date(timeIntervalSince1970: TimeInterval($0.ts)), value: $0.value) }
        guard let summary = WeightTrendSummary.summarize(samples) else { return }
        let since = Date().addingTimeInterval(-56 * 86_400)
        trendKg = summary.trendKg
        history = WeightTrendSummary.smoothedSeries(samples).filter { $0.date >= since }
        if goalIsDefault, goals.aim == .lose || goals.aim == .gain {
            goals.goalWeightKg = Self.roundedGoal(summary.trendKg * (goals.aim == .lose ? 0.95 : 1.03), units: units)
        }
    }

    /// Where the burn comes from: the Maintenance card's figure, said the same way.
    private var basis: String {
        guard let m = targets.maintenance.model else {
            return targets.maintenance.measured
                ? String(localized: "Measured by your device, the average of your last \(targets.maintenance.days) days.")
                : String(localized: "Estimated from your profile until your device has \(NutritionTargets.minMeasuredDays) full days.")
        }
        switch (m.stage, m.start) {
        case (.starting, .strap): return String(localized: "From the burn your device has measured so far, until your food and weight can measure it.")
        case (.starting, .profile): return String(localized: "A first guess from your age, height and weight, until your food and weight can measure it.")
        case (.learning, _): return String(localized: "Moving from a first guess to what \(m.intakeDays) days of food and \(m.weighIns) weigh-ins show.")
        case (.measured, _): return String(localized: "Measured from \(m.intakeDays) days of food and \(m.weighIns) weigh-ins over eight weeks.")
        }
    }

    private var aimSection: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel("Your aim")
            NoopTabs(options: [(String(localized: "Lose"), NutritionGoals.Aim.lose), (String(localized: "aim.keep", defaultValue: "Keep", comment: "Nutrition aim: keep your weight, maintenance"), .keep),
                               (String(localized: "Gain"), .gain), (String(localized: "Recomp"), .recomp)], selection: $goals.aim)
            if goals.aim == .recomp {
                caption(String(localized: "Eat at maintenance with more protein: your weight holds while muscle goes up and fat comes down. It works with strength training at least 3 days a week."))
            } else if goals.aim == .lose, !allowsDeficit {
                caption(String(localized: "Aura plans no deficit for anyone under 18 or with a BMI under 18.5. Talk to a doctor or dietitian about losing weight."))
            }
        }
        .noopAnimation(NoopMotion.reveal, value: goals.aim)
        .sensoryFeedback(.selection, trigger: goals.aim)
        .onChange(of: goals.aim) { _, aim in
            if aim == .recomp, goals.proteinPerKg < 2 { goals.proteinPerKg = 2.0 }
            guard aim == .lose || aim == .gain else { return }
            let options = aim == .lose ? Self.losePaces : Self.gainPaces
            if goals.paceFraction.map({ !options.contains($0) }) ?? true { goals.paceFraction = options[1] }
            let wrongSide = goals.goalWeightKg.map { aim == .lose ? $0 >= nowKg : $0 <= nowKg } ?? true
            if wrongSide {
                goals.goalWeightKg = Self.roundedGoal(nowKg * (aim == .lose ? 0.95 : 1.03), units: units)
                goalIsDefault = true
            }
        }
    }

    /// The goal weight, the pace and where they lead.
    @ViewBuilder private var planSection: some View {
        if goals.aim == .gain || allowsDeficit {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                goalWeightRow
                paceRow
                if goals.aim == .lose { breaksRow }
                forecastCard
            }
        }
    }

    private var goalWeightRow: some View {
        let goal = goals.goalWeightKg ?? nowKg
        let step = units == .imperial ? 1 / UnitFormatter.poundsPerKilogram : 0.5
        return VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel("Goal weight")
            HStack(spacing: NoopSpace.s) {
                NoopIconButton(systemImage: "minus", size: .medium, label: "Lower the goal weight") {
                    goals.goalWeightKg = max(30, goal - step)
                    goalIsDefault = false
                }
                VStack(spacing: 2) {
                    Text(UnitFormatter.massFromKilograms(goal, system: units))
                        .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: goal))
                    Text(String(localized: "Now \(UnitFormatter.massFromKilograms(nowKg, system: units))\(trendKg == nil ? "" : String(localized: ", your trend"))"))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
                .frame(maxWidth: .infinity)
                .noopAnimation(NoopMotion.quick, value: goal)
                NoopIconButton(systemImage: "plus", size: .medium, label: "Raise the goal weight") {
                    goals.goalWeightKg = min(300, goal + step)
                    goalIsDefault = false
                }
            }
            .sensoryFeedback(.selection, trigger: goals.goalWeightKg)
            if goals.aim == .lose ? goal >= nowKg : goal <= nowKg {
                caption(goals.aim == .lose ? String(localized: "Set it below your weight now to lose toward it.")
                                           : String(localized: "Set it above your weight now to gain toward it."))
            }
        }
    }

    private var paceRow: some View {
        let options = goals.aim == .lose ? Self.losePaces : Self.gainPaces
        let pace = goals.paceFraction ?? options[1]
        let kgWeek = pace * nowKg
        let kcal = WeightPlanForecast.dailyShift(fractionPerWeek: pace, weightKg: nowKg)
        return VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel("Pace a week")
            HStack(spacing: NoopSpace.xs) {
                ForEach(options, id: \.self) { option in
                    NoopChip(title: (option * 100).formatted(.number.precision(.fractionLength(0...2))) + " %",
                             isOn: abs(pace - option) < 1e-9) { goals.paceFraction = option }
                }
            }
            caption(String(localized: "About \(UnitFormatter.massFromKilograms(kgWeek, system: units)) a week · \(goals.aim == .lose ? "−" : "+")\(Int((kcal / 10).rounded() * 10).formatted()) kcal a day"))
            if goals.aim == .lose, pace >= 0.0075 {
                caption(String(localized: "A fast pace makes muscle harder to keep. Keep protein high and keep lifting."))
            } else if goals.aim == .gain {
                caption(String(localized: "Gains go further as muscle with strength training."))
            }
        }
    }

    /// Diet breaks while losing, as the two trials ran them.
    private var breaksRow: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel("Diet breaks")
            HStack(spacing: NoopSpace.xs) {
                ForEach([(NutritionGoals.Breaks.off, String(localized: "Off")), (.threeOne, "3 + 1"), (.twoTwo, "2 + 2")], id: \.0) { b, title in
                    NoopChip(title: title, isOn: (goals.breaks ?? .off) == b) { goals.breaks = b }
                }
            }
            switch goals.breaks ?? .off {
            case .off: EmptyView()
            case .threeOne:
                caption(String(localized: "Three weeks in deficit, then one at maintenance. The same fat loss as dieting straight through, with less hunger (ICECAP trial, 2021)."))
            case .twoTwo:
                caption(String(localized: "Two weeks in deficit, then two at maintenance. More fat lost in men with obesity, over twice the time (MATADOR trial, 2018)."))
            }
        }
        .noopAnimation(NoopMotion.reveal, value: goals.breaks)
        .sensoryFeedback(.selection, trigger: goals.breaks)
    }

    @ViewBuilder private var forecastCard: some View {
        if let f = forecast {
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                if let days = f.days {
                    NoopSectionLabel("Goal around")
                    Text(Self.day(days).formatted(.dateTime.day().month(.abbreviated).year()))
                        .font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .contentTransition(.numericText())
                    if let fast = f.fastestDays {
                        caption(f.slowestDays.map {
                            String(localized: "Between \(Self.day(fast).formatted(.dateTime.day().month(.abbreviated))) and \(Self.day($0).formatted(.dateTime.day().month(.abbreviated).year())), if you follow it")
                        } ?? String(localized: "From \(Self.day(fast).formatted(.dateTime.day().month(.abbreviated).year())), if you follow it"))
                    }
                    forecastChart(f).frame(height: 120).padding(.vertical, NoopSpace.xs)
                    caption(String(localized: "Then you hold at about \(Int(f.holdKcal).formatted()) kcal a day."))
                } else {
                    caption(String(localized: "At this pace the goal is more than two years away. A faster pace or a closer goal brings it in."))
                }
                if f.floorLimited {
                    caption(String(localized: "Slowed so you never eat under 1,200 kcal a day."))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(NoopSpace.cardPadding)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .noopAnimation(NoopMotion.quick, value: f.days)
        }
    }

    /// The last eight weeks of the trend, then the plan's path to the goal inside its band.
    private func forecastChart(_ f: WeightPlanForecast.Forecast) -> some View {
        // The band runs to the slow edge: past the fast edge's arrival, that side sits at the goal.
        let goalKg = f.path.last?.kg ?? 0
        let band = f.slowPath.enumerated().map { i, slow in
            let fast = f.fastPath.indices.contains(i) ? f.fastPath[i].kg : goalKg
            return (date: Self.day(slow.day), low: min(fast, slow.kg), high: max(fast, slow.kg))
        }
        let display: (Double) -> Double = { units == .imperial ? UnitFormatter.kgToPounds($0) : $0 }
        return Chart {
            ForEach(band, id: \.date) { p in
                AreaMark(x: .value("Day", p.date), yStart: .value("Low", display(p.low)), yEnd: .value("High", display(p.high)))
                    .foregroundStyle(NoopHTMLColor.green.opacity(0.16))
            }
            ForEach(history, id: \.date) { p in
                LineMark(x: .value("Day", p.date), y: .value("Weight", display(p.value)), series: .value("Line", "trend"))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
            }
            ForEach(f.path, id: \.day) { p in
                LineMark(x: .value("Day", Self.day(p.day)), y: .value("Weight", display(p.kg)), series: .value("Line", "plan"))
                    .foregroundStyle(NoopHTMLColor.green)
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 3]))
            }
            if let goal = goals.goalWeightKg {
                RuleMark(y: .value("Goal", display(goal)))
                    .foregroundStyle(NoopQuietInk())
                    .lineStyle(StrokeStyle(lineWidth: 0.5))
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
        .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
        .noopChartVoice(String(localized: "Weight and your plan")) {
            let said: (Double) -> String = { "\(LiftFormat.shown($0)) \(UnitFormatter.massUnit(units).noopLocalized)" }
            var voice = NoopChartVoice(title: String(localized: "Weight and your plan"),
                                       dated: history.map { ($0.date, display($0.value)) } + f.path.map { (Self.day($0.day), display($0.kg)) },
                                       usual: goals.goalWeightKg.map { String(localized: "Goal \(said(display($0)))") }, value: said)
            // The line ends in the plan, not in a reading.
            voice.saysLatest = false
            voice.saysTrend = false
            if let now = history.last { voice.notes.append(String(localized: "Now \(said(display(now.value)))")) }
            if let end = f.path.last {
                voice.notes.append(String(localized: "The plan reaches \(said(display(end.kg))) on \(Self.day(end.day).formatted(date: .long, time: .omitted))"))
            }
            return voice
        }
    }

    /// `text` arrives translated; most captions carry a number.
    private func caption(_ text: String) -> some View {
        Text(text)
            .font(NoopHTMLFont.sans(NoopType.caption))
            .foregroundStyle(NoopHTMLColor.copy)
            .fixedSize(horizontal: false, vertical: true)
    }

    private static func day(_ offset: Int) -> Date { Date().addingTimeInterval(TimeInterval(offset) * 86_400) }

    /// A goal on a round number in the wearer's unit: half a kilogram, or a whole pound.
    static func roundedGoal(_ kg: Double, units: UnitSystem) -> Double {
        units == .imperial ? (UnitFormatter.kgToPounds(kg).rounded()) / UnitFormatter.poundsPerKilogram : (kg * 2).rounded() / 2
    }

    private var resultCard: some View {
        let t = preview
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Int(t.calories).formatted())
                    .font(NoopHTMLFont.outfit(NoopType.title1, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: t.calories))
                Text("kcal a day").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            }
            .noopAnimation(NoopMotion.quick, value: t.calories)
            NoopMacroBar(nutrients: .init([.protein: t.protein, .carbs: t.carbs, .fat: t.fat])).frame(height: 10)
            HStack(spacing: 8) {
                ForEach([(Nutrient.protein, t.protein), (.carbs, t.carbs), (.fat, t.fat)], id: \.0) { n, g in
                    let c = NoopMacroTone.color(n)
                    VStack(spacing: 2) {
                        Text("\(Int(g)) g").font(NoopHTMLFont.outfit(NoopType.body, weight: .medium))
                            .foregroundStyle(c).monospacedDigit()
                            .contentTransition(.numericText(value: g))
                        Text(NoopMacroTone.name(n).noopLocalized).font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(c.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .noopAnimation(NoopMotion.quick, value: t.calories)
            Text(String(localized: "You burn about \(Int(targets.maintenance.kcal).formatted()) kcal a day. ") + basis)
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(NoopSpace.cardPadding)
        // The day's plate in its macro colours, which never stand for good or bad (status hues stay for that).
        .background(
            RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                .fill(NoopThemeFade([NoopMacroTone.color(.protein).opacity(0.16), NoopMacroTone.color(.carbs).opacity(0.10),
                                              NoopMacroTone.color(.fat).opacity(0.08)], from: .topLeading, to: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
            .strokeBorder(NoopMacroTone.color(.carbs).opacity(0.25), lineWidth: 0.5))
    }

    /// Protein, way of eating, fasting and the two switches, as one list: the value on the right, the choices and
    /// their reasons a tap away.
    private var choicesList: some View {
        let t = preview
        let share: (Double) -> Int = { Int(($0 / max(1, t.calories) * 100).rounded()) }
        return VStack(spacing: 0) {
            Menu {
                ForEach([1.2, 1.6, 2.0], id: \.self) { g in
                    Button { goals.proteinPerKg = g } label: {
                        if abs(goals.proteinPerKg - g) < 0.01 {
                            Label(Self.proteinTitle(g), systemImage: "checkmark")
                        } else {
                            Text(Self.proteinTitle(g))
                        }
                        Text(Self.proteinNote(g))
                    }
                }
            } label: {
                choiceRow("Protein", value: Self.proteinTitle(goals.proteinPerKg))
            }
            divider
            Menu {
                ForEach([(NutritionGoals.Eating.balanced, String(localized: "Balanced")), (.lowFat, String(localized: "Low fat")),
                         (.lowCarb, String(localized: "Low carb")), (.keto, String(localized: "Keto"))], id: \.0) { style, title in
                    Button { goals.eating = style } label: {
                        if goals.eatingStyle == style { Label(title, systemImage: "checkmark") } else { Text(title) }
                        Text(Self.eatingNote(style))
                    }
                }
            } label: {
                choiceRow("Way of eating", value: Self.eatingTitle(goals.eatingStyle),
                          detail: String(localized: "\(share(t.carbs * 4)) % carbs · \(share(t.fat * 9)) % fat"))
            }
            divider
            Button { planningFast = true } label: {
                choiceRow("Fasting", value: fastingValue)
            }
            divider
            NoopToggleRow(title: "Add today's training",
                          subtitle: "Hard days raise the goal by what you burn beyond a usual day",
                          isOn: Binding(get: { goals.addsTraining }, set: { goals.followsTraining = $0 }))
                .padding(.vertical, 6)
            divider
            NoopToggleRow(title: "Set my own calorie goal", subtitle: "Replaces the one worked out above", isOn: $ownGoal)
                .padding(.vertical, 6)
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .buttonStyle(NoopHTMLPressStyle())
        .sensoryFeedback(.selection, trigger: goals.proteinPerKg)
        .sensoryFeedback(.selection, trigger: goals.eating)
        // The one fasting sheet, the same the Fasting card opens; what it saves comes back into this sheet's
        // goals so Save here keeps it.
        .sheet(isPresented: $planningFast, onDismiss: {
            let saved = NutritionGoals.load()
            goals.fasting = saved.fasting; goals.fastHours = saved.fastHours; goals.fastBreak = saved.fastBreak
            goals.lowDays = saved.lowDays; goals.windowEndMinute = saved.windowEndMinute
        }) {
            NoopFastingPlanSheet { planningFast = false }
                .noopFloatingSheet(height: 470)
        }
    }

    private func choiceRow(_ title: String, value: String, detail: String? = nil) -> some View {
        HStack(spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.ink)
                if let detail {
                    Text(detail).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .monospacedDigit()
                }
            }
            Spacer(minLength: NoopSpace.s)
            Text(value).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .monospacedDigit()
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.chevronDim)
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }

    private var divider: some View {
        Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5)
    }

    private var fastingValue: String {
        guard let plan = NutritionGoals.fastingPlans.first(where: {
            $0.style == goals.fastingStyle && ($0.hours == nil || $0.hours == goals.fastGoalHours)
        }), goals.fastingStyle != .none else { return String(localized: "Off") }
        let rule = goals.fastRule == .clean ? String(localized: "Clean") : String(localized: "Strict")
        return goals.fastingStyle == .window16 ? "\(plan.title) · \(rule)" : plan.title
    }

    static func proteinTitle(_ perKg: Double) -> String {
        String(localized: "\(String(format: "%.1f", locale: AppLanguage.activeLocale, perKg)) g per kg")
    }

    static func eatingTitle(_ style: NutritionGoals.Eating) -> String {
        switch style {
        case .balanced: String(localized: "Balanced")
        case .lowFat: String(localized: "Low fat")
        case .lowCarb: String(localized: "Low carb")
        case .keto: String(localized: "Keto")
        }
    }

    /// What the chosen protein amount is for, from the sources it rests on (checked 13 Nov 2026): the adult
    /// minimum of 0.8 g per kg (IOM 2005); 1.4–2.0 g per kg for most people who exercise, and 2.3–3.1 g per kg
    /// to keep the most muscle in a calorie deficit (ISSN position stand, Jäger et al. 2017); no further muscle
    /// gain from strength training above about 1.6 g per kg (Morton et al., Br J Sports Med 2018).
    static func proteinNote(_ perKg: Double) -> String {
        if perKg < 1.4 {
            return String(localized: "Above the 0.8 g per kg adults need, below the 1.4 to 2.0 g suggested for people who train.")
        }
        if perKg < 1.8 {
            return String(localized: "Muscle gains from strength training stop growing above about 1.6 g per kg.")
        }
        return String(localized: "The top of the 1.4 to 2.0 g range for people who train. Holding muscle while losing weight can take more.")
    }

    private static func eatingNote(_ style: NutritionGoals.Eating) -> String {
        switch style {
        case .balanced: String(localized: "Fat at 30 % of energy, carbs the rest: inside the ranges most people eat well on.")
        case .lowFat: String(localized: "Fat at 20 % of energy, the lower end of the healthy range.")
        case .lowCarb: String(localized: "Carbs at 35 % of energy. Low carb is 26 to 45 % (ADA consensus, 2019).")
        case .keto: String(localized: "30 g of carbs a day, inside the 20 to 50 g that brings ketosis (ADA consensus, 2019).")
        }
    }

    private func save() {
        var g = goals
        // The break pattern counts from the day it is chosen; keeping it keeps its count.
        let saved = NutritionGoals.load()
        if g.breaks != saved.breaks || g.planStart == nil { g.planStart = Repository.localDayKey(Date()) }
        // A new aim is a new plan: its check-in adjustment starts again, and so does its settling time.
        if g.aim != saved.aim {
            g.calorieAdjustment = nil; g.adjustedWeek = nil
            g.planStart = Repository.localDayKey(Date())
        }
        g.calorieOverride = ownGoal ? Double(ownText.filter(\.isNumber)).flatMap { $0 >= 800 ? $0 : nil } : nil
        g.save()
        shareGoalWeight(g)
        // Choosing a fasting plan puts the Fasting card on Nutrition, under Food.
        if g.fastingStyle != .none, saved.fastingStyle == .none {
            NoopPageLayout.place("intake-fasting", page: "nutrition", catalog: NoopNutritionScreen.sections, after: ["intake-food"])
        }
        NoopHaptics.play(.save)
        FoodLog.changed()
        dismiss()
    }
}

extension NoopNutritionGoalsSheet {
    /// The goal weight is Svea's body-weight goal too: saved here, it updates that goal's target and date, or
    /// sets one when there is none and room for it. Svea's goal is where an edit made there comes back from.
    private func shareGoalWeight(_ g: NutritionGoals) {
        guard g.aim == .lose || g.aim == .gain, let kg = g.goalWeightKg else { return }
        let store = CoachGoalStore.shared
        let arrival = forecast?.days.map(Self.day)
        if var goal = store.activeGoal(for: .weight) {
            guard goal.target != kg || (arrival != nil && goal.targetDate != arrival) else { return }
            goal.target = kg
            if let arrival { goal.targetDate = arrival }
            store.commit(goal, editingId: goal.id)
        } else if store.canAdd(kind: .weight) == nil {
            store.commit(CoachGoal(kind: .weight, title: String(localized: "Reach \(UnitFormatter.massFromKilograms(kg, system: units))"),
                                   baseline: nowKg, target: kg, targetDate: arrival))
        }
    }
}

extension NutritionTargets {
    /// The same goals over a known maintenance (the sheet previews without re-reading the strap).
    func with(maintenance: Maintenance, goals: NutritionGoals, weightKg: Double, allowsDeficit: Bool = true) -> NutritionTargets {
        let burned = Array(repeating: Optional(maintenance.kcal), count: maintenance.measured ? NutritionTargets.minMeasuredDays : 0)
        var t = NutritionTargets.make(goals: goals, burned: burned, bmr24h: maintenance.kcal / 1.4, weightKg: weightKg,
                                      allowsDeficit: allowsDeficit)
        t.maintenance = maintenance
        return t
    }
}
