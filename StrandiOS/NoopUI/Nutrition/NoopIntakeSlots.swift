import SwiftUI
import WhoopStore
import StrandAnalytics

// MARK: - Nutrition as everything you take in (11 Nov 2026)
//
// Each kind of intake is a slot on the Nutrition page, so the wearer adds, removes and arranges them in Edit
// page: a row of rings, Food, Water and Alcohol (half-width tiles), Caffeine, Supplements and What moves your
// nights. Logging and the day's order live on the Timeline; these slots read. All of them sit on the premium
// dark surface below.

enum NoopIntakeTone {
    // Jewel tones: each kind of intake its own hue, saturated enough to glow on the dark.
    static var food: Color { own(\.food) ?? NoopHTMLColor.aqua }
    /// A clear cyan (15 Nov 2026), apart from protein's royal blue wherever the two sit together.
    static var water: Color { own(\.water) ?? Color(hex: 0x3FD2F0) }
    static var caffeine: Color { own(\.caffeine) ?? Color(hex: 0xF0B45E) }
    static let alcohol = Color(hex: 0xF27BA5)
    static var supplements: Color { own(\.supplements) ?? Color(hex: 0x5FE3A6) }
    static let nights = Color(hex: 0x8E9BFF)
    /// Lavender for fasting: apart from the nights' periwinkle and Food's aqua.
    static let fasting = Color(hex: 0xB58CFF)
    /// Fresh green for detox, brighter than Stacks' mint.
    static let detox = Color(hex: 0x8BE07A)
    /// Olive for plants, apart from detox's bright green.
    static let plants = Color(hex: 0xB4CF6A)

    /// The theme's own, where it has one.
    static func own(_ tone: KeyPath<NoopThemeRecipe.Intake, NoopKitColor>) -> Color? {
        NoopHeroFamily.current.recipe?.intake.map { Color(hex: $0[keyPath: tone]) }
    }
}

/// The header every intake slot opens with: a glossy disc, the title, a quiet detail and a chevron.
struct NoopIntakeHeader: View {
    let symbol: String
    let tint: Color
    let title: String
    var detail: String? = nil
    var chevron = true
    @Environment(\.noopSkyBehind) private var skyBehind

    @Environment(\.noopKit) private var kit

    var body: some View {
        HStack(spacing: 10) {
            if kit?.dotted != true { NoopGlossDisc(symbol: symbol, tint: tint, size: 30) }
            Text(title.noopLocalized).noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                .lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            if let detail {
                Text(detail).noopCardFont(.sans(NoopType.caption, weight: .medium)).foregroundStyle(.noopCardFaint)
                    .lineLimit(1)
            }
            if chevron {
                Image(systemName: "chevron.right").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold))
                    .foregroundStyle(skyBehind ? NoopHTMLColor.inkSoft : NoopHTMLColor.chevronDim)
            }
        }
    }
}

/// A slot's lit card.
struct NoopIntakeCard<Content: View>: View {
    let tint: Color
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) { content }
            .padding(NoopSpace.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .modifier(NoopPremiumSurface(tint: tint))
    }
}

// MARK: Rings

struct NoopIntakeRingsSlot: View {
    let score: Int?
    var scoreWord = ""
    let kcalLeft: Double
    let kcalFraction: Double
    let proteinLeft: Double
    let proteinFraction: Double
    let waterMl: Double
    let waterGoal: Double
    let caffeineMg: Double?
    let stacks: (taken: Int, total: Int)
    let drawn: Bool
    /// Water tracking off: no water ring.
    @AppStorage(NoopHydration.key) private var waterOn = true
    @Environment(\.noopNeon) private var neon

    @Environment(\.noopKit) private var kit

    var body: some View {
        if kit?.dotted == true {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 20, alignment: .top), count: 3), spacing: 18) { rings }
                .padding(.vertical, 6)
        } else {
            row
        }
    }

    private var row: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) { rings }
            .padding(.horizontal, NoopSpace.gutter)
            .padding(.vertical, 6)
        }
        .padding(.horizontal, -NoopSpace.gutter)
    }

    @ViewBuilder private var rings: some View {
        if let score {
            NoopIntakeRing(value: "\(score)", word: scoreWord, label: "Food score",
                           fraction: Double(score) / 100, tint: NoopRingTone.score, drawn: drawn, dial: true, hues: neon == nil ? nil : NoopNeonHues.score)
        }
        NoopIntakeRing(value: Int(abs(kcalLeft).rounded()).formatted(), word: kcalLeft >= 0 ? "left" : "over",
                       label: "Calories", fraction: kcalFraction, tint: NoopRingTone.calories, drawn: drawn, hues: neon == nil ? nil : NoopNeonHues.calories)
        NoopIntakeRing(value: String(localized: "\(Int(abs(proteinLeft).rounded()))g"), word: proteinLeft > 0 ? "left" : "met",
                       label: "Protein", fraction: proteinFraction, tint: NoopMacroTone.color(.protein), drawn: drawn, hues: neon == nil ? nil : NoopNeonHues.macro(.protein))
        if waterOn {
            NoopIntakeRing(value: String(localized: "\((waterMl / 1000).formatted(.number.precision(.fractionLength(1))))L"),
                           word: String(localized: "of \((waterGoal / 1000).formatted(.number.precision(.fractionLength(1))))"),
                           label: "Water", fraction: waterGoal > 0 ? waterMl / waterGoal : 0, tint: NoopRingTone.water, drawn: drawn, hues: neon == nil ? nil : NoopNeonHues.water)
        }
        if let caffeineMg {
            NoopIntakeRing(value: "\(Int(caffeineMg.rounded()))", word: "mg", label: "Caffeine",
                           fraction: min(1, caffeineMg / 400), tint: NoopIntakeTone.caffeine, drawn: drawn, hues: neon == nil ? nil : NoopNeonHues.caffeine)
        }
        if stacks.total > 0 {
            NoopIntakeRing(value: "\(stacks.taken)/\(stacks.total)", word: "taken", label: "Supplements",
                           fraction: Double(stacks.taken) / Double(stacks.total), tint: NoopIntakeTone.supplements, drawn: drawn, hues: neon == nil ? nil : NoopNeonHues.supplements)
        }
    }
}

// MARK: Food

struct NoopIntakeFoodSlot: View {
    let eaten: Nutrients
    let targets: NutritionTargets
    let foods: [(entry: LogEntryRow, food: FoodLogRow)]
    let drawn: Bool
    /// The day is marked as logged in full; nil while unmarked.
    var complete: Bool? = nil
    var markComplete: ((Bool) -> Void)? = nil
    let add: () -> Void
    let timeline: () -> Void
    /// Where a tap goes once food is logged; Today's own copy of the card opens Nutrition.
    var link: LocalizedStringKey = "See on Timeline"

    private var kcal: Double { eaten[.energy] ?? eaten.energyFromMacros }

    @Environment(\.noopKit) private var kit

    var body: some View {
        Button(action: foods.isEmpty ? add : timeline) {
            NoopIntakeCard(tint: NoopIntakeTone.food) {
                NoopIntakeHeader(symbol: "fork.knife", tint: NoopIntakeTone.food, title: "Food",
                                 detail: foods.isEmpty ? nil : mealsLine)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Int(abs(targets.calories - kcal).rounded()).formatted())
                        .noopCardFont(.outfit200(52)).tracking(-1.8)
                        .foregroundStyle(LinearGradient(colors: [.white, Color.white.opacity(kit?.dotted == true ? 1 : 0.72)], startPoint: .top, endPoint: .bottom))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: kcal))
                    Text(kcal <= targets.calories ? "kcal left of \(Int(targets.calories).formatted())" : "kcal over \(Int(targets.calories).formatted())")
                        .noopCardFont(.sans(NoopType.footnote))
                        .foregroundStyle(kcal <= targets.calories ? NoopHTMLColor.copy : NoopHTMLColor.warm)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                if let kit, kit.dotted {
                    NoopKitDotAmount(fill: drawn && targets.calories > 0 ? kcal / targets.calories : 0, color: kcal <= targets.calories ? .white : NoopHTMLColor.warm, rows: 4)
                    NoopKitLine(recipe: kit)
                }
                HStack(spacing: NoopSpace.s) {
                    ForEach(Nutrient.macros, id: \.self) { n in macro(n) }
                }
                if let kit, kit.dotted { NoopKitLine(recipe: kit) } else { Rectangle().fill(NoopHTMLColor.border).frame(height: 1) }
                if foods.isEmpty {
                    HStack {
                        Text("Nothing logged yet").noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        Spacer()
                        Label("Add food", systemImage: "plus").noopCardFont(.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(kit?.dotted == true ? AnyShapeStyle(NoopHTMLColor.ink) : AnyShapeStyle(.noopAct(NoopIntakeTone.food)))
                    }
                } else {
                    HStack(spacing: 8) {
                        HStack(spacing: -6) {
                            ForEach(Array(foods.suffix(4).enumerated()), id: \.offset) { _, item in
                                NoopFoodGroupTile(name: item.food.name, size: 26)
                                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                            }
                        }
                        if let last = foods.compactMap(\.entry.start).max() {
                            Text("Last at \(Date(timeIntervalSince1970: TimeInterval(last)).formatted(date: .omitted, time: .shortened))")
                                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                                .lineLimit(1).minimumScaleFactor(0.85)
                        }
                        Spacer(minLength: 4)
                        Text(link).noopCardFont(.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(kit?.dotted == true ? AnyShapeStyle(NoopHTMLColor.ink) : AnyShapeStyle(.noopAct(NoopIntakeTone.food))).lineLimit(1).minimumScaleFactor(0.85)
                    }
                    if let markComplete { completeRow(markComplete) }
                }
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    /// One tap says the day holds everything eaten, so Maintenance can trust it (and leave out the days
    /// that do not).
    private func completeRow(_ mark: @escaping (Bool) -> Void) -> some View {
        let on = complete == true
        return Button {
            NoopHaptics.play(on ? .cancel : .save)
            mark(!on)
        } label: {
            HStack(spacing: 10) {
                if kit?.dotted == true { NoopKitTick(on: on) } else {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(NoopCardInk(on ? NoopIntakeTone.food : NoopHTMLColor.muted))
                    .contentTransition(.symbolEffect(.replace))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("I logged everything I ate").noopCardFont(.sans(NoopType.footnote, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(on ? "This day counts for your maintenance" : "Only full days measure your maintenance")
                        .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(on ? "On" : "Off")
    }

    private var mealsLine: String {
        let meals = Set(foods.map { FoodLog.mealName(at: Date(timeIntervalSince1970: TimeInterval($0.entry.start ?? $0.entry.createdAt))) }).count
        return meals == 1 ? String(localized: "1 meal") : String(localized: "\(meals) meals")
    }

    private func macro(_ n: Nutrient) -> some View {
        let v = eaten[n] ?? 0, goal = max(1, targets.target(n) ?? 1)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(Int(v.rounded()))").noopCardFont(.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                    .contentTransition(.numericText(value: v))
                Text("/\(Int(goal.rounded())) g").noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
            }
            .monospacedDigit()
            if kit?.dotted == true { NoopKitDotAmount(fill: drawn ? v / goal : 0, rows: 2) } else {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.07))
                    Capsule().fill(NoopMacroTone.color(n)).frame(width: geo.size.width * (drawn ? min(1, v / goal) : 0))
                }
            }
            .frame(height: 5)
            }
            Text(NoopMacroTone.name(n).noopLocalized).noopCardFont(.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Water (half)

struct NoopIntakeWaterSlot: View {
    /// Read again each time the page comes back into view (the shell keeps it alive beneath pushed pages).
    @Environment(\.noopVisits) private var visits
    let day: String
    let goalMl: Double
    let open: () -> Void
    @Environment(Repository.self) private var repo
    @State private var totalMl: Double = 0
    @State private var drawn = false
    @Environment(\.noopNeon) private var neon

    @Environment(\.noopKit) private var kit

    var body: some View {
        Button(action: open) {
            if neon != nil {
                NoopNeonNoteTile(title: String(localized: "Water"), figure: String(localized: "\(liters(totalMl)) L"), topic: .water,
                                 note: String(localized: "of \(liters(goalMl)) L"), footHeight: 46) {
                    HStack(spacing: 6) { ForEach([250, 500], id: \.self) { ml in pourButton(ml) } }
                }
            } else {
                card
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
        .task(id: "\(day)-\(visits)") { await reload() }
        .sensoryFeedback(.impact(weight: .light), trigger: totalMl)
    }

    /// Neon's: white on the picture, so it reads as a button there.
    private func pourButton(_ ml: Int) -> some View {
        Button { pour(ml) } label: {
            Text("+\(ml)").noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(Color(hex: 0x0A2A40))
                .frame(maxWidth: .infinity).frame(height: 36)
                .background(.white, in: Capsule())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel("Add \(ml) millilitres")
    }

    private var card: some View {
        NoopIntakeCard(tint: NoopIntakeTone.water) {
            NoopIntakeHeader(symbol: "drop.fill", tint: NoopIntakeTone.water, title: "Water")
            HStack(alignment: .bottom, spacing: NoopSpace.s) {
                if kit?.dotted != true {
                ZStack(alignment: .bottom) {
                    NoopTumblerShape().fill(Color.white.opacity(0.06))
                    NoopTumblerShape()
                        .fill(LinearGradient(colors: [NoopHTMLColor.blueLight, NoopIntakeTone.water], startPoint: .top, endPoint: .bottom))
                        .mask(alignment: .bottom) { Rectangle().frame(height: 58 * (drawn ? fraction : 0)) }
                    NoopTumblerShape().stroke(Color.white.opacity(0.25), lineWidth: 1)
                }
                .frame(width: 44, height: 58)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "\(liters(totalMl)) L")).noopCardFont(.outfit(NoopType.title2, weight: .medium)).foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                        .monospacedDigit().contentTransition(.numericText(value: totalMl)).lineLimit(1).minimumScaleFactor(0.7)
                    Text("of \(liters(goalMl)) L").noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                }
            }
            if kit?.dotted == true { NoopKitDotAmount(fill: drawn ? fraction : 0) }
            HStack(spacing: 6) {
                ForEach([250, 500], id: \.self) { ml in
                    Button { pour(ml) } label: {
                        Text("+\(ml)").noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(kit?.filled == true ? NoopHTMLColor.ink : NoopHTMLColor.blueLight)
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .background(kit.flatMap { $0.filled ? $0.control : nil } ?? NoopIntakeTone.water.opacity(0.16), in: Capsule())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityLabel("Add \(ml) millilitres")
                }
            }
        }
    }

    private var fraction: Double { goalMl > 0 ? min(1, totalMl / goalMl) : 0 }
    private func liters(_ ml: Double) -> String { (ml / 1000).formatted(.number.precision(.fractionLength(1))) }

    /// The first read lands as it is (the tab arrives finished); later changes fill the glass.
    private func reload() async {
        let total = await repo.hydrationCountedTotal(day: day)
        if drawn {
            noopWithAnimation(NoopMotion.glide) { totalMl = total }
        } else {
            var still = Transaction(); still.disablesAnimations = true
            withTransaction(still) { totalMl = total; drawn = true }
        }
    }

    private func pour(_ ml: Int) {
        noopWithAnimation(NoopMotion.glide) { totalMl += Double(ml) }
        Task {
            _ = await repo.addLogEntry(item: "water", day: day, start: NoopCycleDay.logMoment(onDay: day),
                                       amount: Double(ml), unit: "ml", source: .tap)
            await reload()
        }
    }
}

// MARK: Alcohol (half)

struct NoopIntakeAlcoholSlot: View {
    let drinks: Int
    let dryDays: Int
    let finding: String?
    @Environment(\.noopNeon) private var neon

    var body: some View {
        if let neon {
            NoopNeonNoteTile(title: String(localized: "Alcohol"), figure: drinks.formatted(),
                             unit: drinks == 1 ? String(localized: "drink") : String(localized: "drinks"), topic: neon, note: line, end: .none)
                .accessibilityElement(children: .combine)
        } else {
            NoopIntakeCard(tint: NoopIntakeTone.alcohol) {
                NoopIntakeHeader(symbol: "wineglass.fill", tint: NoopIntakeTone.alcohol, title: "Alcohol", chevron: false)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(drinks)").noopCardFont(.outfit(NoopType.title1, weight: .medium)).foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                        .contentTransition(.numericText(value: Double(drinks)))
                    Text(drinks == 1 ? "drink" : "drinks").noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                }
                Text(line).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
    }

    private var line: String {
        if let finding { return finding }
        if drinks > 0 { return String(localized: "Logged today. Tonight's sleep will show what it did.") }
        if dryDays >= 2 { return String(localized: "Dry for \(dryDays) days.") }
        return String(localized: "None logged today.")
    }
}

// MARK: Caffeine

struct NoopIntakeCaffeineSlot: View {
    /// Today's caffeine with a known dose: hours since midnight and mg.
    let doses: [(hour: Double, mg: Double)]
    /// Drinks logged without an amount.
    let unknown: Int
    let wake: Int
    let bedtime: Int
    let drawn: Bool

    /// A day's caffeine: cups on the caffeine list, caffeine in logged foods, and the drinks without an amount. `rows`
    /// are the day of the log, so a cup after midnight counts on the day it is filed under.
    static func doses(rows: [LogEntryRow], food: FoodLog.Day, day: String) -> (doses: [(hour: Double, mg: Double)], unknown: Int) {
        let start = NoopCycleDay.date(day) ?? Calendar.current.startOfDay(for: Date())
        func hour(_ ts: Int) -> Double { Date(timeIntervalSince1970: TimeInterval(ts)).timeIntervalSince(start) / 3600 }
        var doses: [(hour: Double, mg: Double)] = []
        var unknown = rows.filter { ["tea", "energyDrink"].contains($0.item) }.count
        for cup in rows where cup.id.hasPrefix("caffeine-") {
            if let mg = cup.amount, let ts = cup.start { doses.append((hour(ts), mg)) } else { unknown += 1 }
        }
        for item in food.foods {
            if let mg = item.food.nutrients[.caffeine], mg > 0, let ts = item.entry.start { doses.append((hour(ts), mg)) }
        }
        return (doses.sorted { $0.hour < $1.hour }, unknown)
    }

    /// The same line the Timeline draws for late caffeine: eight hours before your usual bedtime.
    private var cutoffMinute: Int { LogTimeline.caffeineCutoff(bedtime: bedtime) }
    private var nowHour: Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
    }
    /// Bedtime past midnight is drawn on the same evening's axis.
    private var bedHour: Double { Double(bedtime < wake ? bedtime + 1440 : bedtime) / 60 }
    private var total: Double { doses.reduce(0) { $0 + $1.mg } }
    private var atBed: Double {
        CaffeineDecay.totalRemainingMg(doses.map { (doseMg: $0.mg, hoursElapsed: max(0, bedHour - $0.hour)) })
    }

    @Environment(\.noopKit) private var kit

    var body: some View {
        NoopIntakeCard(tint: NoopIntakeTone.caffeine) {
            NoopIntakeHeader(symbol: "cup.and.saucer.fill", tint: NoopIntakeTone.caffeine, title: "Caffeine",
                             detail: countLine, chevron: false)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(Int(total.rounded()))").noopCardFont(.outfit(NoopType.title1, weight: .medium)).foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                    .monospacedDigit()
                Text("mg today").noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                Spacer(minLength: 4)
                Label("Last by \(clock(cutoffMinute))", systemImage: "clock")
                    .noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(kit?.dotted == true ? NoopHTMLColor.copy : NoopIntakeTone.caffeine)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            if !doses.isEmpty {
                NoopCaffeineCurve(doses: doses, now: min(bedHour, max(Double(wake) / 60, nowHour)), cutoff: Double(cutoffMinute) / 60,
                                  bedtime: bedHour, tint: NoopIntakeTone.caffeine, drawn: drawn, start: Double(wake) / 60)
                    .frame(height: kit?.dotted == true ? 60 : 96)
                HStack {
                    Text(clock(wake)); Spacer(); Text("Bed \(clock(bedtime))")
                }
                .noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
                Text(atBed < 50 ? String(localized: "About \(Int(atBed.rounded())) mg will be left at bedtime. Under 50 mg leaves deep sleep alone.")
                                : String(localized: "About \(Int(atBed.rounded())) mg will still be in you at bedtime: enough to cut into deep sleep."))
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(unknown > 0 ? "Add an amount to a drink to see how long it stays with you."
                                 : "Your coffee, tea and energy drinks show here, with what is left by bedtime.")
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var countLine: String? {
        let n = doses.count + unknown
        guard n > 0 else { return nil }
        return n == 1 ? String(localized: "1 drink") : String(localized: "\(n) drinks")
    }

    private func clock(_ minute: Int) -> String {
        var d = DateComponents(); d.hour = (minute / 60) % 24; d.minute = minute % 60
        return (Calendar.current.date(from: d) ?? Date()).formatted(date: .omitted, time: .shortened)
    }
}

// MARK: Supplements

struct NoopIntakeStacksSlot: View {
    /// Read again each time the page comes back into view (the shell keeps it alive beneath pushed pages).
    @Environment(\.noopVisits) private var visits
    var navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    private let stacks = NoopStacksStore.shared
    @State private var editing = false

    @Environment(\.noopKit) private var kit

    var body: some View {
        NoopIntakeCard(tint: NoopIntakeTone.supplements) {
            Button { editing = true } label: {
                NoopIntakeHeader(symbol: "pills.fill", tint: NoopIntakeTone.supplements, title: "Supplements",
                                 detail: stacks.items.isEmpty ? nil : String(localized: "\(stacks.takenCount) of \(stacks.items.count)"))
            }
            .buttonStyle(NoopPlainHitStyle())
            if stacks.items.isEmpty {
                Text("Set up your stack once; tick each one off as you take it.")
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            } else {
                ForEach(stacks.items) { item in
                    let taken = stacks.taken(item)
                    Button { Task { await stacks.toggle(item, repo: repo, navigation: navigation) } } label: {
                        HStack(spacing: NoopSpace.s) {
                            if kit?.dotted == true { NoopKitTick(on: taken) } else {
                            Image(systemName: taken ? "checkmark.circle.fill" : "circle")
                                .font(NoopHTMLFont.sans(NoopType.body, weight: .medium))
                                .foregroundStyle(taken ? NoopIntakeTone.supplements : NoopHTMLColor.chevronDim)
                                .contentTransition(.symbolEffect(.replace))
                            }
                            Text(item.name.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(taken ? NoopHTMLColor.ink : NoopHTMLColor.inkSoft).lineLimit(1).minimumScaleFactor(0.85)
                            if !item.dose.isEmpty {
                                Text(item.dose).noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text(taken ? takenTime(item) : item.slot.title.noopLocalized)
                                .noopCardFont(.sans(NoopType.caption))
                                .foregroundStyle(NoopCardInk(kit?.dotted == true ? NoopHTMLColor.copy : taken ? NoopHTMLColor.muted : NoopIntakeTone.supplements))
                        }
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NoopPlainHitStyle())
                    .sensoryFeedback(.selection, trigger: taken)
                }
            }
        }
        .task(id: visits) { await stacks.reload(repo: repo) }
        .sheet(isPresented: $editing) { NoopStacksSheet(navigation: navigation).noopSheet() }
    }

    private func takenTime(_ item: NoopStacksStore.Item) -> String {
        guard let ts = stacks.takenRows.first(where: { $0.item == item.item })?.start else { return "" }
        return Date(timeIntervalSince1970: TimeInterval(ts)).formatted(date: .omitted, time: .shortened)
    }
}

// MARK: What moves your nights

struct NoopIntakeNightsSlot: View {
    let report: FoodBodyReport

    @Environment(\.noopKit) private var kit

    var body: some View {
        NoopIntakeCard(tint: NoopIntakeTone.nights) {
            NoopIntakeHeader(symbol: "moon.stars.fill", tint: NoopIntakeTone.nights, title: "What moves your nights", chevron: false)
            if report.isLearning {
                Text("Log full days and Aura compares them with your sleep, HRV and recovery.")
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: NoopSpace.s) {
                    if kit?.dotted == true { NoopKitDotAmount(fill: Double(report.pairedDays) / Double(FoodBodyEngine.daysNeeded)) } else {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.08))
                            Capsule().fill(NoopIntakeTone.nights)
                                .frame(width: geo.size.width * min(1, Double(report.pairedDays) / Double(FoodBodyEngine.daysNeeded)))
                        }
                    }
                    .frame(height: 6)
                    }
                    Text("\(report.pairedDays) of \(FoodBodyEngine.daysNeeded) nights").noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(.noopCardFaint).monospacedDigit().fixedSize()
                }
            } else if report.findings.isEmpty {
                Text("Nothing you eat moves your nights yet, across \(report.pairedDays) logged days.")
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            } else {
                ForEach(Array(report.findings.prefix(4).enumerated()), id: \.offset) { _, f in
                    HStack(alignment: .firstTextBaseline) {
                        Text(f.habit.title.noopLocalized).noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                        Spacer(minLength: 8)
                        if let kit, kit.spaced {
                            NoopKitVerdict(text: f.change.noopLocalized, color: f.effect.delta > 0 ? Color(hex: kit.scores.high) : NoopHTMLColor.warm)
                        } else {
                        Text(f.change.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(f.effect.delta > 0 ? NoopIntakeTone.supplements : NoopIntakeTone.caffeine)
                            .multilineTextAlignment(.trailing)
                        }
                    }
                    .frame(minHeight: 30)
                }
            }
        }
    }
}

/// One ring in the top row: value and word inside, the label under it.
struct NoopIntakeRing: View {
    let value: String
    let word: String
    let label: String
    let fraction: Double
    let tint: Color
    let drawn: Bool
    /// The ring's side; the Timeline's row uses a smaller one.
    var size: CGFloat = 76
    /// A score drawn as a dial of ticks (the Food score), so it reads apart from the amounts beside it.
    var dial = false
    /// Recovery, sleep and strain drawn in the wearer's Today ring design, nil for the gauge.
    var look: NoopRingLook? = nil
    /// Neon's ring in these colours, pale to deep, in place of the gauge.
    var hues: [UInt32]? = nil
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopOutlineFigures) private var figures
    @Environment(\.noopKit) private var kit
    /// A glass of liquid: only the figure stands on it, the word is under the name.
    private var glass: NoopThemeRecipe? { outline && figures && hues == nil && kit?.ring.glass == true ? kit : nil }

    private var line: CGFloat { size < 70 ? 5.5 : 7 }
    /// Degrees the gauge covers; the rest is the opening at the foot.
    static let sweep = 300.0
    /// The arc sits inside a raised plate.
    private var inset: CGFloat { size * 0.12 }

    /// Two shades of the ring's own colour family: a lighter start nudged one way round the hue wheel (teal → mint)
    /// and a deeper, richer end nudged the other (teal → sea), so the arc has depth without leaving its colour.
    static func shades(_ tint: Color) -> (start: Color, end: Color) {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(tint).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let wrap = { (x: CGFloat) in x - floor(x) }
        return (Color(hue: wrap(h - 0.04), saturation: s * 0.72, brightness: min(1, b * 1.16)),
                Color(hue: wrap(h + 0.025), saturation: min(1, s * 1.1), brightness: b * 0.9))
    }

    var body: some View {
        if let kit, kit.dotted {
            NoopKitPin(recipe: kit, value: value, word: word, label: label, fill: drawn ? fraction : 0,
                       color: dial ? kit.score(.recovery, fraction * 100) : look == nil ? .white : tint, small: size < 70)
        } else if let kit, let sand = kit.sand, size >= 70 {
            // A smaller ring stands in a row of the Timeline, too low for a jar.
            NoopKitJar(recipe: kit, value: value, word: word, label: label, fraction: fraction,
                       ramp: label == "Water" || label == "Supplements" ? kit.ramp(kit.tone(.neutral)) : kit.ramp(Color(hex: sand.food.from)))
        } else {
            gauge
        }
    }

    private var gauge: some View {
        let fill = drawn ? min(1, max(0, fraction)) : 0
        let shades = Self.shades(tint)
        return VStack(spacing: 8) {
            ZStack {
                if let hues { NoopNeonRingView(ring: .page(fill, hues), side: size) } else if NoopHeroFamily.current.recipe?.ring.style == .threads {
                    NoopThreadRing(life: value == "—" ? nil : min(1, max(0, fraction)), color: tint, seed: Double(label.count)).padding(inset * 0.5).opacity(drawn ? 1 : 0)
                } else if outline, figures { NoopOutlineRing(fill: fill, color: tint) } else {
                // A raised plate: lit from above, a fine edge catching the light,
                // a soft shadow under it. The colour lives only in the arc; the track is neutral.
                Circle()
                    .fill(LinearGradient(colors: [Color.white.opacity(0.085), Color.white.opacity(0.03)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().strokeBorder(LinearGradient(colors: [Color.white.opacity(0.12), Color.white.opacity(0.0)],
                                                                  startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.45), radius: 6, y: 3)
                Group {
                    if let look {
                        Circle().stroke(look.track, lineWidth: line)
                        if fill > 0 {
                            Circle()
                                .trim(from: 0, to: fill)
                                .stroke(AngularGradient(colors: look.arc, center: .center, startAngle: .degrees(-8),
                                                        endAngle: .degrees(360 * max(0.01, fill))),
                                        style: StrokeStyle(lineWidth: line, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .shadow(color: (look.arc.last ?? tint).opacity(look.glow), radius: 5)
                        }
                    } else if dial {
                        NoopRingDial(fill: fill, start: shades.start, end: shades.end, tick: line)
                            .padding(-inset * 0.45)
                    } else {
                        // An open gauge, as the dial: 300° from the lower left, open at the foot.
                        let sweep = Self.sweep / 360
                        Circle().trim(from: 0, to: sweep)
                            .stroke(Color.white.opacity(0.07), style: StrokeStyle(lineWidth: line, lineCap: .round))
                            .rotationEffect(.degrees(90 + (360 - Self.sweep) / 2))
                        if fill > 0 {
                            Circle()
                                .trim(from: 0, to: fill * sweep)
                                // Starts a little before 0°, so the rounded start takes the start shade.
                                .stroke(AngularGradient(colors: [shades.start, shades.end], center: .center,
                                                        startAngle: .degrees(-10), endAngle: .degrees(Self.sweep * max(0.01, fill))),
                                        style: StrokeStyle(lineWidth: line, lineCap: .round))
                                .rotationEffect(.degrees(90 + (360 - Self.sweep) / 2))
                                .shadow(color: shades.end.opacity(0.5), radius: 5)
                        }
                    }
                }
                .padding(inset)
                }
                if let glass {
                    Text(verbatim: value).font(glass.font(20)).lineLimit(1).minimumScaleFactor(0.6).noopKitOnGlass(glass).padding(.horizontal, NoopSpace.s)
                } else {
                VStack(spacing: 0) {
                    Text(value).noopCardFont(.title(size < 70 ? NoopType.footnote : NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    if !word.isEmpty {
                        Text(word.noopLocalized).noopCardFont(.sans(11, weight: .medium)).foregroundStyle(dial ? AnyShapeStyle(shades.start) : AnyShapeStyle(.noopCardMuted))
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, inset + line + 2)
                }
            }
            .frame(width: size, height: size)
            if let glass {
                VStack(spacing: 2) {
                    Text(label.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    Text(word.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(glass.quiet)
                }
                .lineLimit(1)
            } else {
                Text(label.noopLocalized).noopCardFont(.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label.noopLocalized))
        .accessibilityValue(Text(verbatim: "\(value) \(word.noopLocalized)"))
    }
}


/// A score as a dial: short ticks round the plate, lit from the start shade to the end shade up to the score.
struct NoopRingDial: View {
    let fill: Double
    let start: Color
    let end: Color
    let tick: CGFloat
    /// Hairline ticks over 300°, open at the foot (48 thick ticks read crowded).
    private let sweep = 300.0
    private var count: Int { 64 }

    var body: some View {
        GeometryReader { geo in
            let r = min(geo.size.width, geo.size.height) / 2
            let length = max(4, r * 0.17)
            ZStack {
                ForEach(0..<count, id: \.self) { i in
                    let at = Double(i) / Double(count - 1)
                    let lit = fill > 0 && at <= fill
                    Capsule()
                        .fill(lit ? Self.mix(start, end, at / max(fill, 0.01)) : Color.white.opacity(0.09))
                        .frame(width: r > 30 ? 1.5 : 1.1, height: length)
                        .offset(y: -(r - length / 2))
                        .rotationEffect(.degrees(180 + (360 - sweep) / 2 + sweep * at))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .shadow(color: end.opacity(0.35), radius: 3)
        }
    }

    static func mix(_ a: Color, _ b: Color, _ t: Double) -> Color {
        let ua = UIColor(a), ub = UIColor(b)
        var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        ua.getRed(&r1, green: &g1, blue: &b1, alpha: &a1); ub.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let k = CGFloat(min(1, max(0, t)))
        return Color(red: r1 + (r2 - r1) * k, green: g1 + (g2 - g1) * k, blue: b1 + (b2 - b1) * k)
    }
}

/// One score ring drawn the way Today's header draws it: a full circle from the top, that design's own track and
/// colours. Flat dials are plain, solid and band-coloured; donuts shade along the arc; gyro and the concentric
/// designs use their own palette.
struct NoopRingLook {
    let track: Color
    let arc: [Color]
    var glow = 0.4

    @MainActor static func of(_ metric: NoopRingMetric, recovery: Double?, style: NoopRingStyle?) -> NoopRingLook? {
        guard let style else { return nil }
        switch style {
        case .dials:
            let colour: Color
            switch metric {
            case .recovery:
                let r = recovery ?? 0
                colour = r >= 67 ? Color(hex: 0x16EC06) : r >= 34 ? Color(hex: 0xFFDE00) : Color(hex: 0xFF0026)
            case .sleep: colour = Color(hex: 0x7FA6C4)
            case .strain: colour = Color(hex: 0x0093E7)
            }
            return NoopRingLook(track: Color(hex: 0x32383D), arc: [colour, colour], glow: 0)
        case .donuts:
            let pair: [Color]
            switch metric {
            case .recovery: pair = [Color(hex: 0xE6F27A), Color(hex: 0x9BD93A)]
            case .sleep: pair = [Color(hex: 0xB7C8FF), Color(hex: 0x5B52E0)]
            case .strain: pair = [Color(hex: 0xFFE3A3), Color(hex: 0xF5B451)]
            }
            return NoopRingLook(track: Color.black.opacity(0.32), arc: pair, glow: 0.6)
        case .gyro:
            let c: Color
            switch metric {
            case .recovery: c = Color(hex: 0x3DE6A5)
            case .strain: c = Color(hex: 0xFF9F5A)
            case .sleep: c = Color(hex: 0x8F9BFF)
            }
            return NoopRingLook(track: Color.white.opacity(0.07), arc: [c.opacity(0.7), c])
        case .living, .segmented:
            switch metric {
            case .recovery: return NoopRingLook(track: Color.white.opacity(0.06), arc: [Color(hex: 0x1FC98A), NoopRingValues.recoveryColor])
            case .strain: return NoopRingLook(track: Color.white.opacity(0.06), arc: [NoopRingValues.strainCool, NoopRingValues.strainHot])
            case .sleep: return NoopRingLook(track: Color.white.opacity(0.06), arc: [Color(hex: 0x6F7BFF), NoopRingValues.sleepColor])
            }
        }
    }
}

/// The rings' own colours, kept apart from each other on one row (water and protein read as
/// one blue). Calories take the flame's orange; water is the app's water cyan (`NoopIntakeTone.water`).
enum NoopRingTone {
    static var calories: Color { NoopIntakeTone.own(\.food) ?? Color(hex: 0xFF8A3D) }
    static var water: Color { NoopIntakeTone.water }
    static let score = Color(hex: 0xB78CFF)
}

/// A tumbler: narrower at the foot.
struct NoopTumblerShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let inset = r.width * 0.14
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - inset, y: r.maxY - 4))
        p.addQuadCurve(to: CGPoint(x: r.maxX - inset - 4, y: r.maxY), control: CGPoint(x: r.maxX - inset, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + inset + 4, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX + inset, y: r.maxY - 4), control: CGPoint(x: r.minX + inset, y: r.maxY))
        p.closeSubpath()
        return p
    }
}


/// Caffeine in the body from 7 AM to bedtime: doses climb over 45 minutes, then halve every 5 hours.
struct NoopCaffeineCurve: View {
    let doses: [(hour: Double, mg: Double)]
    let now: Double
    let cutoff: Double
    let bedtime: Double
    let tint: Color
    let drawn: Bool
    /// The hour the curve starts: the wearer's usual wake-up.
    var start = 7.0
    @Environment(\.noopKit) private var kit

    private func level(_ h: Double) -> Double {
        doses.reduce(0) { sum, d in
            guard h > d.hour else { return sum }
            let t = h - d.hour
            let rise = min(1, t / 0.75)
            return sum + d.mg * rise * pow(0.5, max(0, t - 0.75) / 5)
        }
    }

    var body: some View {
        if kit?.dotted == true { NoopKitCaffeine(level: level, start: start, now: drawn ? now : start, bed: bedtime) } else { curve }
    }

    private var curve: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let span = bedtime - start
            var peak = 0.0
            let _ = { var h = start; while h <= bedtime { peak = max(peak, level(h)); h += 0.25 } }()
            let top = max(150, peak * 1.25)
            let x = { (hour: Double) in CGFloat((hour - start) / span) * w }
            let y = { (mg: Double) in h - CGFloat(mg / top) * h }
            let curve = Path { p in
                p.move(to: CGPoint(x: 0, y: h))
                var hour = start
                while hour <= bedtime { p.addLine(to: CGPoint(x: x(hour), y: y(level(hour)))); hour += 0.1 }
                p.addLine(to: CGPoint(x: w, y: h))
                p.closeSubpath()
            }
            ZStack(alignment: .topLeading) {
                if let sand = kit?.sand {
                    let steps = 60
                    NoopKitSandLine(points: (0...steps).map { i in
                        let part = Double(i) / Double(steps)
                        return (part, min(1, level(start + part * span) / top), i == 0)
                    }, parts: [(0, 1, sand.food.from)])
                } else {
                // Past: solid. Ahead: the same curve, faint, as a forecast.
                curve.fill(LinearGradient(colors: [tint.opacity(0.18), tint.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                curve.fill(LinearGradient(colors: [tint.opacity(0.55), tint.opacity(0.12)], startPoint: .top, endPoint: .bottom))
                    .mask(alignment: .leading) { Rectangle().frame(width: drawn ? x(now) : 0) }
                // The curve's edge, lit: bright over the past, faint ahead.
                let edge = Path { p in
                    var hour = start
                    p.move(to: CGPoint(x: 0, y: y(level(hour))))
                    while hour <= bedtime { p.addLine(to: CGPoint(x: x(hour), y: y(level(hour)))); hour += 0.1 }
                }
                edge.stroke(tint.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [2, 3]))
                edge.stroke(tint, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                    .shadow(color: tint.opacity(0.7), radius: 5)
                    .mask(alignment: .leading) { Rectangle().frame(width: drawn ? x(now) : 0) }
                }
                // 50 mg: the line under which sleep is not affected.
                Path { p in p.move(to: CGPoint(x: 0, y: y(50))); p.addLine(to: CGPoint(x: w, y: y(50))) }
                    .stroke(Color.white.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                marker(x(cutoff), h, "Cut-off", tint)
                marker(x(now), h, "Now", NoopHTMLColor.ink)
                Rectangle().fill(NoopHTMLColor.night).frame(width: 2, height: h).offset(x: w - 2)
            }
        }
    }

    private func marker(_ x: CGFloat, _ h: CGFloat, _ label: String, _ tint: Color) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(tint.opacity(0.7)).frame(width: 1, height: h).offset(x: x)
            Text(label).noopCardFont(.sans(11, weight: .semibold)).foregroundStyle(tint).fixedSize()
                .offset(x: x + 4, y: 0)
        }
    }
}


/// Premium dark canvas: not flat black. A deep green-black falls off from a soft glow of the page's
/// colour at the top, with a second, fainter glow lower down so long pages never go dead.
struct NoopPremiumBackdrop: View {
    let tint: Color
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x0E1413), Color(hex: 0x080B0B), Color(hex: 0x060808)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [tint.opacity(0.22), .clear], center: UnitPoint(x: 0.25, y: -0.05), startRadius: 0, endRadius: 420)
            RadialGradient(colors: [Color(hex: 0x8E9BFF).opacity(0.08), .clear], center: UnitPoint(x: 1.0, y: 0.55), startRadius: 0, endRadius: 380)
        }
    }
}

/// A lit card: light falls from above, so the top edge catches it and the face is a shade brighter at the
/// top; a wash of the card's colour sits in its top corner; a long, soft shadow lifts it off the canvas.
struct NoopPremiumSurface: ViewModifier {
    let tint: Color
    /// Over Today's weather sky the card is see-through like the tiles beside it.
    @Environment(\.noopSkyBehind) private var skyBehind
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        content
            .noopCardGround(
                ZStack {
                    if skyBehind {
                        shape.fill(LinearGradient(colors: [Color.white.opacity(0.075), Color.white.opacity(0.045)], startPoint: .top, endPoint: .bottom))
                    } else {
                        shape.fill(LinearGradient(colors: [Color(hex: 0x1A2120), Color(hex: 0x111615)], startPoint: .top, endPoint: .bottom))
                    }
                    shape.fill(RadialGradient(colors: [tint.opacity(0.16), .clear], center: .topLeading, startRadius: 0, endRadius: 260))
                }
                .shadow(color: .black.opacity(skyBehind ? 0.18 : 0.55), radius: 22, y: 12)
            )
            .noopCardRim(
                // A quiet white edge, brightest where the light falls (the coloured rim was too much, 11 Nov 2026).
                shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.04), Color.white.opacity(0.02)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1)
            )
    }
}

/// A small glossy sphere holding a symbol: the colour's gradient, a highlight at the top, a soft glow under.
struct NoopGlossDisc: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 30
    @Environment(\.noopKit) private var kit

    var body: some View {
        if kit?.dotted == true {
            Image(systemName: symbol).font(.system(size: size * 0.6, weight: .medium)).foregroundStyle(.white).frame(width: size, height: size)
        } else {
            disc
        }
    }

    private var disc: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [tint, tint.opacity(0.62)], startPoint: .top, endPoint: .bottom))
            Circle().fill(LinearGradient(colors: [Color.white.opacity(0.45), .clear], startPoint: .top, endPoint: .center))
                .padding(size * 0.08).blendMode(.plusLighter).opacity(0.6)
            Image(systemName: symbol)
                .font(.system(size: size * 0.46, weight: .bold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
        }
        .frame(width: size, height: size)
        .shadow(color: tint.opacity(0.45), radius: 8, y: 2)
    }
}
