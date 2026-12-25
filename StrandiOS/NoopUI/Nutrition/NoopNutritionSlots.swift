import SwiftUI
import WhoopStore

// MARK: - Nutrition slots (9 Nov 2026)
//
// The cards the wearer can add to Nutrition beside the header and the older cards: Goals, What you ate,
// Net energy and Today in one card. Each reads only what the page already loaded and draws in once with
// the page (`drawn`); after that, numbers roll and bars glide when food goes in, and nothing moves while
// you only look.

/// The frame every slot shares: a title row (with a chevron when the card opens something) over content.
struct NoopNutritionSlotCard<Content: View>: View {
    var title: String?
    var trailing: String? = nil
    var action: (() -> Void)? = nil
    @ViewBuilder var content: Content

    var body: some View {
        let card = VStack(alignment: .leading, spacing: NoopSpace.m) {
            if let title {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title.noopLocalized)
                        .noopCardFont(.sans(NoopType.body, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Spacer(minLength: 0)
                    if let trailing {
                        Text(trailing)
                            .noopCardFont(.sans(NoopType.caption, weight: .medium))
                            .foregroundStyle(.noopCardFaint)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    if action != nil {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.noopCardFaint)
                    }
                }
            }
            content
        }
        .padding(NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))

        if let action {
            Button(action: action) { card }.buttonStyle(NoopHTMLPressStyle())
        } else {
            card
        }
    }
}

// MARK: Goals

/// Calories left with the week beside it, then what is left of each macro.
struct NoopNutritionGoalsSlot: View {
    let eaten: Nutrients
    let targets: NutritionTargets
    /// Seven days, oldest first; the last is today.
    let week: [(day: String, kcal: Double)]
    let drawn: Bool
    let open: () -> Void

    private var kcal: Double { eaten[.energy] ?? eaten.energyFromMacros }
    private var left: Double { targets.calories - kcal }

    var body: some View {
        NoopNutritionSlotCard(title: "Goals", action: open) {
            HStack(alignment: .bottom, spacing: NoopSpace.m) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Calories".noopLocalized)
                        .noopCardFont(.sans(NoopType.caption, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.copy)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(Int(abs(left).rounded()).formatted())
                            .noopCardFont(.outfit(NoopType.title2, weight: .medium))
                            .foregroundStyle(left >= 0 ? NoopHTMLColor.ink : NoopHTMLColor.warm)
                            .monospacedDigit()
                            .contentTransition(.numericText(value: left))
                        Text((left >= 0 ? String(localized: "kcal left") : String(localized: "kcal over")).noopLocalized)
                            .noopCardFont(.sans(NoopType.footnote, weight: .medium))
                            .foregroundStyle(NoopHTMLColor.copy)
                    }
                    Text("\(Int(kcal.rounded()).formatted()) of \(Int(targets.calories).formatted())")
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(.noopCardFaint)
                        .monospacedDigit()
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                NoopNutritionWeekBars(days: week, today: kcal, goal: targets.calories, drawn: drawn)
                    .frame(width: 148, height: 62)
            }
            HStack(spacing: NoopSpace.xs) {
                ForEach(Nutrient.macros, id: \.self) { n in macroTile(n) }
            }
        }
    }

    private func macroTile(_ n: Nutrient) -> some View {
        let p = targets.progress(n, eaten: eaten)
        let left = p?.left ?? 0
        return HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(NoopMacroTone.name(n).noopLocalized)
                    .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Text(NoopMacroTone.left(n, left, word: "left").text)
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(NoopNeonInk(NoopMacroTone.left(n, left, word: "left").color))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.numericText(value: left))
            }
            Spacer(minLength: 0)
            NoopProgressRing(fraction: drawn ? (p?.fraction ?? 0) : 0, tint: NoopMacroTone.color(n), width: 3.5)
                .frame(width: 20, height: 20)
                .padding(.top, 1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Seven small bars against a dotted goal line, with each day's initial under it. Today is lit: green on
/// or under the goal, warm past it.
struct NoopNutritionWeekBars: View {
    let days: [(day: String, kcal: Double)]
    /// Today's calories as the page has them now (the week is read on load and lags a fresh log).
    let today: Double
    let goal: Double
    let drawn: Bool

    private var values: [Double] {
        guard !days.isEmpty else { return [] }
        return days.dropLast().map(\.kcal) + [today]
    }

    var body: some View {
        let top = max(goal * 1.2, values.max() ?? 0, 1)
        VStack(spacing: 4) {
            GeometryReader { geo in
                let h = geo.size.height
                ZStack(alignment: .bottomLeading) {
                    Path { p in
                        let y = h - h * goal / top
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: geo.size.width, y: y))
                    }
                    .stroke(NoopHTMLColor.inkSoft.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                            let isToday = i == values.count - 1
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(isToday ? (v > goal * 1.1 ? NoopHTMLColor.warm : v >= goal * 0.9 ? NoopHTMLColor.green : NoopHTMLColor.aqua)
                                              : Color.white.opacity(v > 0 ? 0.2 : 0.06))
                                .frame(height: max(3, h * (drawn ? v / top : 0)))
                                .frame(maxWidth: .infinity)
                                .noopAnimation(.spring(duration: 0.6, bounce: 0.1).delay(Double(i) * 0.035), value: drawn)
                                .noopAnimation(NoopMotion.glide, value: v)
                        }
                    }
                }
            }
            HStack(spacing: 6) {
                ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                    Text(initial(d.day))
                        .noopCardFont(.sans(11, weight: i == days.count - 1 ? .bold : .medium))
                        .foregroundStyle(NoopCardInk(i == days.count - 1 ? NoopHTMLColor.ink : NoopHTMLColor.muted))
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Calories this week")
        .accessibilityValue(values.map { "\(Int($0))" }.joined(separator: ", "))
    }

    private func initial(_ day: String) -> String {
        guard let date = NoopCycleDay.date(day) else { return "" }
        return NoopWeekdayText.initial(of: date)
    }
}

// MARK: What you ate

/// Protein, carbs and fat as dot grids that fill toward their goals. A tap on g / % switches the figures.
struct NoopNutritionDotsSlot: View {
    let eaten: Nutrients
    let targets: NutritionTargets
    let drawn: Bool
    var open: (() -> Void)? = nil
    @AppStorage("noop.nutrition.dots.percent") private var percent = false

    var body: some View {
        NoopNutritionSlotCard(title: nil) {
            HStack(alignment: .firstTextBaseline) {
                Text("What you ate".noopLocalized)
                    .noopCardFont(.sans(NoopType.body, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                unitSwitch
            }
            HStack(alignment: .top, spacing: NoopSpace.m) {
                ForEach(Nutrient.macros, id: \.self) { n in column(n) }
            }
            .contentShape(Rectangle())
            .noopPressableCard { open?() }
            .accessibilityAction(named: "Nutrition facts") { open?() }
        }
    }

    private var unitSwitch: some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { isPercent in
                Text(isPercent ? "%" : "g")
                    .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(percent == isPercent ? NoopHTMLColor.canvas : NoopHTMLColor.inkSoft)
                    .frame(width: 30, height: 24)
                    .background {
                        if percent == isPercent {
                            Capsule().fill(NoopHTMLColor.ink).matchedGeometryEffect(id: "unit", in: unitSpace)
                        }
                    }
                    .contentShape(Capsule())
                    .onTapGesture { noopWithAnimation(NoopMotion.pop) { percent = isPercent } }
                    .accessibilityAddTraits(percent == isPercent ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(2)
        .background(Color.white.opacity(0.07), in: Capsule())
        .frame(minHeight: 44)
        .sensoryFeedback(.selection, trigger: percent)
        .accessibilityElement()
        .accessibilityLabel("Show figures as")
        .accessibilityValue(percent ? "percent of goal" : "grams")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { percent.toggle() }
    }

    @Namespace private var unitSpace

    private func column(_ n: Nutrient) -> some View {
        let p = targets.progress(n, eaten: eaten)
        let fraction = p?.fraction ?? 0
        let grams = p?.eaten ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            NoopDotGrid(fraction: drawn ? fraction : 0, tint: NoopMacroTone.color(n))
                .aspectRatio(10 / 7, contentMode: .fit)
                .noopAnimation(.smooth(duration: 0.9), value: drawn ? fraction : 0)
            Group {
                if percent {
                    Text("\(Int((fraction * 100).rounded()))%")
                        .contentTransition(.numericText(value: fraction))
                } else {
                    Text("\(grams.formatted(.number.precision(.fractionLength(0...1)))) g")
                        .contentTransition(.numericText(value: grams))
                }
            }
            .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
            .foregroundStyle(fraction > 1.1 && n != .protein ? NoopHTMLColor.warm : NoopHTMLColor.ink)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            HStack(spacing: 4) {
                Text(NoopMacroTone.name(n).noopLocalized)
                    .foregroundStyle(NoopNeonInk(NoopMacroTone.color(n)))
                Text("of \(Int((p?.goal ?? 0).rounded())) g")
                    .foregroundStyle(.noopCardFaint)
                    .monospacedDigit()
            }
            .noopCardFont(.sans(NoopType.caption, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.85)
            .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A 10 × 7 grid of dots lit from the bottom row up, left to right, to `fraction`. The dot at the edge of
/// the fill grows with its share, so the fill moves smoothly instead of a dot at a time. Past the goal the
/// whole grid is lit and the overflow laps again in white.
struct NoopDotGrid: View {
    var fraction: Double
    let tint: Color

    var body: some View {
        ZStack {
            NoopDotGridShape(fraction: 1, cols: 10, rows: 7).fill(tint.opacity(0.13))
            NoopDotGridShape(fraction: min(1, fraction), cols: 10, rows: 7).fill(tint)
            if fraction > 1 {
                NoopDotGridShape(fraction: min(1, fraction - 1), cols: 10, rows: 7, scale: 0.42)
                    .fill(Color.white.opacity(0.85))
            }
        }
        .accessibilityHidden(true)
    }
}

struct NoopDotGridShape: Shape {
    var fraction: Double
    let cols: Int
    let rows: Int
    var scale: CGFloat = 1

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let cw = rect.width / CGFloat(cols), rh = rect.height / CGFloat(rows)
        let d = min(cw, rh) * 0.64 * scale
        let lit = max(0, fraction) * Double(cols * rows)
        for r in 0..<rows {
            for c in 0..<cols {
                // Bottom row first, left to right.
                let index = Double((rows - 1 - r) * cols + c)
                let share = min(1, max(0, lit - index))
                guard share > 0 else { continue }
                let size = d * CGFloat(share)
                let x = rect.minX + cw * (CGFloat(c) + 0.5), y = rect.minY + rh * (CGFloat(r) + 0.5)
                path.addEllipse(in: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size))
            }
        }
        return path
    }
}

// MARK: Net energy on one bar

/// Eaten minus burned on a scale from a 500 kcal deficit to a 500 kcal surplus: a knob on one bar.
struct NoopNutritionNetSlot: View {
    let eaten: Double
    let burned: Double
    let drawn: Bool

    private var net: Double { eaten - burned }

    var body: some View {
        NoopNutritionSlotCard(title: nil) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text((net > 0.5 ? "+" : net < -0.5 ? "−" : "") + Int(abs(net).rounded()).formatted())
                            .noopCardFont(.outfit(NoopType.title2, weight: .medium))
                            .foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                            .monospacedDigit()
                            .contentTransition(.numericText(value: net))
                        Text("kcal").noopCardFont(.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                    }
                    Text(verdict.noopLocalized)
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .contentTransition(.opacity)
                }
                Spacer(minLength: NoopSpace.xs)
                VStack(alignment: .trailing, spacing: 6) {
                    figure("flame.fill", burned, NoopHTMLColor.amber, "Burned")
                    figure("fork.knife", eaten, NoopHTMLColor.aqua, "Eaten")
                }
            }
            NoopNetEnergyScale(net: drawn ? net : 0)
                .noopAnimation(.spring(duration: 0.9, bounce: 0.12), value: drawn ? net : 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var verdict: String {
        let size = abs(net)
        if size < 100 { return String(localized: "Net energy · in balance") }
        if size < 500 { return net < 0 ? String(localized: "Net energy · a small deficit") : String(localized: "Net energy · a small surplus") }
        return net < 0 ? String(localized: "Net energy · a large deficit") : String(localized: "Net energy · a large surplus")
    }

    private func figure(_ symbol: String, _ value: Double, _ tint: Color, _ label: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
            Text(Int(value.rounded()).formatted())
                .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .monospacedDigit()
                .contentTransition(.numericText(value: value))
        }
        .accessibilityLabel("\(label) \(Int(value.rounded())) kilocalories")
    }
}

/// The bar itself: deficit in cool blue on the left, balance in green at the centre, surplus in warm on
/// the right; a white knob sits at the day's net. Past ±500 the knob rests at the end with a small arrow.
struct NoopNetEnergyScale: View, Animatable {
    var net: Double
    static let range: Double = 500

    var animatableData: Double {
        get { net }
        set { net = newValue }
    }

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                let w = geo.size.width
                let knob: CGFloat = 18
                let t = CGFloat(max(-1, min(1, net / Self.range)))
                let x = (w - knob) / 2 + (w - knob) / 2 * t
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(colors: [NoopHTMLColor.night, NoopHTMLColor.blueLight, NoopHTMLColor.green,
                                                      NoopHTMLColor.warm, NoopHTMLColor.amber],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(height: 8)
                        .opacity(0.9)
                    // Centre tick: zero.
                    Rectangle().fill(Color.white.opacity(0.55)).frame(width: 1.5, height: 14).offset(x: w / 2 - 0.75)
                    Circle()
                        .fill(.white)
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.18), lineWidth: 0.5))
                        .overlay {
                            if abs(net) > Self.range {
                                Image(systemName: net > 0 ? "chevron.right" : "chevron.left")
                                    .font(.system(size: 8, weight: .heavy))
                                    .foregroundStyle(Color.black.opacity(0.6))
                            }
                        }
                        .frame(width: knob, height: knob)
                        .shadow(color: .black.opacity(0.45), radius: 5, y: 1)
                        .offset(x: x)
                }
                .frame(height: knob)
            }
            .frame(height: 18)
            HStack {
                ForEach(["−500", "−250", "0", "+250", "+500"], id: \.self) { t in
                    Text(t).frame(maxWidth: .infinity)
                }
            }
            .noopCardFont(.sans(11, weight: .medium))
            .foregroundStyle(.noopCardFaint)
            .monospacedDigit()
            .padding(.horizontal, -NoopSpace.xs)
        }
        .accessibilityHidden(true)
    }
}

// MARK: Today in one card

/// The whole day at a glance: a small calorie ring with the three macros and water as bars beside it, the
/// net energy bar under them.
struct NoopNutritionTodaySlot: View {
    let eaten: Nutrients
    let targets: NutritionTargets
    let waterMl: Double
    let burned: Double?
    let drawn: Bool
    var open: (() -> Void)? = nil
    /// Water tracking off: no water bar.
    @AppStorage(NoopHydration.key) private var waterOn = true

    private var kcal: Double { eaten[.energy] ?? eaten.energyFromMacros }

    var body: some View {
        NoopNutritionSlotCard(title: nil, action: open) {
            HStack(alignment: .center, spacing: NoopSpace.l) {
                ring.frame(width: 118, height: 118)
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(Nutrient.macros, id: \.self) { n in
                        let p = targets.progress(n, eaten: eaten)
                        bar(NoopMacroTone.name(n), p?.eaten ?? 0, p?.goal ?? 0, "g", NoopMacroTone.color(n))
                    }
                    if waterOn { bar("Water", waterMl / 1000, targets.water / 1000, "L", NoopHTMLColor.blueLight, decimals: true) }
                }
            }
            if let burned {
                Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
                HStack(alignment: .firstTextBaseline) {
                    Text("Net energy".noopLocalized)
                        .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.copy)
                    Spacer()
                    let net = kcal - burned
                    Text((net > 0.5 ? "+" : net < -0.5 ? "−" : "") + "\(Int(abs(net).rounded()).formatted()) kcal")
                        .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: net))
                }
                NoopNetEnergyScale(net: drawn ? kcal - burned : 0)
                    .noopAnimation(.spring(duration: 0.9, bounce: 0.12), value: drawn ? kcal - burned : 0)
            }
        }
    }

    private var ring: some View {
        let fraction = targets.calories > 0 ? kcal / targets.calories : 0
        let left = targets.calories - kcal
        return ZStack {
            NoopProgressRing(fraction: drawn ? fraction : 0, tint: fraction > 1.05 ? NoopHTMLColor.warm : fraction >= 0.9 ? NoopHTMLColor.green : NoopHTMLColor.aqua, width: 9)
            VStack(spacing: 0) {
                Text(Int(abs(left).rounded()).formatted())
                    .noopCardFont(.outfit(NoopType.title3, weight: .medium))
                    .foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: left))
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                Text((left >= 0 ? String(localized: "kcal left") : String(localized: "kcal over")).noopLocalized)
                    .noopCardFont(.sans(11, weight: .medium))
                    .foregroundStyle(left >= 0 ? NoopHTMLColor.copy : NoopHTMLColor.warm)
            }
            .padding(.horizontal, 14)
        }
        .accessibilityElement(children: .combine)
    }

    private func bar(_ name: String, _ value: Double, _ goal: Double, _ unit: String, _ tint: Color,
                     decimals: Bool = false) -> some View {
        let f = goal > 0 ? value / goal : 0
        let fmt: (Double) -> String = { decimals ? $0.formatted(.number.precision(.fractionLength(1))) : Int($0.rounded()).formatted() }
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(name.noopLocalized)
                    .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Spacer(minLength: 4)
                Text("\(fmt(value)) / \(fmt(goal)) \(unit)")
                    .noopCardFont(.sans(12, weight: .medium))
                    .foregroundStyle(f > 1.1 && unit == "g" ? NoopHTMLColor.warm : NoopHTMLColor.copy)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: value))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(tint.opacity(0.14))
                    Capsule().fill(tint)
                        .frame(width: value > 0 ? max(5, geo.size.width * min(1, drawn ? f : 0)) : 0)
                        .noopAnimation(NoopMotion.driftLong, value: drawn ? f : 0)
                }
            }
            .frame(height: 5)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Meals

/// The day's food grouped into meals by the time it was eaten, each meal with its calories and a thin bar of
/// its protein, carbs and fat. A row opens that food; + adds one.
struct NoopNutritionMealsSlot: View {
    let foods: [(entry: LogEntryRow, food: FoodLogRow)]
    let add: () -> Void
    let edit: (LogEntryRow, FoodLogRow) -> Void

    private struct Meal: Identifiable {
        let name: String
        var items: [(entry: LogEntryRow, food: FoodLogRow)]
        var id: String { name }
        var first: Int { items.compactMap(\.entry.start).min() ?? 0 }
        func total(_ n: Nutrient) -> Double {
            items.reduce(0) { $0 + ($1.food.nutrients[n] ?? (n == .energy ? $1.food.nutrients.energyFromMacros : 0)) }
        }
    }

    private var meals: [Meal] {
        var byName: [String: Meal] = [:]
        for item in foods {
            let date = Date(timeIntervalSince1970: TimeInterval(item.entry.start ?? item.entry.createdAt))
            let name = FoodLog.mealName(at: date)
            byName[name, default: Meal(name: name, items: [])].items.append(item)
        }
        return byName.values
            .map { var m = $0; m.items.sort { ($0.entry.start ?? 0) < ($1.entry.start ?? 0) }; return m }
            .sorted { $0.first < $1.first }
    }

    var body: some View {
        NoopNutritionSlotCard(title: nil) {
            HStack {
                Text("Meals".noopLocalized)
                    .noopCardFont(.sans(NoopType.body, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                NoopIconButton(systemImage: "plus", size: .small, label: "Add food") { add() }
            }
            if foods.isEmpty {
                Text("Breakfast, lunch and dinner gather here as you log them.".noopLocalized)
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: NoopSpace.m) {
                    ForEach(meals) { meal in mealBlock(meal) }
                }
            }
        }
    }

    private func mealBlock(_ meal: Meal) -> some View {
        let kcal = meal.total(.energy)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(meal.name.noopLocalized)
                    .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize()
                if meal.first > 0 {
                    Text(Date(timeIntervalSince1970: TimeInterval(meal.first)).formatted(date: .omitted, time: .shortened))
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(.noopCardFaint)
                        .fixedSize()
                }
                Spacer()
                Text("\(Int(kcal.rounded()).formatted()) kcal")
                    .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: kcal))
            }
            macroSplit(meal)
            VStack(spacing: 0) {
                ForEach(meal.items, id: \.entry.id) { item in
                    Button { edit(item.entry, item.food) } label: { row(item.food) }
                        .buttonStyle(NoopPlainHitStyle())
                        .transition(.opacity.combined(with: .offset(y: -6)))
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
    }

    /// Protein, carbs and fat of one meal by their calories, on one thin bar.
    private func macroSplit(_ meal: Meal) -> some View {
        let parts: [(Nutrient, Double)] = [(.protein, meal.total(.protein) * 4), (.carbs, meal.total(.carbs) * 4), (.fat, meal.total(.fat) * 9)]
        let sum = max(1, parts.reduce(0) { $0 + $1.1 })
        return GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(parts, id: \.0) { n, v in
                    if v > 0 {
                        Capsule().fill(NoopMacroTone.color(n))
                            .frame(width: max(3, (geo.size.width - 4) * v / sum))
                    }
                }
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }

    private func row(_ f: FoodLogRow) -> some View {
        HStack(spacing: 10) {
            Text(f.name)
                .noopCardFont(.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.ink)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(Int((f.nutrients[.energy] ?? f.nutrients.energyFromMacros).rounded()).formatted())
                .noopCardFont(.sans(NoopType.footnote, weight: .medium))
                .foregroundStyle(NoopHTMLColor.copy)
                .monospacedDigit()
        }
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }
}

// MARK: Food quality contributors

/// What moved today's food quality score, one row per food group: its own icon, then points either side of a
/// centre line, green to the right for what helped and warm to the left for what cost. Opens the score sheet.
struct NoopNutritionContributorsSlot: View {
    let quality: FoodQuality
    let drawn: Bool
    let open: () -> Void

    private var rows: [FoodQuality.Contribution] {
        quality.contributions.filter { abs($0.points) >= 0.5 }
            .sorted { $0.points == $1.points ? $0.group.rawValue < $1.group.rawValue : $0.points > $1.points }
    }

    private var trailing: String? {
        guard let score = quality.score else { return nil }
        let word: String = switch quality.band {
        case .low: "low"
        case .fair: "fair"
        case .optimal: "optimal"
        case nil: ""
        }
        return "\(score) · \(word.noopLocalized)"
    }

    var body: some View {
        NoopNutritionSlotCard(title: "Food quality", trailing: trailing, action: open) {
            if quality.score == nil {
                Text(String(localized: "Log \(Int(quality.toUnlock.rounded()).formatted()) kcal more to see what moves today's score"))
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            } else if rows.isEmpty {
                Text("Nothing has moved the score yet today.".noopLocalized)
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
            } else {
                VStack(spacing: 10) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, c in row(c, index: i) }
                }
            }
        }
    }

    private func row(_ c: FoodQuality.Contribution, index: Int) -> some View {
        let shown = drawn ? c.points : 0
        return HStack(spacing: 10) {
            Image("food-\(c.group.rawValue)")
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            Text(c.group.name.noopLocalized)
                .noopCardFont(.sans(NoopType.footnote, weight: .medium))
                .foregroundStyle(NoopHTMLColor.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 6)
            NoopContributionBar(points: shown)
                .frame(width: 92, height: 10)
                .noopAnimation(.spring(duration: 0.7, bounce: 0.1).delay(Double(index) * 0.04), value: shown)
            Text(c.points > 0 ? "+\(Int(c.points.rounded()))" : "−\(Int((-c.points).rounded()))")
                .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(c.points > 0 ? NoopHTMLColor.green : NoopHTMLColor.warm)
                .monospacedDigit()
                .frame(width: 32, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Points from −10 to +10 either side of a centre tick.
struct NoopContributionBar: View, Animatable {
    var points: Double

    var animatableData: Double {
        get { points }
        set { points = newValue }
    }

    var body: some View {
        GeometryReader { geo in
            let half = geo.size.width / 2
            let len = half * CGFloat(min(10, abs(points)) / 10)
            ZStack {
                Capsule().fill(Color.white.opacity(0.07)).frame(height: 6)
                Capsule().fill(points >= 0 ? NoopHTMLColor.green : NoopHTMLColor.warm)
                    .frame(width: max(len, abs(points) < 0.05 ? 0 : 6), height: 6)
                    .offset(x: points >= 0 ? len / 2 : -len / 2)
                Rectangle().fill(Color.white.opacity(0.3)).frame(width: 1.5, height: 10)
            }
            .frame(maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}

// MARK: Trends

/// One logged day for the trend slots.
struct NutritionTrendDay: Equatable {
    var day: String
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var quality: Int?
    var burned: Double?
}

extension NutritionTrendDay {
    /// The last `days` days that have food logged, oldest first. Today is left out: it is not over yet.
    @MainActor
    static func load(repo: Repository, profile: ProfileStore, targets: NutritionTargets, today: String,
                     days: Int = 30) async -> [NutritionTrendDay] {
        let cal = Calendar.current
        guard let end = NoopCycleDay.date(today),
              let first = cal.date(byAdding: .day, value: -days, to: end),
              let last = cal.date(byAdding: .day, value: -1, to: end) else { return [] }
        let byDay = await repo.foodDays(from: Repository.localDayKey(first), to: Repository.localDayKey(last))
        let person = NutritionNow.person(profile)
        let now = Date()
        return byDay.keys.sorted().compactMap { key in
            guard let food = byDay[key], !food.isEmpty else { return nil }
            let t = food.total
            let quality = FoodQuality.score(foods: food.foods.map(\.food), targets: targets).score
            let burned = NoopCycleDay.energy(days: repo.days, key: key, profile: person, now: now, isPast: true,
                                              sources: repo.energySources).totalBurnedSoFar
            return NutritionTrendDay(day: key, kcal: t[.energy] ?? t.energyFromMacros, protein: t[.protein] ?? 0,
                                     carbs: t[.carbs] ?? 0, fat: t[.fat] ?? 0, quality: quality, burned: burned)
        }
    }
}

/// Food quality, macros and net energy over the last 30 days, each as a figure beside a small chart.
struct NoopNutritionTrendsSlot: View {
    let days: [NutritionTrendDay]
    let drawn: Bool

    var body: some View {
        NoopNutritionSlotCard(title: "Trends", trailing: "Last 30 days") {
            if days.count < 3 {
                Text("Log food on three days to see your trends.".noopLocalized)
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
            } else {
                VStack(spacing: 0) {
                    qualityRow
                    divider
                    macrosRow
                    if days.contains(where: { $0.burned != nil }) {
                        divider
                        netRow
                    }
                }
            }
        }
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1).padding(.vertical, NoopSpace.s)
    }

    private func row<Chart: View>(_ title: String, _ value: String, _ note: String, @ViewBuilder chart: () -> Chart) -> some View {
        HStack(alignment: .center, spacing: NoopSpace.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.noopLocalized)
                    .noopCardFont(.sans(NoopType.caption, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.copy)
                Text(value)
                    .noopCardFont(.outfit(NoopType.title3, weight: .medium))
                    .foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(note.noopLocalized)
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(.noopCardFaint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            chart()
                .frame(width: 140, height: 52)
                .opacity(drawn ? 1 : 0)
                .scaleEffect(x: 1, y: drawn ? 1 : 0.4, anchor: .bottom)
                .noopAnimation(NoopMotion.driftLong, value: drawn)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Rows

    private var qualityRow: some View {
        let scores = days.compactMap(\.quality).map(Double.init)
        let avg = scores.isEmpty ? 0 : scores.reduce(0, +) / Double(scores.count)
        return row("Food quality", scores.isEmpty ? "—" : "\(Int(avg.rounded()))", direction(scores, unit: "")) {
            NoopSparkline(values: scores, color: NoopHTMLColor.green)
        }
    }

    private var macrosRow: some View {
        let avg = days.reduce(0) { $0 + $1.protein + $1.carbs + $1.fat } / Double(days.count)
        let p = days.reduce(0) { $0 + $1.protein } / Double(days.count)
        return row("Macros", "\(Int(avg.rounded())) g", String(localized: "a day, \(Int(p.rounded())) g of it protein")) {
            NoopMacroTrendBars(days: Array(days.suffix(20)))
        }
    }

    private var netRow: some View {
        let nets = days.compactMap { d in d.burned.map { d.kcal - $0 } }
        let avg = nets.isEmpty ? 0 : nets.reduce(0, +) / Double(nets.count)
        let word = abs(avg) < 100 ? String(localized: "a day on average, in balance") : avg < 0 ? String(localized: "a day on average, a deficit") : String(localized: "a day on average, a surplus")
        let value = (avg > 0.5 ? "+" : avg < -0.5 ? "−" : "") + "\(Int(abs(avg).rounded()).formatted()) kcal"
        return row("Net energy", value, word) {
            NoopNetTrendBars(values: Array(nets.suffix(20)))
        }
    }

    /// "rising", "falling" or "steady": the second half of the period against the first.
    private func direction(_ v: [Double], unit: String) -> String {
        guard v.count >= 4 else { return String(localized: "a day on average") }
        let half = v.count / 2
        let a = v.prefix(half).reduce(0, +) / Double(half), b = v.suffix(v.count - half).reduce(0, +) / Double(v.count - half)
        return b - a > 4 ? String(localized: "rising this month") : a - b > 4 ? String(localized: "falling this month") : String(localized: "steady this month")
    }
}

/// Each day's protein, carbs and fat by calories, stacked, scaled to the busiest day.
struct NoopMacroTrendBars: View {
    let days: [NutritionTrendDay]

    var body: some View {
        let top = max(1, days.map { $0.protein * 4 + $0.carbs * 4 + $0.fat * 9 }.max() ?? 1)
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                    VStack(spacing: 1) {
                        Rectangle().fill(NoopMacroTone.color(.fat)).frame(height: geo.size.height * d.fat * 9 / top)
                        Rectangle().fill(NoopMacroTone.color(.carbs)).frame(height: geo.size.height * d.carbs * 4 / top)
                        Rectangle().fill(NoopMacroTone.color(.protein)).frame(height: geo.size.height * d.protein * 4 / top)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

/// Each day's net energy as a bar up (surplus, warm) or down (deficit, cool) from a centre line.
struct NoopNetTrendBars: View {
    let values: [Double]

    var body: some View {
        let top = max(250, values.map(abs).max() ?? 250)
        GeometryReader { geo in
            let half = geo.size.height / 2
            ZStack {
                Rectangle().fill(Color.white.opacity(0.18)).frame(height: 1)
                HStack(alignment: .center, spacing: 3) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, v in
                        let h = max(2, half * CGFloat(abs(v) / top))
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(v >= 0 ? NoopHTMLColor.warm : NoopHTMLColor.blueLight)
                            .frame(height: h)
                            .offset(y: v >= 0 ? -h / 2 : h / 2)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}
