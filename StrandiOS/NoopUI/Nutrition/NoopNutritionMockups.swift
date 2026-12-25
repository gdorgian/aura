#if DEBUG
import SwiftUI
import StrandDesign
import WhoopStore

// MARK: - Nutrition redesign concepts (11 Nov 2026)
//
// `--noop-nutrition-concept a|b|c` opens one; the tabs at the top switch in place. Sample data only.
// A: the day as one timeline with the strap's events. B: a fuel orb in Today's language. C: editorial type.

struct NoopConceptMeal: Identifiable {
    let name: String
    let minute: Int
    let foods: [(name: String, kcal: Int)]
    let p: Int, c: Int, f: Int
    var id: String { name }
    var kcal: Int { foods.reduce(0) { $0 + $1.kcal } }
    var time: String { NoopConceptData.clock(minute) }
}

enum NoopConceptData {
    static let goal = 2188, burned = 1620
    static let goals = (p: 120, c: 263, f: 73)
    static let water = (ml: 1500, goal: 2500)
    static let now = 17 * 60 + 30
    static let meals: [NoopConceptMeal] = [
        NoopConceptMeal(name: "Breakfast", minute: 8 * 60 + 10,
                        foods: [("Greek yogurt", 180), ("Oats", 150), ("Blueberries", 40)], p: 24, c: 52, f: 8),
        NoopConceptMeal(name: "Lunch", minute: 13 * 60 + 5,
                        foods: [("Salmon rice bowl", 610)], p: 38, c: 62, f: 21),
        NoopConceptMeal(name: "Snack", minute: 16 * 60 + 20,
                        foods: [("Apple", 95), ("Almonds", 170)], p: 6, c: 28, f: 15),
    ]
    static var eaten: Int { meals.reduce(0) { $0 + $1.kcal } }
    static var p: Int { meals.reduce(0) { $0 + $1.p } }
    static var c: Int { meals.reduce(0) { $0 + $1.c } }
    static var f: Int { meals.reduce(0) { $0 + $1.f } }
    static var left: Int { goal - eaten }

    static func clock(_ minute: Int) -> String {
        var d = DateComponents(); d.hour = minute / 60; d.minute = minute % 60
        let date = Calendar.current.date(from: d) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

struct NoopNutritionConceptScreen: View {
    @State var option: String
    @State private var drawn = false

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                switch option {
                case "a": NoopConceptTimeline(drawn: drawn)
                case "b": NoopConceptOrb(drawn: drawn)
                case "c": NoopConceptEditorial(drawn: drawn)
                default: NoopConceptIntake(drawn: drawn)
                }
            }
            .id(option)
            .transition(.opacity)
            NoopTabs(options: [("A", "a"), ("B", "b"), ("C", "c"), ("D · Intake", "d")], selection: $option)
                .padding(.horizontal, NoopSpace.gutter)
                .padding(.top, 58)
                .padding(.bottom, 6)
                .background(NoopHTMLColor.canvas.opacity(0.94))
                .ignoresSafeArea(edges: .top)
        }
        .noopAnimation(NoopMotion.swap, value: option)
        .onChange(of: option) { _, _ in drawn = false; redraw() }
        .task { redraw() }
    }

    private func redraw() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            withAnimation(.smooth(duration: 0.9)) { drawn = true }
        }
    }
}

/// Title row shared by the three concepts.
private struct NoopConceptTitle: View {
    var body: some View {
        HStack {
            Text("Nutrition").font(NoopHTMLFont.outfit(NoopType.title1, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
            Spacer()
            HStack(spacing: 10) {
                Image(systemName: "chevron.left")
                Text("Today").fontWeight(.semibold)
                Image(systemName: "chevron.right").opacity(0.3)
            }
            .font(NoopHTMLFont.sans(NoopType.caption))
            .foregroundStyle(NoopHTMLColor.inkSoft)
            .padding(.horizontal, 14).frame(height: 40)
            .background(NoopHTMLColor.border, in: Capsule())
        }
    }
}

// MARK: A · Day timeline

struct NoopConceptTimeline: View {
    let drawn: Bool
    private let rail: CGFloat = 64

    var body: some View {
        NoopScreen(topInset: 112) {
            VStack(alignment: .leading, spacing: 0) {
                NoopConceptTitle().padding(.bottom, NoopSpace.m)
                summary.padding(.bottom, NoopSpace.l)
                event(minute: 6 * 60 + 48, symbol: "moon.zzz.fill", tint: NoopHTMLColor.night,
                      title: "Woke up", detail: "7h 12m asleep · recovery 68 %")
                event(minute: 7 * 60, symbol: "figure.run", tint: NoopHTMLColor.amber,
                      title: "Run · 40 min", detail: "412 kcal burned")
                window
                ForEach(NoopConceptData.meals) { meal in mealNode(meal) }
                nowNode
                event(minute: 20 * 60 + 15, symbol: "fork.knife.circle", tint: NoopHTMLColor.muted,
                      title: "Kitchen closes", detail: "Your nights run 6 HRV higher when you stop eating by now", future: true)
                event(minute: 23 * 60 + 15, symbol: "bed.double.fill", tint: NoopHTMLColor.night,
                      title: "Bedtime", detail: "For 7h 45m of sleep", future: true, last: true)
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(NoopConceptData.left.formatted())
                    .font(NoopHTMLFont.outfit200(64)).tracking(-2.5).foregroundStyle(NoopHTMLColor.ink)
                Text("kcal left").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
            }
            HStack(spacing: NoopSpace.s) {
                macroBar("Protein", NoopConceptData.p, NoopConceptData.goals.p, .protein)
                macroBar("Carbs", NoopConceptData.c, NoopConceptData.goals.c, .carbs)
                macroBar("Fat", NoopConceptData.f, NoopConceptData.goals.f, .fat)
            }
        }
    }

    private func macroBar(_ name: String, _ v: Int, _ goal: Int, _ n: Nutrient) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.07))
                    Capsule().fill(NoopMacroTone.color(n))
                        .frame(width: geo.size.width * (drawn ? min(1, Double(v) / Double(goal)) : 0))
                }
            }
            .frame(height: 6)
            HStack(spacing: 4) {
                Text(name).foregroundStyle(NoopHTMLColor.ink)
                Text("\(goal - v) g left").foregroundStyle(NoopHTMLColor.faint)
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private func row<Content: View>(minute: Int?, dot: Color, future: Bool = false, last: Bool = false, ring: Bool = false,
                                    @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ZStack(alignment: .topLeading) {
                // The line runs down the rail; the dot sits on it at the row's top.
                Rectangle()
                    .fill(future ? AnyShapeStyle(Color.white.opacity(0.10)) : AnyShapeStyle(NoopHTMLColor.aqua.opacity(0.45)))
                    .frame(width: 2)
                    .frame(maxHeight: last ? 16 : .infinity, alignment: .top)
                    .padding(.leading, rail - 12)
                Circle().fill(ring ? NoopHTMLColor.canvas : dot)
                    .overlay(Circle().strokeBorder(dot, lineWidth: 2))
                    .frame(width: 12, height: 12)
                    .padding(.leading, rail - 17).padding(.top, 10)
                if let minute {
                    Text(NoopConceptData.clock(minute))
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                        .foregroundStyle(future ? NoopHTMLColor.muted : NoopHTMLColor.copy)
                        .monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(width: rail - 26, alignment: .trailing)
                        .padding(.top, 8)
                }
            }
            .frame(width: rail, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .top)
            content()
                .padding(.leading, NoopSpace.s)
                .padding(.bottom, NoopSpace.m)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func event(minute: Int, symbol: String, tint: Color, title: String, detail: String,
                       future: Bool = false, last: Bool = false) -> some View {
        row(minute: minute, dot: tint, future: future, last: last, ring: future) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol)
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(future ? NoopHTMLColor.inkSoft : NoopHTMLColor.ink)
                    Text(detail).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .opacity(future ? 0.8 : 1)
        }
    }

    /// The two hours after the run, as a band on the line: the protein that landed in it.
    private var window: some View {
        row(minute: nil, dot: NoopMacroTone.color(.protein)) {
            HStack(spacing: 10) {
                Image(systemName: "bolt.heart.fill")
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopMacroTone.color(.protein))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recovery window · until 9:40 AM").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    HStack(spacing: 6) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.08))
                                Capsule().fill(NoopMacroTone.color(.protein)).frame(width: geo.size.width * (drawn ? 0.8 : 0))
                            }
                        }
                        .frame(height: 5)
                        Text("24 of 30 g protein").font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize()
                    }
                }
            }
            .padding(10)
            .background(NoopMacroTone.color(.protein).opacity(0.08), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                .strokeBorder(NoopMacroTone.color(.protein).opacity(0.25), lineWidth: 0.5))
        }
    }

    private func mealNode(_ meal: NoopConceptMeal) -> some View {
        row(minute: meal.minute, dot: NoopHTMLColor.aqua) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(meal.name).font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    Spacer()
                    Text("\(meal.kcal) kcal").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.inkSoft).monospacedDigit()
                }
                HStack(spacing: -8) {
                    ForEach(meal.foods, id: \.name) { food in
                        NoopFoodGroupTile(name: food.name, size: 38)
                            .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).strokeBorder(NoopHTMLColor.card, lineWidth: 2))
                    }
                    Text(meal.foods.map(\.name).joined(separator: ", "))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .lineLimit(1).padding(.leading, 18)
                }
                NoopConceptSplit(p: meal.p, c: meal.c, f: meal.f, drawn: drawn).frame(height: 4)
            }
            .padding(NoopSpace.s)
            .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
        }
    }

    private var nowNode: some View {
        row(minute: NoopConceptData.now, dot: NoopHTMLColor.aqua) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Now").font(NoopHTMLFont.sans(NoopType.caption, weight: .bold)).foregroundStyle(NoopHTMLColor.aqua)
                HStack {
                    Image(systemName: "plus")
                    Text("Log dinner")
                    Spacer()
                    Text("943 kcal to spend").foregroundStyle(NoopHTMLColor.faint)
                }
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.aqua)
                .padding(.horizontal, NoopSpace.s).frame(height: 48)
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                    .strokeBorder(NoopHTMLColor.aqua.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            }
        }
    }
}

/// Protein, carbs and fat by their calories, on one thin bar.
struct NoopConceptSplit: View {
    let p: Int, c: Int, f: Int
    let drawn: Bool
    var body: some View {
        GeometryReader { geo in
            let parts: [(Nutrient, Double)] = [(.protein, Double(p * 4)), (.carbs, Double(c * 4)), (.fat, Double(f * 9))]
            let sum = max(1, parts.reduce(0) { $0 + $1.1 })
            HStack(spacing: 2) {
                ForEach(parts, id: \.0) { n, v in
                    Capsule().fill(NoopMacroTone.color(n)).frame(width: max(3, (geo.size.width - 4) * v / sum * (drawn ? 1 : 0.02)))
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: B · Fuel orb

struct NoopConceptOrb: View {
    let drawn: Bool

    var body: some View {
        NoopScreen(topInset: 112) {
            VStack(spacing: NoopSpace.m) {
                NoopConceptTitle()
                NoopFuelOrb(fraction: drawn ? Double(NoopConceptData.eaten) / Double(NoopConceptData.goal) : 0)
                    .frame(height: 330)
                HStack(spacing: NoopSpace.l) {
                    stat("Eaten", NoopConceptData.eaten, NoopHTMLColor.aqua)
                    Rectangle().fill(NoopHTMLColor.border).frame(width: 1, height: 28)
                    stat("Burned", NoopConceptData.burned, NoopHTMLColor.inkSoft)
                    Rectangle().fill(NoopHTMLColor.border).frame(width: 1, height: 28)
                    stat("Net", NoopConceptData.eaten - NoopConceptData.burned, NoopHTMLColor.warm)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    pill("bolt.fill", .protein, "Protein", NoopConceptData.p, NoopConceptData.goals.p)
                    pill("leaf.fill", .carbs, "Carbs", NoopConceptData.c, NoopConceptData.goals.c)
                    pill("drop.fill", .fat, "Fat", NoopConceptData.f, NoopConceptData.goals.f)
                    NoopSlotPill(symbol: "waterbottle.fill", tint: (NoopHTMLColor.blue, NoopHTMLColor.blueLight),
                                 title: "1.5 L", subtitle: "Water · of 2.5", accessory: .progress(0.6)) {}
                }
                meals
                insight
            }
        }
    }

    private func stat(_ label: String, _ v: Int, _ tint: Color) -> some View {
        VStack(spacing: 2) {
            Text((v < 0 ? "−" : "") + abs(v).formatted())
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(tint).monospacedDigit()
            Text(label).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(NoopHTMLColor.faint)
        }
    }

    private func pill(_ symbol: String, _ n: Nutrient, _ name: String, _ v: Int, _ goal: Int) -> some View {
        let tone = NoopMacroTone.color(n)
        return NoopSlotPill(symbol: symbol, tint: (tone, tone.opacity(0.7)), title: "\(goal - v) g left",
                            subtitle: name, accessory: .progress(Double(v) / Double(goal))) {}
    }

    private var meals: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(NoopConceptData.meals.enumerated()), id: \.element.id) { i, meal in
                if i > 0 { Rectangle().fill(NoopHTMLColor.border).frame(height: 1).padding(.leading, 64) }
                HStack(spacing: NoopSpace.s) {
                    NoopFoodGroupTile(name: meal.foods.first?.name ?? "", size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meal.name).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        Text("\(meal.time) · \(meal.foods.map(\.name).joined(separator: ", "))")
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.faint).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text("\(meal.kcal)").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.inkSoft).monospacedDigit()
                }
                .padding(.horizontal, NoopSpace.cardPadding).padding(.vertical, 10)
            }
            Rectangle().fill(NoopHTMLColor.border).frame(height: 1)
            HStack {
                Image(systemName: "plus")
                Text("Dinner")
                Spacer()
                Text("943 kcal left").foregroundStyle(NoopHTMLColor.faint)
            }
            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
            .foregroundStyle(NoopHTMLColor.aqua)
            .padding(.horizontal, NoopSpace.cardPadding).frame(height: 50)
        }
        .background(LinearGradient(colors: [Color.white.opacity(0.06), Color.white.opacity(0.035)], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.borderStrong, lineWidth: 0.5))
    }

    private var insight: some View {
        HStack(alignment: .top, spacing: NoopSpace.s) {
            Image(systemName: "moon.stars.fill").foregroundStyle(NoopHTMLColor.night)
                .frame(width: 32, height: 32).background(NoopHTMLColor.night.opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("Eat by 8:15 PM").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text("Your HRV runs 6 ms higher on nights after an early dinner.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(NoopSpace.cardPadding)
        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }
}

/// A glass sphere holding the day's food as liquid: it rises with what you eat. The ticks round it are the goal.
struct NoopFuelOrb: View {
    let fraction: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height) - 70
            ZStack {
                // Dial ticks, like Today's: lit up to what is eaten.
                ForEach(0..<72, id: \.self) { i in
                    let lit = Double(i) / 72 < fraction
                    Capsule()
                        .fill(lit ? NoopHTMLColor.aqua.opacity(0.9) : Color.white.opacity(i % 6 == 0 ? 0.28 : 0.12))
                        .frame(width: 2, height: i % 6 == 0 ? 12 : 7)
                        .offset(y: -(d / 2 + 22))
                        .rotationEffect(.degrees(Double(i) * 5))
                }
                Circle()
                    .fill(RadialGradient(colors: [Color(hex: 0x0F2624), Color(hex: 0x081211)], center: .center, startRadius: 0, endRadius: d / 2))
                    .frame(width: d, height: d)
                NoopAnimatedTimeline(minimumInterval: 1 / 30) { t in
                    let phase = t.date.timeIntervalSinceReferenceDate
                    ZStack {
                        NoopWave(level: fraction, phase: phase * 1.1, amplitude: 7)
                            .fill(LinearGradient(colors: [Color(hex: 0x2FB8AE).opacity(0.55), Color(hex: 0x1A6E68).opacity(0.55)],
                                                 startPoint: .top, endPoint: .bottom))
                        NoopWave(level: fraction, phase: phase * 0.8 + 1.7, amplitude: 9)
                            .fill(LinearGradient(colors: [NoopHTMLColor.aqua, Color(hex: 0x167A72)], startPoint: .top, endPoint: .bottom))
                    }
                    .frame(width: d, height: d)
                    .clipShape(Circle())
                }
                .animation(.smooth(duration: 1.2), value: fraction)
                // Glass: a soft top highlight and a rim.
                Ellipse()
                    .fill(Color.white.opacity(0.10))
                    .frame(width: d * 0.5, height: d * 0.14)
                    .blur(radius: 8)
                    .offset(y: -d * 0.36)
                Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1).frame(width: d, height: d)
                Circle().fill(NoopHTMLColor.aqua.opacity(0.22)).frame(width: d, height: d).blur(radius: 40).offset(y: d * 0.25)
                    .allowsHitTesting(false).zIndex(-1)
                VStack(spacing: 0) {
                    Text(NoopConceptData.left.formatted())
                        .font(NoopHTMLFont.outfit200(58)).tracking(-2).foregroundStyle(NoopHTMLColor.ink)
                        .shadow(color: .black.opacity(0.35), radius: 8)
                    Text("kcal left").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink.opacity(0.85))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// The liquid's surface: a sine wave at `level` (0 empty, 1 full), filled below.
struct NoopWave: Shape {
    var level: Double
    var phase: Double
    var amplitude: CGFloat
    var animatableData: Double { get { level } set { level = newValue } }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let y0 = rect.maxY - rect.height * CGFloat(min(1, max(0, level)))
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        var x = rect.minX
        while x <= rect.maxX {
            let y = y0 + sin(Double(x / rect.width) * .pi * 2 + phase) * Double(amplitude)
            p.addLine(to: CGPoint(x: x, y: y))
            x += 4
        }
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: C · Editorial

struct NoopConceptEditorial: View {
    let drawn: Bool

    var body: some View {
        NoopScreen(topInset: 112) {
            VStack(alignment: .leading, spacing: NoopSpace.xl) {
                HStack {
                    Text("WEDNESDAY 11 NOVEMBER").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.6)
                        .foregroundStyle(NoopHTMLColor.faint)
                    Spacer()
                    HStack(spacing: 5) {
                        ForEach(0..<5) { i in Capsule().fill(i == 4 ? NoopHTMLColor.ink : Color.white.opacity(0.2)).frame(width: i == 4 ? 16 : 5, height: 5) }
                    }
                }
                headline
                Text("You ate 1,245 and your strap measured 1,620 burned so far. Swipe for yesterday.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                label
                diary
            }
        }
    }

    private var headline: some View {
        (Text("You have ")
         + Text("943 kcal").foregroundColor(NoopHTMLColor.aqua)
         + Text(" left, and ")
         + Text("52 g of protein").foregroundColor(NoopMacroTone.color(.protein))
         + Text(" still to find."))
            .font(NoopHTMLFont.outfit200(44))
            .tracking(-1.2)
            .lineSpacing(2)
            .foregroundStyle(NoopHTMLColor.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A nutrition label, redrawn: heavy rules, and each macro as cells that fill, ten grams a cell.
    private var label: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Today's label").font(NoopHTMLFont.outfit(NoopType.title2, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                .padding(.bottom, 6)
            Rectangle().fill(NoopHTMLColor.ink).frame(height: 6)
            labelRow("Calories", "1,245", "of 2,188", heavy: true)
            Rectangle().fill(NoopHTMLColor.ink).frame(height: 3)
            cells("Protein", NoopConceptData.p, NoopConceptData.goals.p, .protein)
            cells("Carbs", NoopConceptData.c, NoopConceptData.goals.c, .carbs)
            cells("Fat", NoopConceptData.f, NoopConceptData.goals.f, .fat)
            Rectangle().fill(NoopHTMLColor.ink).frame(height: 3)
            labelRow("Fibre", "14 g", "of 30")
            labelRow("Added sugar", "11 g", "limit 50")
            labelRow("Sodium", "1,210 mg", "limit 2,300")
            labelRow("Water", "1.5 L", "of 2.5")
        }
    }

    private func labelRow(_ name: String, _ v: String, _ of: String, heavy: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(NoopHTMLFont.sans(heavy ? NoopType.body : NoopType.footnote, weight: heavy ? .bold : .medium))
                Spacer()
                Text(v).font(NoopHTMLFont.outfit(heavy ? NoopType.title1 : NoopType.subhead, weight: heavy ? .semibold : .medium)).monospacedDigit()
                Text(of).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.faint).frame(width: 74, alignment: .trailing)
            }
            .foregroundStyle(NoopHTMLColor.ink)
            .padding(.vertical, heavy ? 8 : 10)
            Rectangle().fill(Color.white.opacity(0.14)).frame(height: 1)
        }
    }

    private func cells(_ name: String, _ v: Int, _ goal: Int, _ n: Nutrient) -> some View {
        let total = Int((Double(goal) / 10).rounded(.up)), filled = v / 10
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                Spacer()
                Text("\(v) g").font(NoopHTMLFont.outfit(NoopType.subhead, weight: .medium)).monospacedDigit()
                Text("of \(goal)").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.faint).frame(width: 74, alignment: .trailing)
            }
            .foregroundStyle(NoopHTMLColor.ink)
            // One row, a cell per 10 g, so the three goals compare by length.
            HStack(spacing: 3) {
                ForEach(0..<total, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(i < filled && drawn ? NoopMacroTone.color(n) : Color.white.opacity(0.08))
                        .frame(width: 9, height: 14)
                        .animation(.smooth(duration: 0.4).delay(Double(i) * 0.012), value: drawn)
                }
            }
            Rectangle().fill(Color.white.opacity(0.14)).frame(height: 1).padding(.top, 4)
        }
        .padding(.top, 10)
    }

    private var diary: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            Text("The day so far").font(NoopHTMLFont.outfit(NoopType.title2, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            ForEach(NoopConceptData.meals) { meal in
                HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
                    Text(meal.time).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.faint)
                        .monospacedDigit().frame(width: 64, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meal.name).font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                        Text(meal.foods.map(\.name).joined(separator: ", "))
                            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    }
                    Spacer()
                    Text("\(meal.kcal)").font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).foregroundStyle(NoopHTMLColor.inkSoft).monospacedDigit()
                }
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            }
        }
    }
}

// MARK: D · Intake: everything you take in, on one page (11 Nov 2026)
//
// Food, water, caffeine, alcohol and supplements, each with its own section, opened from a row of rings. Logging and
// the day's order live on the Timeline; this page is for reading.

struct NoopConceptIntake: View {
    let drawn: Bool
    // Jewel tones: each kind of intake its own hue, saturated enough to glow on the dark (11 Nov 2026).
    private let foodTone = Color(hex: 0x3CD7C9)
    private let caffeine = Color(hex: 0xF0B45E)
    private let water = Color(hex: 0x4BA6FF)
    private let alcoholTone = Color(hex: 0xF27BA5)
    private let supplement = Color(hex: 0x5FE3A6)
    private let nights = Color(hex: 0x8E9BFF)

    var body: some View {
        NoopScreen(topInset: 112) {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                NoopConceptTitle()
                rings.padding(.horizontal, -NoopSpace.gutter)
                food
                HStack(alignment: .top, spacing: 10) {
                    hydration.frame(maxHeight: .infinity, alignment: .top)
                    alcohol.frame(maxHeight: .infinity, alignment: .top)
                }
                .fixedSize(horizontal: false, vertical: true)
                caffeineCard
                supplements
                effects
            }
        }
        .background(NoopPremiumBackdrop(tint: foodTone).ignoresSafeArea())
    }

    // MARK: Rings

    private var rings: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                NoopIntakeRing(value: "84", word: "optimal", label: "Food score", fraction: 0.84, tint: supplement, drawn: drawn)
                NoopIntakeRing(value: "943", word: "left", label: "Calories", fraction: 0.57, tint: foodTone, drawn: drawn)
                NoopIntakeRing(value: "52g", word: "left", label: "Protein", fraction: 0.57, tint: NoopMacroTone.color(.protein), drawn: drawn)
                NoopIntakeRing(value: "1.5L", word: "of 2.5", label: "Water", fraction: 0.6, tint: water, drawn: drawn)
                NoopIntakeRing(value: "180", word: "mg", label: "Caffeine", fraction: 0.45, tint: caffeine, drawn: drawn)
                NoopIntakeRing(value: "3/4", word: "taken", label: "Supplements", fraction: 0.75, tint: supplement, drawn: drawn)
            }
            .padding(.horizontal, NoopSpace.gutter)
            .padding(.vertical, 6)
        }
    }

    // MARK: Sections

    private func header(_ symbol: String, _ tint: Color, _ title: String, _ trailing: String? = nil) -> some View {
        HStack(spacing: 10) {
            NoopGlossDisc(symbol: symbol, tint: tint, size: 30)
            Text(title).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            Spacer(minLength: 4)
            if let trailing {
                Text(trailing).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.faint)
            }
            Image(systemName: "chevron.right").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold)).foregroundStyle(NoopHTMLColor.chevronDim)
        }
    }

    private func card<C: View>(_ tint: Color, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) { content() }
            .padding(NoopSpace.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .modifier(NoopPremiumSurface(tint: tint))
    }

    private var food: some View {
        card(foodTone) {
            header("fork.knife", foodTone, "Food", "3 meals")
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("943").font(NoopHTMLFont.outfit200(52)).tracking(-1.8)
                    .foregroundStyle(LinearGradient(colors: [.white, Color.white.opacity(0.72)], startPoint: .top, endPoint: .bottom))
                Text("kcal left of 2,188").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            }
            HStack(spacing: NoopSpace.s) {
                macro("Protein", NoopConceptData.p, NoopConceptData.goals.p, .protein)
                macro("Carbs", NoopConceptData.c, NoopConceptData.goals.c, .carbs)
                macro("Fat", NoopConceptData.f, NoopConceptData.goals.f, .fat)
            }
            Rectangle().fill(NoopHTMLColor.border).frame(height: 1)
            HStack(spacing: 8) {
                HStack(spacing: -6) {
                    ForEach(["Oats", "Salmon rice bowl", "Apple", "Almonds"], id: \.self) { n in
                        NoopFoodGroupTile(name: n, size: 26)
                            .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                    }
                }
                Text("Last at 4:20 PM").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                Spacer()
                Text("See on Timeline").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(foodTone)
            }
        }
    }

    private func macro(_ name: String, _ v: Int, _ goal: Int, _ n: Nutrient) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(v)").font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                Text("/\(goal) g").font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.faint)
            }
            .monospacedDigit()
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.07))
                    Capsule().fill(NoopMacroTone.color(n)).frame(width: geo.size.width * (drawn ? Double(v) / Double(goal) : 0))
                }
            }
            .frame(height: 5)
            Text(name).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
        }
    }

    private var hydration: some View {
        card(water) {
            header("drop.fill", water, "Water")
            HStack(alignment: .bottom, spacing: NoopSpace.s) {
                // A glass that fills; the quick amounts sit beside it.
                ZStack(alignment: .bottom) {
                    NoopTumblerShape().fill(Color.white.opacity(0.06))
                    NoopTumblerShape().fill(LinearGradient(colors: [NoopHTMLColor.blueLight, water], startPoint: .top, endPoint: .bottom))
                        .mask(alignment: .bottom) { Rectangle().frame(height: drawn ? 58 * 0.6 : 0) }
                    NoopTumblerShape().stroke(Color.white.opacity(0.25), lineWidth: 1)
                }
                .frame(width: 44, height: 58)
                VStack(alignment: .leading, spacing: 2) {
                    Text("1.5 L").font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    Text("of 2.5 L").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.faint)
                }
            }
            HStack(spacing: 6) {
                ForEach(["+250", "+500"], id: \.self) { a in
                    Text(a).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.blueLight)
                        .frame(maxWidth: .infinity).frame(height: 32)
                        .background(water.opacity(0.14), in: Capsule())
                }
            }
        }
    }

    private var alcohol: some View {
        card(alcoholTone) {
            header("wineglass.fill", alcoholTone, "Alcohol")
            Text("0").font(NoopHTMLFont.outfit(NoopType.title1, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
            + Text("  drinks").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.faint)
            Text("Dry for 4 days. Your HRV is up 9 ms on those nights.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    /// Caffeine in the body across the day: each coffee climbs, then halves every 5 hours. The bedtime
    /// line shows what is still there when you sleep; the cut-off is the last coffee that clears in time.
    private var caffeineCard: some View {
        card(caffeine) {
            header("cup.and.saucer.fill", caffeine, "Caffeine", "2 coffees")
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("180").font(NoopHTMLFont.outfit(NoopType.title1, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                Text("mg today").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                Spacer()
                Label("Last coffee by 3:15 PM", systemImage: "clock")
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(caffeine)
            }
            NoopCaffeineCurve(doses: [(8.0, 95), (13.5, 85)], now: 17.5, cutoff: 15.25, bedtime: 23.25, tint: caffeine, drawn: drawn)
                .frame(height: 96)
            HStack {
                Text("7 AM"); Spacer(); Text("Noon"); Spacer(); Text("6 PM"); Spacer(); Text("Bed 11:15")
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.faint)
            Text("About 45 mg will still be in you at bedtime. Under 50 mg is fine for your deep sleep.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var supplements: some View {
        card(supplement) {
            header("pills.fill", supplement, "Supplements", "Morning stack")
            ForEach([("Creatine", "5 g", "8:10 AM", true), ("Omega-3", "2 caps", "8:10 AM", true),
                     ("Vitamin D", "2,000 IU", "8:10 AM", true), ("Magnesium", "400 mg", "Before bed", false)], id: \.0) { item in
                HStack(spacing: NoopSpace.s) {
                    Image(systemName: item.3 ? "checkmark.circle.fill" : "circle")
                        .font(NoopHTMLFont.sans(NoopType.body, weight: .medium))
                        .foregroundStyle(item.3 ? supplement : NoopHTMLColor.chevronDim)
                    Text(item.0).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(item.3 ? NoopHTMLColor.ink : NoopHTMLColor.inkSoft)
                    Text(item.1).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.faint)
                    Spacer()
                    Text(item.2).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(item.3 ? NoopHTMLColor.muted : supplement)
                }
                .frame(minHeight: 34)
            }
        }
    }

    private var effects: some View {
        card(nights) {
            header("moon.stars.fill", nights, "What moves your nights")
            ForEach([("Dinner after 9 PM", "−6 ms HRV", caffeine),
                     ("Coffee after 2 PM", "−14 min deep sleep", caffeine),
                     ("2.5 L of water", "+4 % recovery", supplement),
                     ("2+ drinks", "−11 ms HRV", alcoholTone)], id: \.0) { row in
                HStack {
                    Text(row.0).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                    Spacer()
                    Text(row.1).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(row.2).monospacedDigit()
                }
                .frame(minHeight: 30)
            }
        }
    }
}

#endif
