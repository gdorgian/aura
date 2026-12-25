import SwiftUI
import WhoopStore

// MARK: - The Timeline's rings
//
// A row of rings over the day: whatever the wearer pinned, from recovery to vitamin D. "Edit" opens the
// list to pin, unpin and reorder. Only what has a goal or a daily value can be a ring, so every ring
// fills toward something real.

enum NoopDayPins {
    static let key = "noop.dayPins"
    static let defaults = ["recovery", "sleep", "score", "energy", "protein"]

    static let groups: [(title: String, ids: [String])] = [
        (String(localized: "Your day"), ["recovery", "sleep", "strain", "steps", "water"]),
        (String(localized: "Food"), ["score", "energy", "protein", "carbs", "fat", "fiber", "addedSugar", "sodium"]),
        ("Vitamins and minerals", NoopDailyValue.nutrients.map(\.rawValue)),
    ]
    static var all: [String] { groups.flatMap(\.ids) }

    /// The rings that read food. With food tracking off they are neither drawn nor offered, but stay pinned.
    static let foodIDs: Set<String> = Set(groups.dropFirst().flatMap(\.ids))

    /// The rings of what the wearer turned off: food's with food tracking off, water's with water tracking off.
    static func withheld(foodOn: Bool = NoopFood.on, waterOn: Bool = NoopHydration.on) -> Set<String> {
        (foodOn ? [] : foodIDs).union(waterOn ? [] : ["water"])
    }

    static var shownGroups: [(title: String, ids: [String])] {
        let out = withheld()
        return groups.map { (title: $0.title, ids: $0.ids.filter { !out.contains($0) }) }.filter { !$0.ids.isEmpty }
    }

    static func load(_ stored: String, foodOn: Bool = NoopFood.on, waterOn: Bool = NoopHydration.on) -> [String] {
        let ids = stored.isEmpty ? defaults : stored.split(separator: ",").map(String.init).filter { all.contains($0) }
        let out = withheld(foodOn: foodOn, waterOn: waterOn)
        guard !out.isEmpty else { return ids }
        if stored.isEmpty, !foodOn { return ["recovery", "sleep", "strain", "water"].filter { !out.contains($0) } }
        return ids.filter { !out.contains($0) }
    }

    /// The rings pinned but withheld (food or water turned off), kept through an edit so they come back with it.
    static func kept(_ stored: String, foodOn: Bool = NoopFood.on, waterOn: Bool = NoopHydration.on) -> [String] {
        let out = withheld(foodOn: foodOn, waterOn: waterOn)
        guard !out.isEmpty else { return [] }
        let ids = stored.isEmpty ? defaults : stored.split(separator: ",").map(String.init)
        return ids.filter { out.contains($0) }
    }

    /// "-" keeps an empty row empty; nothing stored at all means the defaults.
    static func save(_ ids: [String]) -> String { ids.isEmpty ? "-" : ids.joined(separator: ",") }

    static func name(_ id: String) -> String {
        switch id {
        case "recovery": "Recovery"
        case "sleep": "Sleep"
        case "strain": "Strain"
        case "steps": "Steps"
        case "water": "Water"
        case "score": String(localized: "ring.foodScore", defaultValue: "Food score", comment: "Label under a 58 pt ring, one short word if the language allows")
        case "energy": "Calories"
        default: Nutrient(rawValue: id).map(NoopNutrientName.of) ?? id
        }
    }

    static func tint(_ id: String) -> Color {
        switch id {
        case "recovery": NoopRingValues.recoveryColor
        case "sleep": NoopRingValues.sleepColor
        case "strain": NoopRingValues.strainCool
        case "steps": NoopRingValues.strainHot
        case "water": NoopRingTone.water
        case "score": NoopRingTone.score
        case "energy": NoopRingTone.calories
        case "fiber": NoopIntakeTone.food
        case "protein": NoopMacroTone.color(.protein)
        case "carbs": NoopMacroTone.color(.carbs)
        case "fat": NoopMacroTone.color(.fat)
        case "addedSugar", "sodium": NoopIntakeTone.caffeine
        default: Nutrient(rawValue: id)?.group == .vitamins ? NoopIntakeTone.caffeine : NoopIntakeTone.nights
        }
    }
}

/// A nutrient's everyday name.
enum NoopNutrientName {
    static func of(_ n: Nutrient) -> String {
        switch n {
        case .energy: "Calories"
        case .protein: "Protein"
        case .carbs: "Carbs"
        case .fat: "Fat"
        case .fiber: String(localized: "Fibre")
        case .addedSugar: String(localized: "Added sugar")
        case .sodium: "Sodium"
        case .potassium: "Potassium"
        case .magnesium: "Magnesium"
        case .calcium: String(localized: "Calcium")
        case .iron: String(localized: "Iron")
        case .zinc: String(localized: "Zinc")
        case .selenium: String(localized: "Selenium")
        case .vitaminA: "Vitamin A"
        case .vitaminC: "Vitamin C"
        case .vitaminD: "Vitamin D"
        case .vitaminE: "Vitamin E"
        case .vitaminK: "Vitamin K"
        case .vitaminB6: "Vitamin B6"
        case .vitaminB12: "Vitamin B12"
        case .folate: String(localized: "Folate")
        default: n.rawValue
        }
    }
}

/// What the rings read for one day.
struct NoopDayPinValues: Equatable {
    var metric: DailyMetric?
    /// The engine's sleep score, 0–100.
    var sleepScore: Double?
    var eaten = Nutrients()
    var targets: NutritionTargets?
    var score: Int?
    var scoreWord = ""
    var waterMl: Double = 0

    struct Ring {
        let value: String
        let word: String
        let fraction: Double
    }

    func ring(_ id: String) -> Ring {
        let none = Ring(value: "—", word: "", fraction: 0)
        switch id {
        case "recovery":
            guard let r = metric?.recovery else { return none }
            return Ring(value: "\(Int(r.rounded()))%", word: "", fraction: r / 100)
        case "sleep":
            guard let s = sleepScore else { return none }
            return Ring(value: "\(Int(s.rounded()))%", word: "", fraction: s / 100)
        case "strain":
            guard let s = metric?.strain else { return none }
            return Ring(value: noopStrainShort(s), word: "", fraction: s / 100)
        case "steps":
            guard let steps = metric?.steps else { return none }
            let goal = 10_000
            return Ring(value: Self.short(Double(steps)), word: String(localized: "of \(Self.short(Double(goal)))"),
                        fraction: Double(steps) / Double(goal))
        case "water":
            let goal = targets?.water ?? 2500
            return Ring(value: (waterMl / 1000).formatted(.number.precision(.fractionLength(1))) + "L",
                        word: "of " + (goal / 1000).formatted(.number.precision(.fractionLength(1))),
                        fraction: goal > 0 ? waterMl / goal : 0)
        case "score":
            guard let score else { return Ring(value: "—", word: String(localized: "ring.locked", defaultValue: "locked", comment: "Inside a 58 pt ring, about six letters: the food score has no value yet"), fraction: 0) }
            return Ring(value: "\(score)", word: scoreWord, fraction: Double(score) / 100)
        default:
            guard let n = Nutrient(rawValue: id) else { return none }
            let had = n == .energy ? (eaten[.energy] ?? eaten.energyFromMacros) : (eaten[n] ?? 0)
            if let goal = targets?.target(n), goal > 0 {
                let left = goal - had
                let unit = n == .energy ? "" : n.unit == .mg ? " " + String(localized: "mg") : String(localized: "g")
                let limit = NutritionTargets.limits.contains(n)
                return Ring(value: "\(Int(abs(left).rounded()).formatted())\(unit)",
                            word: left >= 0 ? String(localized: "left") : (limit || n == .energy ? String(localized: "over") : String(localized: "met")),
                            fraction: had / goal)
            }
            guard let dv = NoopDailyValue.of(n) else { return none }
            return Ring(value: "\(Int((had / dv * 100).rounded()))%", word: String(localized: "of DV"), fraction: had / dv)
        }
    }

    /// 8,240 → "8.2k".
    static func short(_ v: Double) -> String {
        v >= 1000 ? String(localized: "\((v / 1000).formatted(.number.precision(.fractionLength(v >= 10_000 ? 0 : 1))))k") : "\(Int(v))"
    }
}

/// The ring row over the Timeline, ending in Edit.
struct NoopDayPinsRow: View {
    let values: NoopDayPinValues
    let open: (String) -> Void
    @AppStorage(NoopDayPins.key) private var stored = ""
    @AppStorage(NoopFood.key) private var foodOn = true
    @AppStorage(NoopHydration.key) private var waterOn = true
    @State private var editing = false
    @State private var drawn = false

    static let side: CGFloat = 58

    var body: some View {
        // Centred while the row fits, then closer together (five rings and Edit on the closed iPhone Duo's 466 pt
        // cut the last label and ring, 17 Dec 2026); once neither fits, it scrolls from the gutter.
        ViewThatFits(in: .horizontal) {
            rings(spacing: 10).padding(.horizontal, NoopSpace.l).padding(.vertical, 8).frame(maxWidth: .infinity)
            rings(spacing: NoopSpace.xxs).padding(.horizontal, NoopSpace.s).padding(.vertical, 8).frame(maxWidth: .infinity)
            ScrollView(.horizontal, showsIndicators: false) { rings(spacing: 10).padding(.horizontal, NoopSpace.l).padding(.vertical, 8) }
                .scrollClipDisabled()
        }
        .padding(.top, 4)
        .noopAnimation(NoopMotion.reveal, value: values)
        .task {
            try? await Task.sleep(for: .milliseconds(120))
            noopWithAnimation(NoopMotion.reveal) { drawn = true }
        }
        .sheet(isPresented: $editing) {
            NoopDayPinsSheet(stored: $stored).noopSheet()
        }
    }

    /// A theme's rings of threads have its own score colours.
    private func tint(_ id: String) -> Color {
        guard let recipe = NoopHeroFamily.current.recipe, recipe.ring.style == .threads else { return NoopDayPins.tint(id) }
        return switch id {
        case "recovery": recipe.score(.recovery, values.metric?.recovery ?? 0)
        case "sleep": recipe.score(.sleep, 0)
        case "strain", "steps", "energy": recipe.score(.strain, 0)
        case "score": Color(hex: recipe.scores.high)
        default: NoopDayPins.tint(id)
        }
    }

    /// Recovery, sleep and strain follow the Today ring design the wearer chose; everything else is the gauge.
    private func look(_ id: String) -> NoopRingLook? {
        let metric: NoopRingMetric? = id == "recovery" ? .recovery : id == "sleep" ? .sleep : id == "strain" ? .strain : nil
        return metric.flatMap { NoopRingLook.of($0, recovery: values.metric?.recovery, style: NoopRingStyle.todayShown) }
    }

    private func rings(spacing: CGFloat) -> some View {
        HStack(alignment: .top, spacing: spacing) {
            ForEach(NoopDayPins.load(stored), id: \.self) { id in
                let ring = values.ring(id)
                Button { open(id) } label: {
                    NoopIntakeRing(value: ring.value, word: ring.word, label: NoopDayPins.name(id),
                                   fraction: min(1, max(0, ring.fraction)), tint: tint(id), drawn: drawn,
                                   size: Self.side, dial: id == "score", look: look(id))
                        .frame(width: Self.side + 10)
                        .lineLimit(1)
                        // A one-word label shrinks rather than cut ("Восстановление", "Ernährungsbewertung").
                        .minimumScaleFactor(0.6)
                }
                .buttonStyle(NoopPlainHitStyle())
                .accessibilityLabel("\(NoopDayPins.name(id)), \(ring.value) \(ring.word)")
            }
            Button { editing = true } label: {
                VStack(spacing: 8) {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .frame(width: Self.side, height: Self.side)
                        .background(Color.white.opacity(0.06), in: Circle())
                    // One line, shrunk if it must: "Bearbeiten" wrapped its last letter onto a line of its own.
                    Text("Edit").font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .frame(width: Self.side + 10)
            }
            .buttonStyle(NoopPlainHitStyle())
            .accessibilityLabel("Edit rings")
        }
    }
}

/// Pin, unpin and reorder the rings.
struct NoopDayPinsSheet: View {
    @Binding var stored: String
    @Environment(\.dismiss) private var dismiss
    @State private var pinned: [String] = []
    @State private var search = ""

    private func matches(_ id: String) -> Bool {
        search.isEmpty || NoopDayPins.name(id).noopLocalized.localizedCaseInsensitiveContains(search)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Pinned") {
                    ForEach(pinned.filter(matches), id: \.self) { id in row(id, pinned: true).id("pinned-\(id)") }
                        .onMove { from, to in pinned.move(fromOffsets: from, toOffset: to) }
                        .onDelete { at in
                            let shown = pinned.filter(matches)
                            pinned.removeAll { id in at.map { shown[$0] }.contains(id) }
                        }
                }
                ForEach(NoopDayPins.shownGroups, id: \.title) { group in
                    let left = group.ids.filter { !pinned.contains($0) && matches($0) }
                    if !left.isEmpty {
                        Section(group.title.noopLocalized) {
                            ForEach(left, id: \.self) { id in row(id, pinned: false).id("free-\(id)") }
                        }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle("Edit rings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        // Untouched defaults stay untouched, so food's own rings come back with food tracking.
                        if !(stored.isEmpty && pinned == NoopDayPins.load(stored)) {
                            stored = NoopDayPins.save(pinned + NoopDayPins.kept(stored))
                        }
                        NoopHaptics.play(.save)
                        dismiss()
                    }
                }
            }
        }
        .onAppear { pinned = NoopDayPins.load(stored) }
    }

    private func row(_ id: String, pinned isPinned: Bool) -> some View {
        HStack(spacing: 12) {
            if !isPinned {
                Button {
                    NoopHaptics.play(.tick)
                    noopWithAnimation(NoopMotion.settle) { pinned.append(id) }
                } label: {
                    Image(systemName: "plus.circle.fill").font(.system(size: 20)).foregroundStyle(NoopHTMLColor.green)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Pin \(NoopDayPins.name(id))")
            }
            Circle().fill(NoopDayPins.tint(id)).frame(width: 10, height: 10)
            Text(NoopDayPins.name(id).noopLocalized).font(NoopHTMLFont.sans(NoopType.body)).foregroundStyle(NoopHTMLColor.ink)
        }
        .listRowBackground(Rectangle().fill(NoopThemeFill()))
    }
}
