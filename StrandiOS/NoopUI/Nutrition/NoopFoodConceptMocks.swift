#if DEBUG
import SwiftUI

// MARK: - Found-food concepts to choose from (10 Nov 2026)
//
// `--noop-food-mock d|e|f` opens one. Three ways to answer "how much, and does it fit", not three layouts of one:
// D the amount is poured into what is left of the day, E the log is a sentence whose words change, F the usual
// portions are cards to pick from. One example: Nutella on a day with 1,200 of 2,188 kcal eaten. Sample data only.

private enum ConceptDay {
    static let kcalLeft = 988.0, kcalPerGram = 5.39
    static let sugarLeft = 26.0, sugarPerGram = 0.56
    static var gramsToGoal: Double { kcalLeft / kcalPerGram }
    static var gramsToSugarLimit: Double { sugarLeft / sugarPerGram }
}

private func whole(_ value: Double) -> String { Int(value.rounded()).formatted() }

/// What an amount does to the day, in one line.
private struct ConceptVerdict {
    let grams: Double
    var kcal: Double { grams * ConceptDay.kcalPerGram }
    var left: Double { ConceptDay.kcalLeft - kcal }
    var sugar: Double { grams * ConceptDay.sugarPerGram }
    var sugarOver: Double { sugar - ConceptDay.sugarLeft }
    var fits: Bool { left >= 0 && sugarOver <= 0 }
    var tint: Color { fits ? NoopHTMLColor.aqua : NoopHTMLColor.warm }
    var words: String {
        if left < 0 { return "\(whole(-left)) kcal past today's goal" }
        if sugarOver > 0 { return "\(whole(sugarOver)) g past your added sugar limit" }
        return "Leaves \(whole(left)) kcal today"
    }
}

struct NoopFoodConceptMock: View {
    /// The launch flag picks the first one; the tabs under the title switch between all three.
    @State var option: String

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                NoopIconButton(systemImage: "xmark", label: "Close") {}
                Spacer()
                Text("Add food").font(NoopHTMLFont.outfit(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                Color.clear.frame(width: 44, height: 44)
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.xs)
            .padding(.bottom, NoopSpace.xs)
            NoopTabs(options: [("D · Pour", "d"), ("E · Sentence", "e"), ("F · Portions", "f")], selection: $option)
                .padding(.horizontal, NoopSpace.l)
                .padding(.bottom, NoopSpace.m)
            switch option {
            case "e": SentenceConcept()
            case "f": PortionsConcept()
            default: PourConcept()
            }
        }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
        .environment(\.noopAccent, NoopAccent.aqua)
    }
}

private struct ConceptAddButton: View {
    let title: String
    var body: some View {
        NoopActionButton(title: title, systemImage: "plus") { NoopHaptics.play(.save) }
            .padding(.horizontal, NoopSpace.l)
            .padding(.bottom, NoopSpace.l)
            .padding(.top, NoopSpace.s)
    }
}

private struct ConceptVerdictLine: View {
    let verdict: ConceptVerdict
    var body: some View {
        HStack(spacing: NoopSpace.xs) {
            Circle().fill(verdict.tint).frame(width: 8, height: 8)
            Text(verdict.words)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                .foregroundStyle(verdict.fits ? NoopHTMLColor.inkSoft : NoopHTMLColor.warm)
                .monospacedDigit()
                .contentTransition(.numericText(value: verdict.left))
        }
        .noopAnimation(NoopMotion.quick, value: verdict.grams)
    }
}

// MARK: - D · Pour: the jug is what is left of today

private struct PourSurface: Shape {
    /// 0 at the bottom, 1 at the brim.
    var level: Double
    var phase: Double
    var wave: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(level, phase) }
        set { level = newValue.first; phase = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let surface = rect.maxY - rect.height * CGFloat(level)
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        let steps = max(1, Int(rect.width / 6))
        for step in 0...steps {
            let along = Double(step) / Double(steps)
            path.addLine(to: CGPoint(x: rect.minX + rect.width * CGFloat(along), y: surface + CGFloat(sin(along * 3 * .pi + phase) * wave)))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private struct PourConcept: View {
    @State private var grams = 30.0
    @State private var startGrams: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let marks: [(grams: Double, label: String)] = [(15, "1 spoon"), (30, "2 spoons"), (100, "100 g")]
    private var verdict: ConceptVerdict { ConceptVerdict(grams: grams) }
    private var level: Double { min(1, grams / ConceptDay.gramsToGoal) }
    private var sugarLevel: Double { ConceptDay.gramsToSugarLimit / ConceptDay.gramsToGoal }

    var body: some View {
        VStack(spacing: NoopSpace.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Nutella").font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                Text("Drag up to pour it into your day").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            GeometryReader { geo in jug(geo.size) }
            ConceptVerdictLine(verdict: verdict)
        }
        .padding(.horizontal, NoopSpace.l)
        ConceptAddButton(title: "Add \(whole(grams)) g")
    }

    private func jug(_ size: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
        let sugarY = size.height * (1 - sugarLevel)
        return ZStack(alignment: .topLeading) {
            shape.fill(NoopHTMLColor.card)
            PourSurface(level: level, phase: grams * 0.14, wave: reduceMotion ? 0 : 4)
                .fill(LinearGradient(stops: [
                    .init(color: NoopHTMLColor.warm.opacity(0.85), location: 0),
                    .init(color: NoopHTMLColor.warm.opacity(0.85), location: 1 - sugarLevel),
                    .init(color: NoopHTMLColor.aqua.opacity(0.55), location: 1 - sugarLevel),
                    .init(color: NoopHTMLColor.aqua.opacity(0.9), location: 1),
                ], startPoint: .top, endPoint: .bottom))
            // The jug's own scale.
            ForEach(marks, id: \.grams) { mark in
                HStack(spacing: NoopSpace.xs) {
                    Capsule().fill(Color.white.opacity(0.35)).frame(width: 14, height: 2)
                    Text(mark.label).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                }
                .position(x: 52, y: size.height * (1 - mark.grams / ConceptDay.gramsToGoal))
            }
            Text("Today's goal").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(NoopHTMLColor.faint)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(NoopSpace.s)
            VStack(alignment: .trailing, spacing: NoopSpace.xxs) {
                Text("Added sugar limit").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(NoopHTMLColor.warm)
                Line().stroke(NoopHTMLColor.warm.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 6]))
                    .frame(height: 2)
            }
            .padding(.horizontal, NoopSpace.s)
            .offset(y: sugarY - 20)
            // The amount, read at the top of the jug.
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xxs) {
                    Text(whole(grams)).font(NoopHTMLFont.outfit(NoopType.display * 0.75, weight: .light))
                        .contentTransition(.numericText(value: grams))
                    Text("g").font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                }
                Text("\(whole(verdict.kcal)) kcal").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.inkSoft).contentTransition(.numericText(value: verdict.kcal))
            }
            .foregroundStyle(NoopHTMLColor.ink)
            .monospacedDigit()
            .shadow(color: .black.opacity(0.45), radius: 8)
            .frame(maxWidth: .infinity)
            .padding(.top, NoopSpace.xxl)
        }
        .clipShape(shape)
        .contentShape(shape)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if startGrams == nil { startGrams = grams; NoopHaptics.play(.grab) }
                    let poured = -Double(value.translation.height / size.height) * ConceptDay.gramsToGoal
                    grams = min(200, max(5, ((startGrams ?? grams) + poured).rounded()))
                }
                .onEnded { _ in
                    startGrams = nil
                    noopWithAnimation(NoopMotion.overshoot) { grams = (grams / 5).rounded() * 5 }
                }
        )
        .sensoryFeedback(.selection, trigger: Int(grams / 5))
        .sensoryFeedback(.impact(weight: .medium), trigger: verdict.fits)
        .accessibilityElement()
        .accessibilityLabel("Amount")
        .accessibilityValue("\(whole(grams)) grams. \(verdict.words)")
        .accessibilityAdjustableAction { direction in
            grams = min(200, max(5, grams + (direction == .increment ? 5 : -5)))
        }
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        }
    }
}

// MARK: - E · Sentence: the log reads as you would say it

private struct SentenceConcept: View {
    enum Unit: String, CaseIterable { case spoon = "Spoon", bigSpoon = "Heaped spoon", grams = "Grams"
        var gramsEach: Double { switch self { case .spoon: 15; case .bigSpoon: 30; case .grams: 10 } }
    }
    enum Word { case amount, meal }

    @State private var count = 2
    @State private var unit = Unit.spoon
    @State private var meal = "snack"
    @State private var editing = Word.amount

    private let meals = ["breakfast", "lunch", "dinner", "snack"]
    private var grams: Double { Double(count) * unit.gramsEach }
    private var verdict: ConceptVerdict { ConceptVerdict(grams: grams) }
    private var amountWords: String {
        switch unit {
        case .spoon: count == 1 ? "1 spoon" : "\(count) spoons"
        case .bigSpoon: count == 1 ? "1 heaped spoon" : "\(count) heaped spoons"
        case .grams: "\(whole(grams)) g"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xl) {
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                Text("I'm having")
                word(amountWords, .amount, value: grams)
                Text("of Nutella")
                HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                    Text(meal == "snack" ? "as a" : "for")
                    word(meal, .meal, value: 0)
                }
            }
            .font(NoopHTMLFont.outfit(NoopType.title1, weight: .light))
            .foregroundStyle(NoopHTMLColor.ink)

            Group {
                if editing == .amount { amountEditor } else { mealEditor }
            }
            .transition(.opacity)

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                Text("That is \(Text(whole(verdict.kcal)).foregroundStyle(NoopHTMLColor.ink).fontWeight(.semibold)) kcal. \(Text(leftWords).foregroundStyle(verdict.left < 0 ? NoopHTMLColor.warm : NoopHTMLColor.ink).fontWeight(.semibold))")
                Text(sugarWords).foregroundStyle(verdict.sugarOver > 0 ? NoopHTMLColor.warm : NoopHTMLColor.copy)
            }
            .font(NoopHTMLFont.sans(NoopType.body))
            .foregroundStyle(NoopHTMLColor.copy)
            .monospacedDigit()
            .contentTransition(.numericText(value: grams))
            .fixedSize(horizontal: false, vertical: true)
            .noopAnimation(NoopMotion.quick, value: grams)
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.top, NoopSpace.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        ConceptAddButton(title: "Add \(amountWords)")
    }

    private var leftWords: String {
        verdict.left >= 0 ? "You keep \(whole(verdict.left)) for the rest of today." : "That is \(whole(-verdict.left)) past today's goal."
    }

    private var sugarWords: String {
        verdict.sugarOver > 0
            ? "It goes \(whole(verdict.sugarOver)) g past your added sugar limit."
            : "It takes \(whole(verdict.sugar)) of the \(whole(ConceptDay.sugarLeft)) g of added sugar you have left."
    }

    /// A word of the sentence that can change. The one being changed is solid, the other dotted.
    private func word(_ text: String, _ which: Word, value: Double) -> some View {
        Button {
            noopWithAnimation(NoopMotion.swap) { editing = which }
        } label: {
            Text(text)
                .fontWeight(.regular)
                .foregroundStyle(NoopHTMLColor.aqua)
                .monospacedDigit()
                .contentTransition(.numericText(value: value))
                .padding(.bottom, NoopSpace.xxs)
                .overlay(alignment: .bottom) {
                    Capsule().fill(NoopHTMLColor.aqua.opacity(editing == which ? 0.9 : 0.3)).frame(height: 2)
                }
                .frame(minHeight: 44)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityHint("Changes this part")
    }

    private var amountEditor: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: NoopSpace.s) {
                NoopIconButton(systemImage: "minus", label: "Less") { step(-1) }
                NoopIconButton(systemImage: "plus", label: "More") { step(1) }
                Text("\(whole(grams)) g").font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                    .monospacedDigit().contentTransition(.numericText(value: grams))
            }
            HStack(spacing: NoopSpace.xs) {
                ForEach(Unit.allCases, id: \.self) { one in
                    NoopChip(title: one.rawValue, isOn: unit == one) { unit = one }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: grams)
    }

    private var mealEditor: some View {
        HStack(spacing: NoopSpace.xs) {
            ForEach(meals, id: \.self) { one in
                NoopChip(title: one.capitalized, isOn: meal == one) { meal = one }
            }
        }
        .sensoryFeedback(.selection, trigger: meal)
    }

    private func step(_ by: Int) {
        noopWithAnimation(NoopMotion.quick) { count = min(20, max(1, count + by)) }
    }
}

// MARK: - F · Portions: pick the one you had

private struct PortionsConcept: View {
    struct Portion: Identifiable { let id: Int; let name: String; let grams: Double; var usual = false }

    private let portions = [
        Portion(id: 0, name: "Your usual", grams: 20, usual: true),
        Portion(id: 1, name: "1 spoon", grams: 15),
        Portion(id: 2, name: "2 spoons", grams: 30),
        Portion(id: 3, name: "Half a small jar", grams: 100),
        Portion(id: 4, name: "The small jar", grams: 200),
    ]
    @State private var picked: Int? = 0

    private var current: Portion { portions[picked ?? 0] }

    var body: some View {
        VStack(spacing: NoopSpace.m) {
            Text("How much Nutella?").font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, NoopSpace.l)

            GeometryReader { geo in
                let cardWidth = geo.size.width * 0.66
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: NoopSpace.s) {
                        ForEach(portions) { portion in
                            card(portion, height: geo.size.height)
                                .frame(width: cardWidth, height: geo.size.height)
                                .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                    content
                                        .scaleEffect(phase.isIdentity ? 1 : 0.9)
                                        .opacity(phase.isIdentity ? 1 : 0.45)
                                }
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, (geo.size.width - cardWidth) / 2, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $picked, anchor: .center)
            }
            .sensoryFeedback(.selection, trigger: picked)

            HStack(spacing: NoopSpace.xxs + 2) {
                ForEach(portions) { portion in
                    Capsule().fill(portion.id == current.id ? NoopHTMLColor.aqua : Color.white.opacity(0.18))
                        .frame(width: portion.id == current.id ? 18 : 6, height: 6)
                }
            }
            .noopAnimation(NoopMotion.swap, value: picked)
            .accessibilityHidden(true)

            NoopActionButton(title: "Another amount", variant: .plain, size: .medium, fullWidth: false) {}
        }
        ConceptAddButton(title: "Add \(current.usual ? "\(whole(current.grams)) g" : current.name.lowercased())")
    }

    private func card(_ portion: Portion, height: CGFloat) -> some View {
        let verdict = ConceptVerdict(grams: portion.grams)
        let share = min(1, verdict.kcal / ConceptDay.kcalLeft)
        let shape = RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
        return ZStack(alignment: .bottom) {
            shape.fill(NoopHTMLColor.card)
            // How much of what is left today this portion takes, as the card filling up.
            Rectangle()
                .fill(LinearGradient(colors: [verdict.tint.opacity(0.34), verdict.tint.opacity(0.1)], startPoint: .top, endPoint: .bottom))
                .frame(height: max(NoopSpace.xs, height * share))
                .overlay(alignment: .top) { Rectangle().fill(verdict.tint.opacity(0.8)).frame(height: 2) }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: NoopSpace.xxs + 2) {
                    if portion.usual {
                        Image(systemName: "star.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(NoopHTMLColor.aqua)
                    }
                    Text(portion.name).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                }
                Text("\(whole(portion.grams)) g").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .padding(.top, 2)
                Spacer(minLength: 0)
                Text(whole(verdict.kcal)).font(NoopHTMLFont.outfit(NoopType.display * 0.75, weight: .light))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text("kcal").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                Spacer(minLength: 0)
                HStack(alignment: .top, spacing: NoopSpace.xs) {
                    Circle().fill(verdict.tint).frame(width: 8, height: 8).padding(.top, 6)
                    Text(verdict.words).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                        .foregroundStyle(verdict.fits ? NoopHTMLColor.inkSoft : NoopHTMLColor.warm)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .monospacedDigit()
            .padding(NoopSpace.l)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .clipShape(shape)
        .accessibilityElement(children: .combine)
    }
}
#endif
