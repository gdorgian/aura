#if os(iOS)
import SwiftUI
import StrandTraining

/// The plates and bars the lifter actually has. The live workout loads the bar from these, so it never asks for
/// a plate that is not on the rack, and the + and − on the number pad step by the smallest pair.
enum NoopGymKit {
    static let metricPlatesKey = "lift.plates.metric"
    static let imperialPlatesKey = "lift.plates.imperial"
    static let ezBarKey = "lift.bar.ezKg"
    static let trapBarKey = "lift.bar.trapKg"

    static let metricPlates: [Double] = [25, 20, 15, 10, 5, 2.5, 1.25, 0.5]
    static let imperialPlates: [Double] = [45, 35, 25, 10, 5, 2.5, 1.25]
    /// What a new lifter is assumed to have until they say otherwise: a standard gym's plates.
    static let metricDefault: [Double] = [25, 20, 15, 10, 5, 2.5, 1.25]
    static let imperialDefault: [Double] = [45, 35, 25, 10, 5, 2.5]

    /// Which bar an exercise loads, from its equipment; nil when it is not a plate-loaded bar.
    enum Bar { case barbell, ezBar, trapBar }

    static func bar(for exercise: String) -> Bar? {
        let ids = NoopFitnessExerciseChoice.lookup(exercise)?.definition?.equipmentIds
            .map(TrainingEquipmentCatalog.canonical) ?? []
        if ids.contains("trap-bar") { return .trapBar }
        if ids.contains("ez-bar") { return .ezBar }
        if ids.contains("barbell") { return .barbell }
        // A name from another app with no catalogue entry still says what it is.
        let name = exercise.lowercased()
        if name.contains("trap bar") || name.contains("hex bar") { return .trapBar }
        if name.contains("ez bar") || name.contains("ez-bar") { return .ezBar }
        if name.contains("barbell") { return .barbell }
        return nil
    }

    /// The plates owned, largest first, in the unit shown.
    static func plates(metric: Bool) -> [Double] {
        let key = metric ? metricPlatesKey : imperialPlatesKey
        let stored = (UserDefaults.standard.array(forKey: key) as? [Double]) ?? (metric ? metricDefault : imperialDefault)
        return stored.sorted(by: >)
    }

    static func setPlates(_ plates: [Double], metric: Bool) {
        UserDefaults.standard.set(plates.sorted(by: >), forKey: metric ? metricPlatesKey : imperialPlatesKey)
    }

    /// The bar's weight in kilograms.
    static func barKg(_ bar: Bar) -> Double {
        let d = UserDefaults.standard
        switch bar {
        case .barbell: return d.object(forKey: LiftSessionController.barKgKey) as? Double ?? 20
        case .ezBar: return d.object(forKey: ezBarKey) as? Double ?? 10
        case .trapBar: return d.object(forKey: trapBarKey) as? Double ?? 25
        }
    }

    /// The smallest step a bar can make: one pair of the lightest plate owned.
    static func step(metric: Bool) -> Double {
        (plates(metric: metric).last ?? (metric ? 1.25 : 2.5)) * 2
    }

    // MARK: Dumbbells and kettlebells

    /// A fixed weight held in the hand. Its sizes are the weight of one, as a lift with them is logged.
    enum Bell: String, CaseIterable { case dumbbell, kettlebell }

    static let bellSizes: [Bell: (metric: [Double], imperial: [Double])] = [
        .dumbbell: ([1, 2, 2.5, 3, 4, 5, 6, 7, 7.5, 8, 9, 10, 12, 12.5, 14, 15, 16, 17.5, 18, 20, 22, 22.5, 24, 25,
                     26, 27.5, 28, 30, 32, 32.5, 34, 35, 36, 37.5, 40, 42.5, 45, 47.5, 50],
                    [2, 3, 5, 8, 10, 12, 15, 17.5, 20, 22.5, 25, 27.5, 30, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80,
                     85, 90, 95, 100]),
        .kettlebell: ([4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 32, 36, 40, 44, 48],
                      [5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 53, 60, 62, 70, 80, 88, 97, 106])
    ]

    static func bellKey(_ bell: Bell, metric: Bool) -> String { "lift.\(bell.rawValue)s.\(metric ? "metric" : "imperial")" }

    /// Which hand weight an exercise uses, from its equipment; nil for a bar, a machine or the body, and for a line
    /// whose weight is the total of both hands rather than one (`ExerciseLoadSemantics`).
    static func bell(for exercise: String, routine: RoutineExercise?) -> Bell? {
        guard bar(for: exercise) == nil else { return nil }
        let definition = NoopFitnessExerciseChoice.lookup(exercise)?.definition
        let semantics = routine?.loadSemantics ?? definition?.effectiveLoadSemantics
        guard semantics == nil || semantics == .perImplement else { return nil }
        let ids = definition?.equipmentIds.map(TrainingEquipmentCatalog.canonical) ?? []
        let name = exercise.lowercased()
        if ids.contains("kettlebell") || name.contains("kettlebell") { return .kettlebell }
        if ids.contains("dumbbell") || name.contains("dumbbell") { return .dumbbell }
        return nil
    }

    /// The sizes owned, smallest first, in the unit shown. Empty: every size, as a gym's full rack.
    static func bells(_ bell: Bell, metric: Bool) -> [Double] {
        ((UserDefaults.standard.array(forKey: bellKey(bell, metric: metric)) as? [Double]) ?? []).sorted()
    }

    static func setBells(_ sizes: [Double], _ bell: Bell, metric: Bool) {
        if sizes.isEmpty { UserDefaults.standard.removeIfPresent(forKey: bellKey(bell, metric: metric)) }
        else { UserDefaults.standard.set(sizes.sorted(), forKey: bellKey(bell, metric: metric)) }
    }

    /// The owned size next to `weight` (in the unit shown) for this exercise: the next one up for `up`, else the next
    /// one down. Nil when the exercise takes no hand weight, or every size is owned.
    static func ownedStep(from weight: Double, exercise: String?, routine: RoutineExercise?, metric: Bool, up: Bool) -> Double? {
        guard let exercise, let bell = bell(for: exercise, routine: routine) else { return nil }
        let sizes = bells(bell, metric: metric)
        guard !sizes.isEmpty else { return nil }
        return up ? (sizes.first { $0 > weight + 0.01 } ?? sizes.last) : (sizes.last { $0 < weight - 0.01 } ?? sizes.first)
    }

    /// A coach note whose "Go up to" weight is one the lifter owns: for dumbbells and kettlebells, the smallest owned
    /// size at or above the step. Every place that names a next load reads it through here, so they agree.
    static func owned(_ note: LiftCoachNote, exercise: String, routine: RoutineExercise?, system: UnitSystem) -> LiftCoachNote {
        guard case let .addWeight(toKg, byKg, reps) = note.advice, let bell = bell(for: exercise, routine: routine) else { return note }
        let sizes = bells(bell, metric: system == .metric)
        let shown = LiftFormat.display(fromKilograms: toKg, system: system)
        guard let size = sizes.first(where: { $0 >= shown - 0.01 }) ?? sizes.last, abs(size - shown) > 0.01 else { return note }
        let kg = LiftFormat.kilograms(fromDisplay: size, system: system)
        return LiftCoachNote(advice: .addWeight(toKg: kg, byKg: byKg + kg - toKg, reps: reps), reason: note.reason, lastReps: note.lastReps)
    }
}

/// Settings › Fitness › Plates and bars.
struct NoopGymKitSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(LiftSessionController.barKgKey) private var barKg = 20.0
    @AppStorage(NoopGymKit.ezBarKey) private var ezKg = 10.0
    @AppStorage(NoopGymKit.trapBarKey) private var trapKg = 25.0
    @State private var owned: Set<Double> = []
    @State private var bells: [NoopGymKit.Bell: Set<Double>] = [:]
    @State private var feedback = 0

    private var metric: Bool { unitSystemRaw != UnitSystem.imperial.rawValue }
    private var unit: String { (metric ? "kg" : "lb").noopLocalized }
    private var all: [Double] { metric ? NoopGymKit.metricPlates : NoopGymKit.imperialPlates }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                Text("The live workout loads the bar from what you have here, and the + and − step by your lightest pair.")
                    .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                preview
                NoopFitnessPanel(label: "Plates you have") {
                    NoopFlowLayout(spacing: 8) {
                        ForEach(all, id: \.self) { plate in
                            NoopChip(title: "\(LiftFormat.shown(plate)) \(unit)", dot: NoopGymKitSheet.color(plate, metric: metric),
                                     isOn: owned.contains(plate)) { toggle(plate) }
                        }
                    }
                    Text("Every size is a pair, one for each side.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                }
                NoopFitnessPanel(label: "Bars") {
                    barRow("Barbell", symbol: "figure.strengthtraining.traditional", value: $barKg,
                           options: [20, 15, 10], imperial: [20: "45 lb", 15: "35 lb", 10: "25 lb"])
                    Divider().overlay(NoopHTMLColor.border)
                    barRow("EZ bar", symbol: "scribble.variable", value: $ezKg,
                           options: [12, 10, 8, 7], imperial: [12: "25 lb", 10: "22 lb", 8: "18 lb", 7: "15 lb"])
                    Divider().overlay(NoopHTMLColor.border)
                    barRow("Trap bar", symbol: "hexagon", value: $trapKg,
                           options: [30, 25, 20, 15], imperial: [30: "65 lb", 25: "55 lb", 20: "45 lb", 15: "35 lb"])
                }
                bellPanel(.dumbbell, label: "Dumbbells you have")
                bellPanel(.kettlebell, label: "Kettlebells you have")
            }
            .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 28)
        }
        .noopPageTopics()
        .noopSheetHeader { NoopSheetHeader(title: "Plates and bars") { dismiss() } }
        .background(NoopCanvasFill())
        .noopPageAccent(NoopAccent(fill: NoopHTMLColor.volt))
        .sensoryFeedback(.selection, trigger: feedback)
        .onAppear(perform: loadOwned)
        .onChange(of: unitSystemRaw) { _, _ in loadOwned() }
    }

    private func loadOwned() {
        owned = Set(NoopGymKit.plates(metric: metric))
        for bell in NoopGymKit.Bell.allCases { bells[bell] = Set(NoopGymKit.bells(bell, metric: metric)) }
    }

    /// The sizes of one hand weight owned. None picked means every size, as at a gym.
    private func bellPanel(_ bell: NoopGymKit.Bell, label: String) -> some View {
        let sizes = NoopGymKit.bellSizes[bell].map { metric ? $0.metric : $0.imperial } ?? []
        let mine = bells[bell] ?? []
        return NoopFitnessPanel(label: label) {
            NoopFlowLayout(spacing: 8) {
                ForEach(sizes, id: \.self) { size in
                    NoopChip(title: "\(LiftFormat.shown(size)) \(unit)", isOn: mine.contains(size)) { toggle(size, bell) }
                }
            }
            Text(mine.isEmpty ? LocalizedStringKey("None picked: every size, as at a gym. The + and − and the weights Aura offers use the sizes you pick.")
                              : LocalizedStringKey("The weight of one. The + and − and the weights Aura offers use only these sizes."))
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func toggle(_ size: Double, _ bell: NoopGymKit.Bell) {
        var mine = bells[bell] ?? []
        if mine.contains(size) { mine.remove(size) } else { mine.insert(size) }
        bells[bell] = mine
        NoopGymKit.setBells(Array(mine), bell, metric: metric)
        feedback += 1
    }

    /// A loaded bar, so the choice reads as the thing it changes: the heaviest common load from what is owned.
    private var preview: some View {
        let mine = all.filter(owned.contains)
        let bar = metric ? barKg : (barKg >= 19 ? 45 : barKg >= 14 ? 35 : 25)
        let perSide = Array(mine.prefix(3))
        return VStack(alignment: .leading, spacing: 6) {
            if perSide.isEmpty {
                Text("Pick at least one plate size.").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.warm)
            } else {
                NoopPlateBar(load: .init(bar: bar, perSide: perSide, leftover: 0, metric: metric))
                Text("Smallest step: \(LiftFormat.shown((mine.last ?? 0) * 2)) \(unit)")
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.volt)
                    .contentTransition(.numericText()).monospacedDigit()
            }
        }
        .noopAnimation(NoopMotion.swap, value: owned)
    }

    private func barRow(_ title: String, symbol: String, value: Binding<Double>, options: [Double], imperial: [Double: String]) -> some View {
        HStack(spacing: NoopSpace.s) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(NoopHTMLColor.volt)
                .frame(width: 32, height: 32)
                .background(NoopHTMLColor.volt.opacity(0.12), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
            Spacer()
            Picker(title, selection: value) {
                ForEach(options, id: \.self) { kg in
                    Text(metric ? "\(LiftFormat.shown(kg)) \(unit)" : (imperial[kg] ?? "\(LiftFormat.shown(kg)) \("kg".noopLocalized)")).tag(kg)
                }
            }
            .pickerStyle(.menu).tint(NoopHTMLColor.inkSoft)
        }
        .frame(minHeight: 44)
    }

    private func toggle(_ plate: Double) {
        if owned.contains(plate) {
            guard owned.count > 1 else { return }
            owned.remove(plate)
        } else { owned.insert(plate) }
        NoopGymKit.setPlates(Array(owned), metric: metric)
        feedback += 1
    }

    /// The competition colour of a plate, as the plate bar draws it.
    static func color(_ plate: Double, metric: Bool) -> Color {
        let order = metric ? NoopGymKit.metricPlates : NoopGymKit.imperialPlates
        let rank = order.firstIndex(of: plate) ?? 6
        let metricColors = [Color(hex: 0xE5484D), Color(hex: 0x3E7BFA), Color(hex: 0xF2C94C), Color(hex: 0x3FB37F),
                            Color(hex: 0xE8ECEB), Color(hex: 0x2B2F2E), Color(hex: 0xB8C0BE), Color(hex: 0xB8C0BE)]
        let imperialColors = [Color(hex: 0x3E7BFA), Color(hex: 0xF2C94C), Color(hex: 0x3FB37F), Color(hex: 0xE8ECEB),
                              Color(hex: 0xE5484D), Color(hex: 0xB8C0BE), Color(hex: 0xB8C0BE)]
        let palette = metric ? metricColors : imperialColors
        return palette[min(rank, palette.count - 1)]
    }
}
#endif
