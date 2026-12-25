#if DEBUG
import SwiftUI
import WhoopStore

// MARK: - One food sheet, every way in (15 Nov 2026)
//
// `--noop-route nutrition --noop-food-mock u` opens it. A proposal, not the app: typing, Check, photo, barcode, an
// unknown food and Edit from the Timeline all end in this one sheet. Which engine answered is never shown; a badge
// says only how far to trust the numbers. Sample data only; nothing is read or written.

private enum FlowTrust {
    case verified, estimate, yours

    var symbol: String {
        switch self {
        case .verified: "checkmark.seal.fill"
        case .estimate: "sparkle"
        case .yours: "person.crop.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .verified: NoopHTMLColor.green
        case .estimate: NoopHTMLColor.warm
        case .yours: NoopHTMLColor.blueLight
        }
    }

    var words: String {
        switch self {
        case .verified: "Verified"
        case .estimate: "Estimate"
        case .yours: "Yours"
        }
    }
}

private struct FlowFood: Identifiable, Equatable {
    let id = UUID()
    var variants: [String]
    var variant: Int
    var unit: String
    var plural: String
    var count: Double
    var gramsEach: Double
    var kcalEach: Double
    var protein: Double, carbs: Double, fat: Double
    var trust: FlowTrust
    var found = true
    /// Short chip words and each variant's kcal per unit, when a food has ways it is made.
    var chips: [String] = []
    var kcalByVariant: [Double] = []

    var name: String { variants[variant] }
    var kcal: Double { kcalEach * count }
    var amountWords: String {
        let n = count.formatted(.number.precision(.fractionLength(0...1)))
        return "\(n) \(count == 1 ? unit : plural) · \(Int((gramsEach * count).rounded())) g"
    }
}

private enum FlowSample {
    static var egg: FlowFood {
        FlowFood(variants: ["Fried egg", "Boiled egg", "Scrambled eggs", "Raw egg"], variant: 0, unit: "egg", plural: "eggs",
                 count: 2, gramsEach: 46, kcalEach: 90, protein: 6.3, carbs: 0.4, fat: 6.8, trust: .verified,
                 chips: ["Fried", "Boiled", "Scrambled", "Raw"], kcalByVariant: [90, 78, 101, 72])
    }
    static var bread: FlowFood {
        FlowFood(variants: ["Bread"], variant: 0, unit: "slice", plural: "slices", count: 1, gramsEach: 30, kcalEach: 79,
                 protein: 2.7, carbs: 14.7, fat: 1, trust: .verified)
    }
    static var coffee: FlowFood {
        FlowFood(variants: ["Coffee with milk"], variant: 0, unit: "cup", plural: "cups", count: 1, gramsEach: 240, kcalEach: 38,
                 protein: 2, carbs: 3, fat: 2, trust: .yours)
    }
    static var tsoureki: FlowFood {
        FlowFood(variants: ["Tsoureki"], variant: 0, unit: "slice", plural: "slices", count: 1, gramsEach: 50, kcalEach: 180,
                 protein: 4, carbs: 28, fat: 6, trust: .estimate)
    }
    static var unknown: FlowFood {
        FlowFood(variants: ["Mavrommati koulouri"], variant: 0, unit: "piece", plural: "pieces", count: 1, gramsEach: 0, kcalEach: 0,
                 protein: 0, carbs: 0, fat: 0, trust: .estimate, found: false)
    }
}

extension FlowSample {
    /// What the mock knows when typed: a number first is the count. Anything else is not found.
    static func read(_ text: String) -> FlowFood? {
        var words = text.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return nil }
        var count = 1.0
        if let n = Double(words[0]) { count = n; words.removeFirst() }
        let name = words.joined(separator: " ")
        guard !name.isEmpty else { return nil }
        var food: FlowFood
        if name.hasPrefix("egg") {
            food = egg
        } else if name.hasPrefix("khinkal") {
            food = FlowFood(variants: ["Khinkali, meat", "Khinkali, cheese", "Khinkali, mushroom", "Khinkali, potato"], variant: 0,
                            unit: "piece", plural: "pieces", count: 1, gramsEach: 55, kcalEach: 110, protein: 5.5, carbs: 12, fat: 4.5,
                            trust: .verified, chips: ["Meat", "Cheese", "Mushroom", "Potato"], kcalByVariant: [110, 120, 85, 90])
        } else if name.hasPrefix("coffee") {
            food = FlowFood(variants: ["Black coffee", "Coffee with milk", "Latte", "Cappuccino"], variant: 0, unit: "cup", plural: "cups",
                            count: 1, gramsEach: 240, kcalEach: 2, protein: 0.3, carbs: 0, fat: 0, trust: .verified,
                            chips: ["Black", "With milk", "Latte", "Cappuccino"], kcalByVariant: [2, 38, 135, 110])
        } else if name.hasPrefix("banana") {
            food = FlowFood(variants: ["Banana"], variant: 0, unit: "banana", plural: "bananas", count: 1, gramsEach: 118, kcalEach: 105,
                            protein: 1.3, carbs: 27, fat: 0.4, trust: .verified)
        } else {
            food = unknown
            food.variants = [name.prefix(1).uppercased() + name.dropFirst()]
        }
        food.count = count
        return food
    }
}

struct NoopFoodFlowMock: View {
    /// `--noop-food-step sheet|open|missing|edit` opens on that tab.
    @State private var step: String = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--noop-food-step"), i + 1 < args.count else { return "type" }
        return args[i + 1]
    }()

    var body: some View {
        VStack(spacing: 0) {
            NoopTabs(options: [("Type", "type"), ("Sheet", "sheet"), ("Open", "open"), ("Not found", "missing"), ("Edit", "edit")],
                     selection: $step)
                .padding(.horizontal, NoopSpace.gutter)
                .padding(.top, NoopSpace.xs)
                .padding(.bottom, NoopSpace.s)
            Group {
                switch step {
                case "type": FlowTypeStep()
                case "sheet": FlowSheet(title: "Add food", foods: [FlowSample.egg, FlowSample.bread, FlowSample.coffee], open: nil)
                case "open": FlowSheet(title: "Add food", foods: [FlowSample.egg, FlowSample.bread, FlowSample.coffee], open: 0)
                case "missing": FlowSheet(title: "Add food", foods: [FlowSample.egg, FlowSample.tsoureki, FlowSample.unknown], open: nil)
                default: FlowSheet(title: "Edit food", foods: [FlowSample.egg], open: 0, editing: true)
                }
            }
            .id(step)
        }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
        .environment(\.noopAccent, NoopAccent.aqua)
    }
}

// MARK: Step 1 · typing in the Add popup

/// The Add popup as it is today; only the food row changes. One tap still logs, the variant is picked on the row,
/// and the line that confirms it says the count and offers Edit. Type any food; the mock knows eggs, khinkali,
/// coffee and banana, and shows anything else as not found.
private struct FlowTypeStep: View {
    /// `--noop-food-text "5 khinkali"` starts with those words typed.
    private static let start: String = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--noop-food-text"), i + 1 < args.count else { return "2 eggs" }
        return args[i + 1]
    }()
    @State private var text = Self.start
    @State private var food: FlowFood? = FlowSample.read(Self.start)
    @State private var logged: FlowFood?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: NoopSpace.m) {
            Spacer(minLength: 0)
            if let logged {
                confirmation(logged)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else if let food, food.found {
                row(food)
                    .transition(.opacity)
            } else if let food {
                missing(food)
                    .transition(.opacity)
            }
            field
        }
        .padding(.horizontal, NoopSpace.gutter)
        .padding(.bottom, NoopSpace.xl)
        .onChange(of: text) { _, new in
            noopWithAnimation(NoopMotion.settle) {
                food = FlowSample.read(new)
                if !new.isEmpty { logged = nil }
            }
        }
        .noopAnimation(NoopMotion.settle, value: food?.variant)
    }

    private func row(_ food: FlowFood) -> some View {
        let n = food.count.formatted(.number.precision(.fractionLength(0...1)))
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            Button {
                NoopHaptics.play(.add)
                noopWithAnimation(NoopMotion.settle) {
                    logged = food
                    text = ""
                }
            } label: {
                HStack(spacing: NoopSpace.s) {
                    NoopFoodIcon(name: food.name, size: 44, bare: true)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(food.count == 1 ? food.name : "\(n) × \(food.name)")
                                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                                .lineLimit(1)
                            FlowBadge(trust: food.trust, compact: true)
                        }
                        Text("\(Int(food.kcal)) kcal · \(food.amountWords)")
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                            .contentTransition(.numericText(value: food.kcal))
                    }
                    Spacer()
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(NoopHTMLColor.aquaInk)
                        .frame(width: 34, height: 34)
                        .background(NoopHTMLColor.aqua, in: Circle())
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            if food.variants.count > 1 {
                FlowVariantChips(food: Binding(get: { self.food ?? food }, set: { self.food = $0 }))
            }
        }
        .padding(NoopSpace.cardPadding)
        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func missing(_ food: FlowFood) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: NoopSpace.s) {
                Image(systemName: "questionmark")
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(NoopHTMLColor.warm)
                    .frame(width: 44, height: 44)
                    .background(NoopHTMLColor.warm.opacity(0.14), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(food.name).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        .lineLimit(1)
                    Text("Not in any list yet").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.warm)
                }
                Spacer()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: NoopSpace.xs) {
                    ForEach([("Ask Svea", "sparkle"), ("Scan label", "text.viewfinder"), ("Type it", "square.and.pencil")], id: \.0) { item in
                        Label(item.0, systemImage: item.1)
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            .lineLimit(1).fixedSize()
                            .padding(.horizontal, NoopSpace.s).frame(height: 36)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                }
            }
        }
        .padding(NoopSpace.cardPadding)
        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func confirmation(_ food: FlowFood) -> some View {
        let n = food.count.formatted(.number.precision(.fractionLength(0...1)))
        return HStack(spacing: NoopSpace.s) {
            NoopFoodIcon(name: food.name, size: 36, bare: true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Logged \(food.count == 1 ? food.name : "\(n) × \(food.name)")")
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1)
                Text("\(Int(food.kcal)) kcal · Lunch")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
            }
            Spacer()
            NoopActionButton(title: "Edit", variant: .secondary, size: .small, fullWidth: false) {}
                .fixedSize()
            NoopActionButton(title: "Undo", variant: .plain, size: .small, fullWidth: false) {
                noopWithAnimation(NoopMotion.settle) { logged = nil }
            }
            .fixedSize()
        }
        .padding(NoopSpace.cardPadding)
        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private var field: some View {
        HStack(spacing: NoopSpace.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(NoopHTMLColor.blueLight)
            TextField("Log anything… 2 beers, 20 min sauna", text: $text)
                .font(NoopHTMLFont.sans(NoopType.body))
                .foregroundStyle(NoopHTMLColor.ink)
                .focused($focused)
                .submitLabel(.done)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(NoopHTMLColor.faint)
                }
                .accessibilityLabel("Clear")
            }
            Image(systemName: "camera.viewfinder").foregroundStyle(NoopHTMLColor.blueLight)
        }
        .padding(.horizontal, NoopSpace.m)
        .frame(height: 56)
        .background(NoopHTMLColor.cardRaised, in: Capsule())
    }
}

// MARK: The one sheet

private struct FlowSheet: View {
    let title: String
    @State var foods: [FlowFood]
    @State var open: Int?
    var editing = false
    @State private var asking = false

    private var total: (kcal: Double, p: Double, c: Double, f: Double) {
        foods.filter(\.found).reduce((0, 0, 0, 0)) { ($0.0 + $1.kcal, $0.1 + $1.protein * $1.count, $0.2 + $1.carbs * $1.count, $0.3 + $1.fat * $1.count) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: NoopSpace.cardGap) {
                    totals
                    if !editing { search }
                    VStack(spacing: 0) {
                        ForEach(foods.indices, id: \.self) { i in
                            if i > 0 { Divider().overlay(Color.white.opacity(0.06)).padding(.leading, 68) }
                            FlowRow(food: $foods[i], open: open == i) {
                                noopWithAnimation(NoopMotion.settle) { open = open == i ? nil : i }
                            } remove: {
                                noopWithAnimation(NoopMotion.settle) { foods.remove(at: i); open = nil }
                            }
                        }
                    }
                    .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                    if editing {
                        FlowWhenRow()
                        NoopActionButton(title: "Delete from Lunch", systemImage: "trash", variant: .destructive) {}
                            .padding(.top, NoopSpace.s)
                    } else {
                        FlowWhenRow()
                        Text("Usually around now")
                            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).textCase(String.noopHasCaps ? .uppercase : nil)
                            .foregroundStyle(NoopHTMLColor.faint)
                            .padding(.top, NoopSpace.s)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: NoopSpace.xs) {
                                ForEach(["Banana", "Blueberries", "Greek yogurt"], id: \.self) { name in
                                    HStack(spacing: 6) {
                                        NoopFoodIcon(name: name, size: 26, bare: true)
                                        Text(name).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                                        Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(NoopHTMLColor.copy)
                                    }
                                    .padding(.horizontal, NoopSpace.s)
                                    .frame(height: 40)
                                    .background(NoopHTMLColor.card, in: Capsule())
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, NoopSpace.gutter)
                .padding(.bottom, 120)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .overlay(alignment: .bottom) {
            NoopActionButton(title: editing ? "Save" : "Add \(foods.filter(\.found).count) to Lunch · \(Int(total.kcal)) kcal",
                             systemImage: editing ? "checkmark" : "plus") { NoopHaptics.play(.save) }
                .padding(.horizontal, NoopSpace.gutter)
                .padding(.bottom, NoopSpace.l)
        }
    }

    private var header: some View {
        HStack {
            NoopIconButton(systemImage: "xmark", label: "Close") {}
            Spacer()
            VStack(spacing: 2) {
                Text(title).font(NoopHTMLFont.outfit(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text("Lunch · 2:41 PM").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, NoopSpace.gutter)
        .padding(.bottom, NoopSpace.s)
    }

    /// The whole meal in one line: what it comes to and how it splits.
    private var totals: some View {
        let t = total
        let sum = max(1, t.p * 4 + t.c * 4 + t.f * 9)
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(Int(t.kcal))").font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit().contentTransition(.numericText(value: t.kcal))
                Text("kcal").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                Spacer()
                Text("Leaves \(max(0, 1_480 - Int(t.kcal))) today")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
            }
            GeometryReader { geo in
                HStack(spacing: 3) {
                    Capsule().fill(NoopMacroTone.color(.protein)).frame(width: geo.size.width * t.p * 4 / sum)
                    Capsule().fill(NoopMacroTone.color(.carbs)).frame(width: geo.size.width * t.c * 4 / sum)
                    Capsule().fill(NoopMacroTone.color(.fat))
                }
            }
            .frame(height: 6)
            HStack {
                macro("Protein", t.p, .protein)
                Spacer()
                macro("Carbs", t.c, .carbs)
                Spacer()
                macro("Fat", t.f, .fat)
            }
        }
        .padding(NoopSpace.cardPadding)
        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .noopAnimation(NoopMotion.settle, value: t.kcal)
    }

    private func macro(_ label: String, _ grams: Double, _ n: Nutrient) -> some View {
        HStack(spacing: 6) {
            Circle().fill(NoopMacroTone.color(n)).frame(width: 7, height: 7)
            Text("\(grams.formatted(.number.precision(.fractionLength(0...1)))) g").monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink)
            Text(label).foregroundStyle(NoopHTMLColor.copy)
        }
        .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
    }

    private var search: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            HStack(spacing: NoopSpace.s) {
                Image(systemName: "magnifyingglass").foregroundStyle(NoopHTMLColor.copy)
                Text("Add another food").font(NoopHTMLFont.sans(NoopType.body)).foregroundStyle(NoopHTMLColor.faint)
                Spacer()
                Image(systemName: "barcode.viewfinder").foregroundStyle(NoopHTMLColor.inkSoft)
                Image(systemName: "camera").foregroundStyle(NoopHTMLColor.inkSoft)
            }
            .padding(.horizontal, NoopSpace.m)
            .frame(height: 52)
            .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        }
        .padding(.top, NoopSpace.xs)
    }
}

/// One food: picture, name, trust, amount, kcal. Tapped, it opens in place for the variant, the amount and the
/// numbers; nothing else opens on top.
private struct FlowRow: View {
    @Binding var food: FlowFood
    let open: Bool
    let toggle: () -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Button(action: toggle) {
                HStack(spacing: NoopSpace.s) {
                    if food.found {
                        NoopFoodIcon(name: food.name, size: 44, bare: true)
                    } else {
                        Image(systemName: "questionmark")
                            .font(.system(size: 17, weight: .semibold)).foregroundStyle(NoopHTMLColor.warm)
                            .frame(width: 44, height: 44)
                            .background(NoopHTMLColor.warm.opacity(0.14), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(food.name).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                                .lineLimit(1)
                            if food.found { FlowBadge(trust: food.trust, compact: true) }
                        }
                        Text(food.found ? food.amountWords : "Not in any list yet")
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(food.found ? NoopHTMLColor.copy : NoopHTMLColor.warm)
                            .monospacedDigit()
                            .contentTransition(.numericText(value: food.count))
                    }
                    Spacer(minLength: 0)
                    if food.found {
                        Text("\(Int(food.kcal))").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
                        + Text(" kcal").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            if !food.found {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: NoopSpace.xs) {
                        chip("Ask Svea", "sparkle")
                        chip("Scan label", "text.viewfinder")
                        chip("Type it", "square.and.pencil")
                    }
                }
            } else if open {
                FlowVariantChips(food: $food)
                FlowAmount(food: $food)
                HStack {
                    FlowBadge(trust: food.trust, compact: false)
                    Spacer()
                    Button("Remove", role: .destructive, action: remove)
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.red)
                }
                .transition(.opacity)
            }
        }
        .padding(NoopSpace.cardPadding)
        .noopAnimation(NoopMotion.quick, value: food.count)
    }

    private func chip(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(NoopHTMLColor.ink)
            .padding(.horizontal, NoopSpace.s)
            .frame(height: 36)
            .background(Color.white.opacity(0.08), in: Capsule())
    }
}

/// How it was made, when a food has common ways; one tap swaps the picture and the numbers.
private struct FlowVariantChips: View {
    @Binding var food: FlowFood

    var body: some View {
        if food.variants.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: NoopSpace.xs) {
                    ForEach(food.variants.indices, id: \.self) { i in
                        let on = i == food.variant
                        Button {
                            NoopHaptics.play(.tick)
                            food.variant = i
                            if food.kcalByVariant.indices.contains(i) { food.kcalEach = food.kcalByVariant[i] }
                        } label: {
                            Text(food.chips.indices.contains(i) ? food.chips[i] : food.variants[i])
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(on ? NoopHTMLColor.aquaInk : NoopHTMLColor.ink)
                                .padding(.horizontal, NoopSpace.s)
                                .frame(height: 34)
                                .background(on ? NoopHTMLColor.aqua : Color.white.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                    }
                }
            }
        }
    }
}

/// The amount in the food's own unit first (eggs, slices, cups), grams beside it.
private struct FlowAmount: View {
    @Binding var food: FlowFood
    @State private var inGrams = false

    var body: some View {
        HStack(spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(inGrams ? "\(Int((food.gramsEach * food.count).rounded())) g"
                             : "\(food.count.formatted(.number.precision(.fractionLength(0...1)))) \(food.count == 1 ? food.unit : food.plural)")
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit().contentTransition(.numericText(value: food.count))
                HStack(spacing: NoopSpace.xs) {
                    unitChip(food.plural, on: !inGrams) { inGrams = false }
                    unitChip("g", on: inGrams) { inGrams = true }
                }
            }
            Spacer()
            stepper("minus") { if food.count > 0.5 { food.count -= food.count > 1 ? 1 : 0.5 } }
            stepper("plus") { food.count += food.count < 1 ? 0.5 : 1 }
        }
        .padding(NoopSpace.s)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
    }

    private func unitChip(_ title: String, on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            Text(title).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(on ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                .padding(.horizontal, 10).frame(height: 26)
                .background(on ? Color.white.opacity(0.14) : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func stepper(_ symbol: String, _ tap: @escaping () -> Void) -> some View {
        Button {
            NoopHaptics.play(.tick)
            tap()
        } label: {
            Image(systemName: symbol).font(.system(size: 17, weight: .bold)).foregroundStyle(NoopHTMLColor.ink)
                .frame(width: 48, height: 48)
                .background(Color.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

/// How far to trust the numbers, in a glyph; the word only where there is room.
private struct FlowBadge: View {
    let trust: FlowTrust
    let compact: Bool

    var body: some View {
        if compact {
            Image(systemName: trust.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(trust.tint)
                .accessibilityLabel(trust.words)
        } else {
            Label(trust.words, systemImage: trust.symbol)
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(trust.tint)
                .padding(.horizontal, 10).frame(height: 28)
                .background(trust.tint.opacity(0.12), in: Capsule())
        }
    }
}

private struct FlowWhenRow: View {
    var body: some View {
        HStack {
            Label("When", systemImage: "clock").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            Spacer()
            Text("Today").pill()
            Text("2:41 PM").pill()
        }
        .padding(NoopSpace.cardPadding)
        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }
}

private extension Text {
    func pill() -> some View {
        font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
            .padding(.horizontal, NoopSpace.s).frame(height: 34)
            .background(Color.white.opacity(0.08), in: Capsule())
    }
}
#endif
