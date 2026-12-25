import SwiftUI
import PhotosUI
import WhoopStore

// MARK: - Add food
//
// The wearer's question is "what did I just eat, and what did it come to?". The sheet answers the second
// half as they type the first: the kcal figure counts up, the macro bar grows to the split. Foods eaten
// before are one tap away, scaled by the servings stepper. Nothing waits on the network or a model.

/// Protein, carbs and fat keep one colour each, everywhere food is drawn.
enum NoopMacroTone {
    /// What is left of a macro, said with status colour: green once met, amber past the goal. Protein is a
    /// target to reach, not a limit, so anything past it is still "goal met" (9 Nov 2026).
    static func left(_ n: Nutrient, _ left: Double, word: String = String(localized: "to go")) -> (text: String, color: Color) {
        if abs(left) < 0.5 || (n == .protein && left < 0) { return ("goal met".noopLocalized, NoopHTMLColor.green) }
        if left > 0 { return ("\(Int(left.rounded())) g \(word.noopLocalized)", NoopHTMLColor.copy) }
        return (String(localized: "\(Int((-left).rounded())) g over"), NoopHTMLColor.warm)
    }

    static func color(_ n: Nutrient) -> Color {
        switch n {
        // Their own colours, away from the status hues: green, amber and red only ever say how
        // the day is going. Rich mid tones, so they read warm on the dark cards rather than washed out.
        case .protein: NoopIntakeTone.own(\.protein) ?? Color(hex: 0x3F8EFC)
        case .carbs: NoopIntakeTone.own(\.carbs) ?? Color(hex: 0x9A86FF)
        case .fat: NoopIntakeTone.own(\.fat) ?? Color(hex: 0xEC6FC4)
        default: NoopHTMLColor.inkSoft
        }
    }

    static func name(_ n: Nutrient) -> String {
        switch n {
        case .energy: "Energy"
        case .protein: "Protein"
        case .carbs: "Carbs"
        case .fat: "Fat"
        case .fiber: String(localized: "Fiber")
        case .sugar: String(localized: "Sugar")
        case .addedSugar: String(localized: "Added sugar")
        case .saturatedFat: String(localized: "Saturated fat")
        case .sodium: "Sodium"
        case .caffeine: "Caffeine"
        case .alcohol: "Alcohol"
        default: n.rawValue
        }
    }

    static func unit(_ n: Nutrient) -> String {
        switch n.unit {
        case .kcal: String(localized: "kcal"); case .g: String(localized: "g"); case .mg: String(localized: "mg")
        case .mcg: String(localized: "µg"); case .ml: String(localized: "ml")
        }
    }
}

struct NoopFoodSheet: View {
    /// The day the food goes on (the day you are in, `NoopCycleDay`).
    let day: String
    /// A barcode or label from the food camera, applied as the sheet opens.
    var startingScan: NoopFoodCameraResult? = nil
    /// Told the row it made or changed, so the caller can offer Undo.
    var onDone: (LogEntryRow?) -> Void = { _ in }
    /// Set by the recipe sheet: the food chosen here becomes an ingredient instead of going on the day
    /// (14 Nov 2026). Search, barcode, label and the amount dial work as they do for logging.
    var pickIngredient: ((FoodDraft) -> Void)? = nil
    private var isPicking: Bool { pickIngredient != nil }
    /// From My foods › New custom food: make a food with every number on its label and keep it, without logging it.
    var customOnly = false

    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var servings: Double = 1
    /// Per ONE serving, as typed or picked; the totals are these times `servings`.
    @State private var fields: [Nutrient: String] = [:]
    @State private var at = Date()
    /// A picture of a food made here, kept with it in My foods (9 Nov 2026).
    @State private var foodPhoto: UIImage?
    @State private var photoItem: PhotosPickerItem?
    @State private var takingPhoto = false
    /// One of the 3D food pictures chosen for a food made here (`NoopFoodPictures`, 15 Nov 2026).
    @State private var foodPicture: String?
    @State private var pickingPicture = false
    @State private var showMore = false
    @State private var recents: [FoodItemRow] = []
    /// What the food log suggests now: foods ranked, the usual meal, yesterday's same meal.
    @State private var suggestions = FoodSuggestions()
    /// A food found in the library, by search or by barcode. Its servings drive "How much".
    @State private var picked: FoodCandidate?
    /// The found-food screen's two folds (9 Nov 2026): how much, and the full label.
    @State private var showingAmount = false
    @State private var showingDetails = false
    @State private var poured = false
    @State private var servingIndex = 0
    @State private var saving = false
    /// Search as you type: your own foods first, then Open Food Facts.
    @State private var results: [FoodCandidate] = []
    @State private var searching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var scanning = false
    /// A barcode Open Food Facts did not know: it stays with the food you make, so the next scan finds it.
    @State private var unknownBarcode: String?
    /// The scanned barcode's product was found by name, without its numbers.
    @State private var namedBarcode = false
    /// What a scanned label's figures are for ("45 g", "100 g"), shown under them and kept with the food.
    @State private var labelServing: FoodServing?
    @State private var labelNote: String?
    /// Svea estimates from words or a photo, when the wearer turned Svea on.
    /// The recipe builder, opened from "Make a recipe".
    /// Every nutrient a label can carry, grouped, for a food made by hand (14 Nov 2026).
    @State private var showAll = false
    /// Blank nutrients are folded into one line once the food has numbers; this shows them again.
    @State private var showEmpty = false
    /// Today's targets, for what this food is of each one ("16% of today").
    @State private var dayTargets: NutritionTargets?
    /// The amount panel (type any amount in any unit the food has).
    @State private var choosingAmount = false
    /// The unit the amount was typed in, when it is not one of the food's servings ("50 g" of a "1 medium" food).
    @State private var amountUnit: NoopAmountUnit?

    private enum Field: Hashable { case name, nutrient(Nutrient) }
    @FocusState private var focused: Field?

    private static let main: [Nutrient] = [.energy, .protein, .carbs, .fat]
    private static let more: [Nutrient] = [.fiber, .sugar, .addedSugar, .saturatedFat, .sodium, .caffeine, .alcohol]

    // MARK: Numbers

    private func value(_ n: Nutrient) -> Double? {
        guard let raw = fields[n]?.replacingOccurrences(of: ",", with: "."), !raw.isEmpty else { return nil }
        return Double(raw).flatMap { $0 >= 0 ? $0 : nil }
    }

    /// For one serving.
    private var perServing: Nutrients {
        Nutrients(Dictionary(uniqueKeysWithValues: Nutrient.allCases.compactMap { n in value(n).map { (n, $0) } }))
    }

    private var eaten: Nutrients { perServing.scaled(by: servings) }

    private var kcal: Double { eaten[.energy] ?? eaten.energyFromMacros }
    private var kcalIsEstimate: Bool { eaten[.energy] == nil && kcal > 0 }

    private var canSave: Bool {
        !saving && !name.trimmingCharacters(in: .whitespaces).isEmpty && (kcal > 0 || !perServing.isEmpty)
    }

    // MARK: Body

    /// A food found (scan, search, My foods) is confirmed on one screen: what it is, how much,
    /// the total and Add. Making a food by hand keeps the full form.
    private var isFound: Bool { picked != nil && !showsResults }

    var body: some View {
        Group {
            if isFound { foundBody.transition(.opacity) } else { formBody.transition(.opacity) }
        }
        .noopSheetHeader {
            NoopSheetHeader(title: customOnly ? "New custom food" : "Add ingredient",
                            subtitle: customOnly ? String(localized: "Saved to My foods") : isPicking ? String(localized: "To your recipe")
                                : "\(FoodLog.mealName(at: at)) · \(at.formatted(date: .omitted, time: .shortened))",
                            closeLabel: "Cancel") { dismiss() } trailing: {
                if !isFound {
                    NoopSheetAction(title: customOnly ? "Save" : "Add", enabled: canSave) { save() }
                }
            }
        }
        .noopAnimation(NoopMotion.reveal, value: isFound)
        .sheet(isPresented: $choosingAmount) { amountPanel }
    }

    private var formBody: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                if !showsResults { hero.noopSheetEntrance(0).transition(.opacity.combined(with: .scale(scale: 0.97))) }
                nameSection.noopSheetEntrance(1)
                if showsResults, !customOnly { resultList.transition(.opacity.combined(with: .move(edge: .top))) }
                if !customOnly, !recents.isEmpty, picked == nil, labelServing == nil, !showsResults { recentRow.noopSheetEntrance(2) }
                amountSection.noopSheetEntrance(2)
                nutrientSection.noopSheetEntrance(3)
                if picked?.source == "off" { credit }
                if customOnly {
                    photoRow.noopSheetEntrance(4)
                    pictureRow.noopSheetEntrance(4)
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollDismissesKeyboard(.interactively)
        // The field being typed in stays above the keypad.
        .onChange(of: focused) { _, field in
            guard case .nutrient(let n)? = field else { return }
            noopWithAnimation(NoopMotion.reveal) { proxy.scrollTo(n, anchor: .center) }
        }
        }
        .keyboardDoneToolbar($focused)
        .onChange(of: name) { _, text in scheduleSearch(text) }
        .sheet(isPresented: $scanning) {
            NoopBarcodeScanSheet { code in Task { await scanned(code) } }
                .noopSheet([.large])
        }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
        .task {
            await load()
            switch startingScan {
            case .barcode(let code): await scanned(code)
            case .label(let rows): applyLabel(rows)
            default: break
            }
        }
    }

    // MARK: Hero: the figure, and what it is made of

    /// The food's colour, when its name has an emoji: its cards glow with it (14 Nov 2026).
    private var foodTint: Color? { NoopFoodTint.of(name.trimmingCharacters(in: .whitespaces)) }

    private var hero: some View {
        let named = name.trimmingCharacters(in: .whitespaces)
        return VStack(spacing: NoopSpace.s) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                // The food's own emoji before its total, once its name has one: "🌯 529 kcal".
                if NoopFoodEmoji.of(named) != nil {
                    emojiBadge(named)
                        // Centred on the digits' height (about 0.72 em), not on the text line: the line also
                        // holds room below the baseline that digits never use.
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + NoopType.title1 * 1.5 * 0.36 }
                        .padding(.trailing, 4)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
                Text(kcal.rounded().formatted(.number.precision(.fractionLength(0))))
                    // A screen's one big figure is Outfit 200, as on the Nutrition ring (11 Nov 2026).
                    .font(NoopHTMLFont.outfit200(NoopType.title1 * 1.5))
                    .tracking(-1.5)
                    .foregroundStyle(kcal > 0 ? AnyShapeStyle(NoopHTMLColor.ink) : AnyShapeStyle(NoopQuietInk(.muted)))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: kcal))
                    .noopAnimation(NoopMotion.quick, value: kcal)
                Text("kcal")
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.copy)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(kcalIsEstimate ? String(localized: "About \(Int(kcal)) kilocalories, from the macros") : String(localized: "\(Int(kcal)) kilocalories"))
            if kcalIsEstimate {
                Text("From the macros")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .transition(.opacity)
            }
            NoopMacroBar(nutrients: eaten).frame(height: 10)
            HStack(spacing: 0) {
                ForEach(Nutrient.macros, id: \.self) { n in
                    VStack(spacing: 2) {
                        Text("\(Self.grams(eaten[n])) g")
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                            .monospacedDigit()
                            .contentTransition(.numericText(value: eaten[n] ?? 0))
                            .noopAnimation(NoopMotion.quick, value: eaten[n] ?? 0)
                        HStack(spacing: 5) {
                            Circle().fill(NoopMacroTone.color(n)).frame(width: 6, height: 6)
                            Text(NoopMacroTone.name(n).noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopHTMLColor.copy)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(NoopSpace.cardPadding)
        .modifier(NoopFoodCardSurface(tint: foodTint, on: true))
        .noopAnimation(NoopMotion.reveal, value: kcalIsEstimate)
    }

    /// The food's emoji in its own light, ringed by its share of today's energy (14 Nov 2026).
    private func emojiBadge(_ named: String) -> some View {
        ZStack {
            if let share = dayShare(.energy) {
                Circle().stroke(Color.white.opacity(0.08), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: min(1, share))
                    .stroke(foodTint ?? NoopHTMLColor.aqua, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(duration: 0.45, bounce: 0.12), value: share)
            }
            NoopFoodIcon(id: nil, name: named, size: 36, bare: true)
        }
        .frame(width: 56, height: 56)
        // The glow spills past the ring without taking room in the row.
        .background {
            if let foodTint {
                Circle()
                    .fill(RadialGradient(colors: [foodTint.opacity(0.40), foodTint.opacity(0.10), .clear],
                                         center: .center, startRadius: 0, endRadius: 40))
                    .frame(width: 80, height: 80)
                    .blur(radius: 4)
            }
        }
        .accessibilityHidden(true)
    }

    private static func grams(_ v: Double?) -> String {
        guard let v else { return "–" }
        return v < 10 ? v.formatted(.number.precision(.fractionLength(0...1))) : Int(v.rounded()).formatted()
    }

    // MARK: Name and recents

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel(customOnly ? "Its name" : "What you ate")
            HStack(spacing: NoopSpace.xs) {
                Image(systemName: picked == nil ? "magnifyingglass" : "checkmark.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(picked == nil ? NoopHTMLColor.muted : NoopHTMLColor.green)
                    .contentTransition(.symbolEffect(.replace))
                TextField("", text: $name, prompt: Text(customOnly ? "Name it, or scan its label" : "Search or name it").foregroundStyle(NoopQuietInk()))
                    .focused($focused, equals: .name)
                    // Brands and dish names are not dictionary words: autocorrect only mangles them.
                    .autocorrectionDisabled()
                    .font(NoopHTMLFont.sans(NoopType.body))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .submitLabel(.next)
                    .onSubmit { focused = .nutrient(.energy) }
                    .accessibilityLabel("Food name")
                if searching {
                    ProgressView().controlSize(.small).tint(NoopHTMLColor.muted)
                }
                NoopLabelScanButton { rows in applyLabel(rows) }
                Button { focused = nil; scanning = true } label: {
                    Image(systemName: "barcode.viewfinder")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .frame(width: 40, height: 40)
                        .background(Color.white.opacity(0.07), in: Circle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel("Scan a barcode")
            }
            .modifier(NoopFoodFieldStyle(tint: foodTint))
            if let brand = picked?.brand {
                Text(brand)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .padding(.leading, NoopSpace.xxs)
            }
            if let labelNote {
                Text(labelNote)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(labelNote.hasPrefix("Couldn") ? NoopHTMLColor.warm : NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            if unknownBarcode != nil {
                Text(labelServing == nil
                     ? (namedBarcode
                        ? "Found its name, not its nutrition. Scan the label, and the next scan will know it."
                        : "Not found by barcode. Scan its nutrition label and name it, and the next scan will know it.")
                     : "Name it and add it, and the next scan of this barcode will know it.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.warm)
                    .fixedSize(horizontal: false, vertical: true)
                if labelServing == nil {
                    NoopLabelScanButton(title: "Scan the label") { rows in applyLabel(rows) }
                }
            }
        }
    }

    // MARK: Search

    private var showsResults: Bool { picked == nil && focused == .name && !results.isEmpty }

    private var resultList: some View {
        VStack(spacing: 0) {
            // Each named by its own kind ("Cheese pizza", "Pepperoni pizza"), not the table's long name.
            let shown = Array(results.prefix(8))
            let kinds = MealReader.kinds(shown.map(\.name), typed: FoodDatabase.terms(name))
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, food in
                Button { pick(food) } label: { resultRow(food, title: Self.shortName(food, kind: kinds[index], typed: FoodDatabase.terms(name))) }
                    .buttonStyle(NoopPlainHitStyle())
                if food.id != results.prefix(8).last?.id {
                    Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5).padding(.leading, NoopSpace.cardPadding)
                }
            }
        }
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    /// A table food by its head and kind ("Pizza, pepperoni topping, regular crust, …" is "Pepperoni pizza"); a
    /// branded or own food keeps its name.
    static func shortName(_ food: FoodCandidate, kind: String, typed: [String] = []) -> String {
        guard ["usda", "bls"].contains(food.source), food.name.contains(",") else { return food.name }
        let segments = food.name.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        var head = segments[0]
        // Filed under a group ("Beverages, coffee, brewed"): the food is the part the words name ("Brewed coffee").
        let said = { (part: String) in FoodDatabase.terms(part).contains { w in typed.contains { w.hasPrefix($0) } } }
        if !typed.isEmpty, !said(head), segments.count > 1, said(segments[1]) {
            head = segments[1].prefix(1).uppercased() + segments[1].dropFirst()
        }
        return kind == MealReader.plainLabel ? head : MealReader.name(variant: kind, of: head)
    }

    private func resultRow(_ food: FoodCandidate, title: String) -> some View {
        let serving = food.servings[food.usualServing]
        let factor = Self.factor(food, serving: food.usualServing)
        return HStack(spacing: NoopSpace.s) {
            NoopFoodIcon(id: food.id.hasPrefix("food-") ? food.id : nil, name: food.name, size: 36)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .lineLimit(1)
                    NoopFoodTrustMark(source: food.source)
                }
                Text([food.brand, NoopFoodWords.amount(serving: serving.label, grams: serving.grams)].compactMap { $0 }.joined(separator: " · "))
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .lineLimit(1)
            }
            Spacer(minLength: NoopSpace.xs)
            Text("\(Int((food.kcalPerReference * factor).rounded())) kcal")
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .monospacedDigit()
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// How much of the reference amount one `serving` is: 330 ml of a "100 ml" reference is 3.3.
    private static func factor(_ food: FoodCandidate, serving index: Int) -> Double {
        guard food.servings.indices.contains(index), index > 0,
              let ref = food.servings[0].grams, ref > 0, let g = food.servings[index].grams else { return 1 }
        return g / ref
    }

    /// The number a typed food starts with: "2 eggs" → 2, "half an avocado" → 0.5, "1.5 cups rice" → 1.5.
    static func leadingCount(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ",", with: ".")
        let words: [String: Double] = ["half": 0.5, "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4]
        guard let first = t.split(separator: " ").first.map(String.init) else { return nil }
        if let n = Double(first), n > 0, n <= 20 { return n }
        if let n = words[first], n != 1 { return n }
        return nil
    }

    /// Letters and digits only, lower case: "Coca Cola" and "Coca-Cola" are the same words.
    private static func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    private func scheduleSearch(_ text: String) {
        searchTask?.cancel()
        guard !customOnly else { return }
        if let found = picked {
            // Only typing in the field lets go of a picked food. The keyboard re-committing its own text as the
            // field loses focus (autocorrect) must not.
            guard focused == .name, Self.plain(text) != Self.plain(found.name) else { return }
            picked = nil
            servingIndex = 0
        }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.count >= 2 else {
            noopWithAnimation(NoopMotion.fade) { results = [] }
            searching = false
            return
        }
        searchTask = Task {
            let score = suggestions.score
            let own = await repo.libraryMatches(words).filter { !isPicking || $0.source != Recipe.source }.enumerated()
                .sorted { (score[FoodRanker.key($0.element.name)] ?? 0, -$0.offset) > (score[FoodRanker.key($1.element.name)] ?? 0, -$1.offset) }
                .map(\.element)
            // Everyday foods answer at once, from the table on the phone.
            let everyday = await FoodDatabase.shared.search(words, limit: 6).map(\.candidate)
            guard !Task.isCancelled else { return }
            let local = own + everyday.filter { e in !own.contains { $0.name == e.name } }
            noopWithAnimation(NoopMotion.fade) { results = local }
            // Open Food Facts asks apps to search sparingly: wait for a pause in the typing.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, words.count >= 3 else { return }
            searching = true
            let found = (try? await OpenFoodFacts.search(words)) ?? []
            guard !Task.isCancelled else { return }
            searching = false
            let known = Set(own.compactMap(\.barcode))
            noopWithAnimation(NoopMotion.fade) {
                results = local + found.filter { $0.barcode.map { !known.contains($0) } ?? true }.prefix(8)
            }
        }
    }

    /// The label's figures into the fields, for the portion people eat when the label names one.
    private func applyLabel(_ rows: [String]) {
        let read = FoodLabelReader.read(rows: rows)
        guard !read.nutrients.isEmpty else {
            NoopHaptics.play(.cancel)
            noopWithAnimation(NoopMotion.reveal) {
                labelNote = String(localized: "Couldn't read a nutrition table there. Try again with the table filling the frame.")
            }
            return
        }
        var per = read.nutrients
        var serving = read.reference ?? read.serving
        // A per-100 g table with a named portion: the portion is what was eaten.
        if let ref = read.reference, let ref100 = ref.grams, let portion = read.serving, let g = portion.grams, g > 0 {
            per = read.nutrients.scaled(by: g / ref100)
            serving = portion
        }
        NoopHaptics.play(.save)
        noopWithAnimation(NoopMotion.reveal) {
            picked = nil
            servings = 1
            fields = Self.fields(per)
            showMore = Self.more.contains { per[$0] != nil }
            showAll = per.values.keys.contains { !Self.main.contains($0) && !Self.more.contains($0) }
            labelServing = serving
            labelNote = serving.map { String(localized: "From the label, for \($0.label). Check the figures before you add.") }
            ?? String(localized: "From the label. Check the figures before you add.")
        }
        if name.trimmingCharacters(in: .whitespaces).isEmpty { focused = .name }
    }

    /// Kept in my foods and searchable, never offered again.
    private func dontSuggest(_ food: FoodItemRow) {
        NoopHaptics.play(.remove)
        FoodRankerMemory.hide(food.name)
        noopWithAnimation(NoopMotion.reveal) { suggestions.ranked.removeAll { $0.key == FoodRanker.key(food.name) } }
    }

    /// Out of the library: what was logged with it stays logged.
    private func forget(_ food: FoodItemRow) {
        NoopHaptics.play(.remove)
        let index = recents.firstIndex { $0.id == food.id }
        noopWithAnimation(NoopMotion.reveal) { recents.removeAll { $0.id == food.id } }
        Task {
            await repo.deleteFoodItem(id: food.id)
            // Undo writes the same food back and returns it to its place in the list.
            let undo = NoopToastCenter.Action(title: String(localized: "Undo")) {
                Task {
                    await repo.saveFoodItem(food)
                    guard !recents.contains(where: { $0.id == food.id }) else { return }
                    noopWithAnimation(NoopMotion.reveal) { recents.insert(food, at: min(index ?? 0, recents.count)) }
                }
            }
            NoopToastCenter.shared.show(String(localized: "Food forgotten"), symbol: "trash", actions: [undo])
        }
    }

    private func scanned(_ code: String) async {
        searching = true
        let found = await repo.findBarcode(code)
        searching = false
        switch found {
        case .food(let food):
            pick(food)
            unknownBarcode = nil
            namedBarcode = false
        case .named(let hint):
            // Known by name, not by numbers: the name is filled, the label scan gives the rest.
            NoopHaptics.play(.tick)
            noopWithAnimation(NoopMotion.reveal) {
                name = hint.name
                unknownBarcode = code
                namedBarcode = true
            }
        case .none:
            NoopHaptics.play(.cancel)
            noopWithAnimation(NoopMotion.reveal) { unknownBarcode = code; namedBarcode = false }
            focused = .name
        }
    }

    /// Your foods in the ranker's order (most likely now first), then the rest as they were.
    private var orderedRecents: [FoodItemRow] {
        let score = suggestions.score
        guard !score.isEmpty else { return recents }
        let hidden = FoodRankerMemory.hidden
        let shown = recents.filter { !hidden.contains(FoodRanker.key($0.name)) }
        let known = shown.filter { score[FoodRanker.key($0.name)] != nil }
            .sorted { score[FoodRanker.key($0.name)]! > score[FoodRanker.key($1.name)]! }
        return known + shown.filter { score[FoodRanker.key($0.name)] == nil }
    }

    private var recentRow: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel(suggestions.timely ? "Usually around now" : "Again")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: NoopSpace.xs) {
                    ForEach(orderedRecents.prefix(12)) { food in
                        Button { pick(FoodCandidate(food)) } label: {
                            HStack(spacing: NoopSpace.xs) {
                            NoopFoodIcon(id: food.id, name: food.name, size: 34)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(food.name)
                                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                    .foregroundStyle(NoopHTMLColor.ink)
                                    .lineLimit(1)
                                    .minimumScaleFactor(1)
                                Text("\(Int((food.nutrients[.energy] ?? food.nutrients.energyFromMacros).rounded())) kcal · \(food.servings[0].label)")
                                    .font(NoopHTMLFont.sans(NoopType.caption))
                                    .foregroundStyle(NoopHTMLColor.copy)
                                    .monospacedDigit()
                                    .lineLimit(1)
                            }
                            }
                            .padding(.leading, NoopSpace.xs).padding(.trailing, NoopSpace.s)
                            .frame(height: 52)
                            .frame(maxWidth: 200, alignment: .leading)
                            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                                .strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                        .accessibilityLabel("\(food.name), \(Int(food.nutrients.kcal)) kilocalories")
                        .contextMenu {
                            Button { dontSuggest(food) } label: {
                                Label("Don't suggest", systemImage: "eye.slash")
                            }
                            Button(role: .destructive) { forget(food) } label: {
                                Label("Remove from my foods", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    // MARK: Amount

    private var amountSection: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel("How much")
            if let picked, picked.servings.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: NoopSpace.xs) {
                        ForEach(Array(picked.servings.enumerated()), id: \.offset) { i, serving in
                            NoopChip(title: serving.label, isOn: servingIndex == i && amountUnit == nil) {
                                NoopHaptics.play(.tick)
                                amountUnit = nil
                                choose(serving: i, of: picked)
                            }
                        }
                    }
                }
                .scrollClipDisabled()
            }
            HStack(spacing: NoopSpace.s) {
                Button { focused = nil; choosingAmount = true } label: {
                    HStack(spacing: NoopSpace.xs) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(servingsText)
                                .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                                .monospacedDigit()
                                .contentTransition(.numericText(value: servings))
                            if let label = servingLabel, amountUnit == nil {
                                Text(label.noopLocalized)
                                    .font(NoopHTMLFont.sans(NoopType.caption))
                                    .foregroundStyle(NoopHTMLColor.copy)
                            }
                        }
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(NoopHTMLColor.chevronDim)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopPlainHitStyle())
                .accessibilityHint("Type an amount in grams or servings")
                stepper
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .frame(minHeight: 64)
            .modifier(NoopFoodCardSurface(tint: foodTint, on: true))
        }
    }

    /// What one serving is, when it says more than "1 serving": "1 pot · 150 g".
    private var chosenServing: FoodServing? {
        guard let picked else { return nil }
        return picked.servings.indices.contains(servingIndex) ? picked.servings[servingIndex] : picked.servings.first
    }

    private var servingLabel: String? {
        let serving = chosenServing ?? labelServing
        guard let serving else { return nil }
        if byWeight != nil { return nil }
        let grams = serving.grams.map { "\(Int($0.rounded())) g" }
        // A database's long label ("1 NLEA serving · Bananas, raw") says nothing a person reads: the weight does.
        let clean = NoopAmountUnit(label: serving.label, perUnit: 1, isServing: true).short != String(localized: "serving")
        let parts = [serving.label == "1 serving" || serving.label.isEmpty || !clean ? nil : serving.label,
                     grams.flatMap { serving.label.contains($0) || serving.label.contains("ml") ? nil : $0 }].compactMap { $0 }
        return parts.isEmpty ? nil : String(localized: "One is \(parts.joined(separator: " · "))")
    }

    /// A "100 g" or "100 ml" reference reads in weight: 1.5 of it is "150 g".
    private var byWeight: (unit: String, per: Double)? {
        guard let s = chosenServing, let g = s.grams,
              s.label.range(of: #"^\d+(\.\d+)? (g|ml)$"#, options: .regularExpression) != nil else { return nil }
        return (s.label.hasSuffix("ml") ? "ml" : "g", g)
    }

    /// The units this food's amount can be typed in, relative to the serving its fields describe.
    private var amountUnits: [NoopAmountUnit] {
        if let picked { return NoopAmountUnit.units(for: picked.servings) }
        return NoopAmountUnit.units(for: [labelServing ?? FoodServing(label: String(localized: "1 serving"))])
    }

    /// The fields describe one `chosenServing`; in reference servings (`servings[0]`) that amount is this many.
    private var referencePerChosen: Double {
        guard let picked else { return 1 }
        return Self.factor(picked, serving: servingIndex)
    }

    private var servingsText: String {
        if let u = amountUnit, !u.isServing {
            return "\(NoopAmountUnit.text(servings * referencePerChosen / u.perUnit)) \(u.label)"
        }
        if let w = byWeight { return "\(Int((servings * w.per).rounded())) \(w.unit)" }
        let n = servings.formatted(.number.precision(.fractionLength(0...2)))
        return servings == 1 ? String(localized: "1 serving") : String(localized: "\(n) servings")
    }

    private var stepper: some View {
        HStack(spacing: NoopSpace.xs) {
            stepButton("minus", label: "Less", enabled: servings > 0.25) { step(-1) }
            stepButton("plus", label: "More", enabled: servings < 20) { step(1) }
        }
        .sensoryFeedback(.selection, trigger: servings)
    }

    private func stepButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(enabled ? AnyShapeStyle(NoopHTMLColor.ink) : AnyShapeStyle(NoopQuietInk(.muted)))
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.07), in: Circle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// Halves below one serving, whole servings above: what people actually eat.
    private func step(_ direction: Int) {
        let steps: [Double] = [0.25, 0.5, 0.75, 1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10, 12, 15, 20]
        let i = steps.firstIndex(where: { $0 >= servings - 1e-9 }) ?? (steps.count - 1)
        let exact = abs(steps[i] - servings) < 1e-9
        let next = direction > 0 ? (exact ? min(i + 1, steps.count - 1) : i) : max(i - 1, 0)
        noopWithAnimation(NoopMotion.quick) { servings = steps[next] }
    }

    // MARK: Nutrients

    private var nutrientSection: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel(servings == 1 ? "In it" : "In one serving")
            VStack(spacing: 0) {
                ForEach(Self.main.filter(shows), id: \.self) { n in nutrientRow(n) }
                if showMore {
                    ForEach(Self.more.filter(shows), id: \.self) { n in nutrientRow(n) }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if showAll {
                    ForEach([Nutrient.Group.fats, .minerals, .vitamins, .other], id: \.self) { group in
                        let rows = Self.extra(group).filter(shows)
                        if !rows.isEmpty {
                            Text(NoopNutritionFactsSheet.title(group).uppercased())
                                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.2)
                                .foregroundStyle(NoopQuietInk())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, NoopSpace.cardPadding).padding(.top, NoopSpace.s)
                            ForEach(rows, id: \.self) { n in nutrientRow(n) }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
                let blank = hiddenBlanks
                if !blank.isEmpty {
                    Button {
                        noopWithAnimation(NoopMotion.reveal) { showEmpty = true }
                    } label: {
                        HStack(spacing: NoopSpace.s) {
                            Text(Self.notOnLabel(blank))
                                .font(NoopHTMLFont.sans(NoopType.footnote))
                                .foregroundStyle(NoopQuietInk())
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: NoopSpace.s)
                            Text("Add".noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.inkSoft)
                        }
                        .padding(.horizontal, NoopSpace.cardPadding)
                        .padding(.vertical, NoopSpace.xs)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5).padding(.leading, NoopSpace.cardPadding)
                        }
                    }
                    .buttonStyle(NoopPlainHitStyle())
                    .transition(.opacity)
                }
                Button {
                    noopWithAnimation(NoopMotion.reveal) { showMore.toggle() }
                } label: {
                    HStack {
                        Text((showMore ? String(localized: "Fewer nutrients") : String(localized: "More nutrients")).noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .bold))
                            .rotationEffect(.degrees(showMore ? 180 : 0))
                    }
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .padding(.horizontal, NoopSpace.cardPadding)
                    .frame(height: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopPlainHitStyle())
                // A food made by hand can carry everything its label lists: fats, minerals, vitamins.
                if showMore, picked == nil {
                    Button {
                        noopWithAnimation(NoopMotion.reveal) { showAll.toggle() }
                    } label: {
                        HStack {
                            Text((showAll ? String(localized: "Hide vitamins and minerals") : String(localized: "Vitamins, minerals and more")).noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            Spacer()
                            Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
                                .rotationEffect(.degrees(showAll ? 180 : 0))
                        }
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .padding(.horizontal, NoopSpace.cardPadding)
                        .frame(height: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NoopPlainHitStyle())
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .modifier(NoopFoodCardSurface(tint: foodTint, on: true))
        }
    }

    private var credit: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xxs) {
            Text("Check it against the label.")
            if let estimate = keptEstimate {
                Text("Vitamins and minerals the label leaves out are estimated from \(estimate.from).")
            }
        }
        .font(NoopHTMLFont.sans(NoopType.caption))
        .foregroundStyle(NoopQuietInk())
    }

    private static func extra(_ group: Nutrient.Group) -> [Nutrient] {
        Nutrient.allCases.filter { $0.group == group && !main.contains($0) && !more.contains($0) }
    }

    private func isBlank(_ n: Nutrient) -> Bool { (fields[n] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }

    /// Blank rows fold away once the food has any main number: a new, empty food still shows every slot.
    private var foldsBlanks: Bool { !showEmpty && Self.main.contains { !isBlank($0) } }

    /// Energy always shows (its blank still reads the estimate); a row being typed in never folds away.
    private func shows(_ n: Nutrient) -> Bool {
        !foldsBlanks || n == .energy || !isBlank(n) || focused == .nutrient(n)
    }

    private var hiddenBlanks: [Nutrient] {
        var rows = Self.main
        if showMore { rows += Self.more }
        if showAll { rows += [Nutrient.Group.fats, .minerals, .vitamins, .other].flatMap(Self.extra) }
        return rows.filter { !shows($0) }
    }

    /// "Not on the label: sugar, sodium" — three names at most, then a count.
    private static func notOnLabel(_ rows: [Nutrient]) -> String {
        let names = rows.prefix(3).map { NoopNutritionFactsSheet.label($0).lowercased() }
        let list = rows.count > 3
            ? names.joined(separator: ", ") + String(localized: " and \(rows.count - 3) more")
            : names.formatted(.list(type: .and))
        return String(localized: "Not on the label: \(list)")
    }

    /// This food's amount of `n` over today's target for it, when there is a target and an amount.
    private func dayShare(_ n: Nutrient) -> Double? {
        guard let target = dayTargets?.target(n), target > 0, let v = eaten[n], v > 0 else { return nil }
        return v / target
    }

    /// The bar's colour: a macro's own, green for fibre, amber when one food takes a third of a limit.
    private func shareTone(_ n: Nutrient, _ share: Double) -> Color {
        if NutritionTargets.limits.contains(n) { return share > 0.33 ? NoopHTMLColor.warm : NoopHTMLColor.copy }
        if Nutrient.macros.contains(n) { return NoopMacroTone.color(n) }
        if n == .fiber { return NoopHTMLColor.green }
        return NoopHTMLColor.aqua
    }

    private func nutrientRow(_ n: Nutrient) -> some View {
        HStack(spacing: NoopSpace.s) {
            if Nutrient.macros.contains(n) {
                Circle().fill(NoopMacroTone.color(n)).frame(width: 8, height: 8)
            }
            let share = dayShare(n)
            VStack(alignment: .leading, spacing: 1) {
                Text(NoopNutritionFactsSheet.label(n).noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.subhead))
                    .foregroundStyle(NoopHTMLColor.ink)
                    // Long names ("Monounsaturated fat") take the room the number does not need, and never break mid-word.
                    .lineLimit(1).minimumScaleFactor(0.8)
                if let share {
                    Text(String(localized: "\(Int((share * 100).rounded()))% of today"))
                        .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit()
                        .foregroundStyle(shareTone(n, share).opacity(0.9))
                        .contentTransition(.numericText(value: share))
                        .transition(.opacity)
                }
            }
            .layoutPriority(1)
            if keptEstimate?.nutrients.contains(n) == true {
                Text("est.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .accessibilityLabel("estimated")
            }
            Spacer(minLength: NoopSpace.s)
            TextField("", text: Binding(get: { fields[n] ?? "" }, set: { fields[n] = $0 }),
                      prompt: Text(n == .energy && kcalIsEstimate ? "\(Int((perServing.energyFromMacros).rounded()))" : "–")
                        .foregroundStyle(NoopQuietInk()))
                .focused($focused, equals: .nutrient(n))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .monospacedDigit()
                // Sized to its number, so the unit sits right beside it: "529 kcal", "19.3 g".
                .fixedSize()
                .accessibilityLabel("\(NoopNutritionFactsSheet.label(n)) in \(NoopMacroTone.unit(n))")
            Text(NoopMacroTone.unit(n))
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .padding(.leading, -NoopSpace.s + 4)
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .frame(minHeight: 50)
        // What this food is of today's target, as a soft bar filling the row from the left.
        .background(alignment: .leading) {
            if let share = dayShare(n) {
                GeometryReader { geo in
                    LinearGradient(colors: [shareTone(n, share).opacity(0.20), shareTone(n, share).opacity(0.06)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width * min(1, share))
                        .animation(.spring(duration: 0.45, bounce: 0.12), value: share)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = .nutrient(n) }
        .id(n)
        .overlay(alignment: .bottom) {
            Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5).padding(.leading, NoopSpace.cardPadding)
        }
    }

    // MARK: Time and library

    /// Anything eaten in the last month, up to an hour ahead (yesterday's meal could not be logged).
    private static var whenRange: ClosedRange<Date> {
        Date().addingTimeInterval(-30 * 86_400)...Date().addingTimeInterval(3600)
    }

    /// The day the chosen time belongs to (`NoopCycleDay`), so a meal set to yesterday files under yesterday.
    private var atDay: String { NoopCycleDay.day(for: at) }
    /// "Add to today", or the day the chosen time files under.
    private var addTitle: String {
        guard atDay != NoopCycleDay.day(), let date = NoopCycleDay.date(atDay) else { return "Add to today" }
        return String(localized: "Add to \(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))")
    }

    /// One of the 3D pictures for a food made here: it shows wherever the food's name is typed or listed.
    private var pictureRow: some View {
        let shown = foodPicture ?? NoopFoodEmoji.icon(name)
        return Button { pickingPicture = true } label: {
            HStack(spacing: NoopSpace.s) {
                ZStack {
                    RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                    if let shown {
                        Image(shown).resizable().interpolation(.high).scaledToFit().padding(5)
                    } else {
                        Image(systemName: "fork.knife")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(NoopQuietInk())
                    }
                }
                .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text((foodPicture == nil ? String(localized: "Choose a picture") : String(localized: "Picture chosen")).noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.subhead))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("Shows each time you type its name".noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NoopQuietInk())
                    .frame(width: 40, height: 40)
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .padding(.vertical, 10)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopPlainHitStyle())
        .sheet(isPresented: $pickingPicture) {
            NoopFoodPicturePicker(current: foodPicture) { picked in
                noopWithAnimation(NoopMotion.reveal) { foodPicture = picked }
            }
            .noopSheet()
        }
    }

    /// A photo for a food made here, so it is easy to spot in My foods later.
    private var photoRow: some View {
        HStack(spacing: NoopSpace.s) {
            ZStack {
                RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                if let foodPhoto {
                    Image(uiImage: foodPhoto)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(NoopQuietInk())
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text((foodPhoto == nil ? String(localized: "Add a photo") : String(localized: "Photo added")).noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.subhead))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text("So you know it at a glance".noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
            }
            Spacer(minLength: 0)
            if foodPhoto != nil {
                Button { noopWithAnimation(NoopMotion.reveal) { foodPhoto = nil } } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(NoopQuietInk())
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(NoopPlainHitStyle())
                .accessibilityLabel("Remove photo")
            } else {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { takingPhoto = true } label: {
                        Image(systemName: "camera").font(.system(size: 16, weight: .semibold)).foregroundStyle(NoopHTMLColor.blueLight)
                            .frame(width: 40, height: 40)
                    }
                    .buttonStyle(NoopPlainHitStyle())
                    .accessibilityLabel("Take a photo")
                }
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Image(systemName: "photo.on.rectangle").font(.system(size: 16, weight: .semibold)).foregroundStyle(NoopHTMLColor.blueLight)
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel("Choose a photo")
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.vertical, 10)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    noopWithAnimation(NoopMotion.reveal) { foodPhoto = image }
                }
                photoItem = nil
            }
        }
        .fullScreenCover(isPresented: $takingPhoto) {
            NoopCameraPicker { image in
                takingPhoto = false
                if let image { noopWithAnimation(NoopMotion.reveal) { foodPhoto = image } }
            }
            .ignoresSafeArea()
        }
    }

    // MARK: Actions

    /// Eight weeks of food, ranked for now. One read, when the sheet opens.
    private func loadRoutine() async {
        suggestions = await repo.foodSuggestions(day: day, at: at)
    }

    private func load() async {
        if day != NoopCycleDay.day(), let start = NoopCycleDay.date(day) { at = start.addingTimeInterval(12 * 3600) }
        // A recipe is never one of its own (or another recipe's) ingredients here.
        dayTargets = NutritionNow.targets(repo: repo, profile: profile, day: day, goals: NutritionGoals.load()).targets
        recents = await repo.foodLibrary().filter { !isPicking || $0.source != Recipe.source }
        await loadRoutine()
        if customOnly { showMore = true; showAll = true }
        #if DEBUG
        // `--noop-food-name coca cola` starts the search on those words.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--noop-food-name"), args.indices.contains(i + 1) { name = args[i + 1] }
        // `--noop-food-pick` opens the first of my foods, as if it had been tapped (the found-food screen).
        if args.contains("--noop-food-pick"), let first = recents.first { pick(FoodCandidate(first)) }
        // `--noop-food-label /path/to/label.png` reads that picture as if it had been scanned.
        if let i = args.firstIndex(of: "--noop-food-label"), args.indices.contains(i + 1),
           let image = UIImage(contentsOfFile: args[i + 1])?.cgImage {
            applyLabel(await NoopLabelText.rows(in: image))
        }
        // `--noop-food-sample` fills in a sample food, to preview the filled sheet and its save.
        if CommandLine.arguments.contains("--noop-food-sample") {
            name = args.contains("--noop-food-long") ? "Grandma's slow-cooked lamb and aubergine moussaka with béchamel, extra feta and a side of horta" : "Chicken gyro"
            fields = [.energy: "529", .protein: "19.3", .carbs: "59.6", .fat: "23.3", .fiber: "4.1", .sodium: "905"]
            showMore = true
            return
        }
        #endif
        // After the sheet has landed: focus asked for during the presentation stays with the sheet below.
        try? await Task.sleep(for: .milliseconds(450))
        // A scan brings its own food: nothing to type, so no keyboard.
        if startingScan == nil, picked == nil { focused = .name }
    }

    /// Nutrients into the editable fields: energy whole, the rest as `fieldText`.
    private static func fields(_ n: Nutrients) -> [Nutrient: String] {
        Dictionary(uniqueKeysWithValues: n.values.map { ($0.key, $0.key == .energy ? String(Int($0.value.rounded())) : fieldText($0.value)) })
    }

    /// Energy and anything over 100 read as whole numbers; small amounts keep one decimal.
    private static func fieldText(_ v: Double) -> String {
        v >= 100 ? String(Int(v.rounded())) : v.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }

    private func pick(_ food: FoodCandidate) {
        NoopHaptics.play(.tick)
        searchTask?.cancel()
        searching = false
        // "2 eggs": two of the food's own unit, when it has one.
        let count = Self.leadingCount(name)
        noopWithAnimation(NoopMotion.reveal) {
            picked = food
            name = food.name
            results = []
            servings = food.servings.count > 1 ? (count ?? 1) : 1
            choose(serving: food.usualServing, of: food)
            showMore = Self.more.contains { food.nutrients[$0] != nil }
        }
        focused = nil
        if FoodTrust.of(source: food.source) == .label { fillMissing(food) }
    }

    /// The nutrients a scanned product's label leaves out, from the closest built-in food (`NutrientFill`), into
    /// the fields that are still empty. Fields typed meanwhile stay as typed.
    private func fillMissing(_ food: FoodCandidate) {
        Task {
            let filled = NutrientFill.filled(food, foods: await FoodDatabase.shared.all())
            guard let estimate = filled.estimate, picked?.id == food.id else { return }
            picked = filled
            let per = filled.nutrients.scaled(by: Self.factor(filled, serving: servingIndex))
            for n in estimate.nutrients where (fields[n] ?? "").isEmpty {
                if let v = per[n] { fields[n] = Self.fieldText(v) }
            }
        }
    }

    /// The filled nutrients whose fields still hold the filled value: an estimate the wearer overwrote is theirs.
    private var keptEstimate: NutrientEstimate? {
        guard let food = picked, let estimate = food.estimate else { return nil }
        let per = food.nutrients.scaled(by: Self.factor(food, serving: servingIndex))
        let kept = estimate.nutrients.filter { n in per[n].map(Self.fieldText) == fields[n] }
        return kept.isEmpty ? nil : NutrientEstimate(from: estimate.from, nutrients: kept)
    }

    /// The amount typed in the panel: in one of the food's servings, that serving and its count; in a weight or a
    /// volume, the reference serving and how many of it.
    private func applyAmount(reference: Double, unit: NoopAmountUnit) {
        if unit.isServing, let picked, let i = picked.servings.firstIndex(where: { $0.label == unit.label }) {
            choose(serving: i, of: picked)
            servings = reference / max(unit.perUnit, 0.000001)
            amountUnit = nil
        } else {
            if let picked, servingIndex != 0 { choose(serving: 0, of: picked) }
            servings = reference
            amountUnit = unit.isServing ? nil : unit
        }
    }

    private var amountPanel: some View {
        NoopAmountPanel(title: String(localized: "How much"), units: amountUnits, start: servings * referencePerChosen,
                        startUnit: amountUnit ?? amountUnits.first { $0.isServing && $0.label == chosenServing?.label }
                            ?? (byWeight.map { w in amountUnits.first { $0.label == w.unit } } ?? nil)) { ref, unit in
            noopWithAnimation(NoopMotion.quick) { applyAmount(reference: ref, unit: unit) }
        }
        .noopSheet([.height(NoopAmountPanel.height)])
    }

    /// One serving of the picked food, in the "In one serving" fields.
    private func choose(serving index: Int, of food: FoodCandidate) {
        servingIndex = index
        let per = food.nutrients.scaled(by: Self.factor(food, serving: index))
        fields = Self.fields(per)
    }

    private func save() {
        guard canSave else { return }
        saving = true
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let start = Int(at.timeIntervalSince1970)
        Task {
            if customOnly {
                let id = "food-" + UUID().uuidString
                await repo.saveFoodItem(FoodItemRow(id: id, deviceId: LogBook.deviceId, name: trimmed, barcode: unknownBarcode,
                                                    source: labelServing == nil ? "custom" : "label",
                                                    servings: [labelServing ?? FoodServing(label: "1 serving")],
                                                    nutrients: perServing, createdAt: start))
                if let foodPhoto { NoopFoodPhotos.save(foodPhoto, for: id) }
                if let foodPicture { NoopFoodPictures.set(foodPicture, id: id, name: trimmed) }
                NoopHaptics.play(.save)
                onDone(nil)
                dismiss()
                return
            }
            if let pickIngredient {
                // A barcode no database knew keeps its label here too, so the next scan finds it.
                if picked == nil, let code = unknownBarcode {
                    await repo.saveFoodItem(FoodItemRow(id: "food-" + UUID().uuidString, deviceId: LogBook.deviceId, name: trimmed,
                                                        barcode: code, source: labelServing == nil ? "custom" : "label",
                                                        servings: [labelServing ?? FoodServing(label: "1 serving")],
                                                        nutrients: perServing, createdAt: start))
                }
                let serving = chosenServing ?? labelServing
                pickIngredient(FoodDraft(name: trimmed, brand: picked?.brand, serving: serving?.label ?? "1 serving",
                                         servings: servings, grams: serving?.grams.map { $0 * servings }, nutrients: eaten,
                                         source: picked.map { $0.id.hasPrefix("food-") ? "library" : $0.source }
                                             ?? (labelServing == nil ? "custom" : "label"),
                                         barcode: picked?.barcode ?? unknownBarcode, foodId: picked?.id, estimate: keptEstimate,
                                         makeup: picked?.makeup))
                NoopHaptics.play(.add)
                dismiss()
                return
            }
        }
    }

}

/// The three macros as one bar, each part as wide as its share of the energy. Grows into place.
struct NoopMacroBar: View {
    let nutrients: Nutrients

    private var parts: [(Nutrient, Double)] {
        let kcal: [(Nutrient, Double)] = [(.protein, (nutrients[.protein] ?? 0) * 4), (.carbs, (nutrients[.carbs] ?? 0) * 4),
                                          (.fat, (nutrients[.fat] ?? 0) * 9)]
        return kcal.filter { $0.1 > 0 }
    }

    var body: some View {
        GeometryReader { geo in
            let total = parts.reduce(0) { $0 + $1.1 }
            let gap: CGFloat = parts.count > 1 ? 3 : 0
            let usable = max(0, geo.size.width - gap * CGFloat(max(0, parts.count - 1)))
            HStack(spacing: gap) {
                if total <= 0 {
                    Capsule().fill(Color.white.opacity(0.07))
                } else {
                    ForEach(parts, id: \.0) { n, v in
                        Capsule().fill(NoopMacroTone.color(n))
                            .frame(width: max(4, usable * v / total))
                    }
                }
            }
            .noopAnimation(NoopMotion.glide, value: parts.map(\.1))
        }
        .accessibilityHidden(true)
    }
}

private struct NoopFoodFieldStyle: ViewModifier {
    /// The food's colour: the field wears the same surface as the cards around it.
    var tint: Color? = nil

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, NoopSpace.s)
            .frame(minHeight: 52)
            .background(tint == nil ? AnyShapeStyle(NoopThemeFill()) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                .strokeBorder(NoopHTMLColor.border, lineWidth: tint == nil ? 0.5 : 0))
            .modifier(NoopFoodCardSurface(tint: tint, on: true, radius: NoopRadius.button))
    }
}


// MARK: - Found food: what it does to your day (10 Nov 2026)

extension NoopFoodSheet {
    var foundBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                foundCard.noopSheetEntrance(0)
                // The total sits under the food it belongs to, not at the foot of an empty sheet (11 Nov 2026).
                foundTotals.noopSheetEntrance(1)
                if showingDetails {
                    VStack(alignment: .leading, spacing: NoopSpace.m) {
                        nutrientSection
                        if picked?.source == "off" { credit }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.xs)
            .padding(.bottom, NoopSpace.l)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { foundFooter }
        .keyboardDoneToolbar($focused)
        // A found food needs no typing: the keyboard goes, so the footer sits at the bottom.
        .onAppear {
            focused = nil
            // Biscuit's own field, underneath, may still hold the keyboard.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    /// The plain found-food card: what it is, how much, and the two ways out.
    private var foundCard: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: NoopSpace.s) {
                NoopPackPicture(url: picked?.imageURL, localID: picked?.id, fallbackSymbol: picked?.source == "usda" || picked?.source == "bls" ? "leaf.fill" : "fork.knife",
                                name: name)
                VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                    HStack(spacing: 6) {
                        Text(name)
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                        // The seal is for published tables only; a label is the maker's word, not a measurement.
                        if let source = picked?.source, FoodTrust.of(source: source) == .verified {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(NoopHTMLColor.blueLight)
                                .accessibilityLabel("Verified")
                        }
                    }
                    Text([picked?.brand, "\(Int(kcal.rounded()).formatted()) kcal",
                          picked.flatMap { FoodTrust.of(source: $0.source).title }].compactMap { $0 }.joined(separator: " · "))
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: kcal))
                    Button { showingAmount = true } label: {
                        HStack {
                            Text(servingsText)
                                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                                .monospacedDigit()
                                .contentTransition(.numericText(value: servings))
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                        }
                        .padding(.horizontal, NoopSpace.s)
                        .frame(height: NoopControlSize.medium.height)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).strokeBorder(NoopHTMLColor.borderStrong, lineWidth: 0.5))
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .padding(.top, NoopSpace.xxs)
                    .accessibilityLabel("How much")
                    .accessibilityValue(servingsText)
                    .popover(isPresented: $showingAmount, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                        amountSection
                            .padding(NoopSpace.m)
                            .frame(width: 320)
                            .presentationCompactAdaptation(.popover)
                            .presentationBackground { NoopThemeFill(part: .raised).color(NoopHeroFamily.current.recipe) }
                            .preferredColorScheme(.dark)
                    }
                }
            }
            .padding(NoopSpace.cardPadding)
            Rectangle().fill(NoopHTMLColor.border).frame(height: 1)
            HStack(spacing: 0) {
                footerLink("Change food", symbol: "arrow.uturn.left") {
                    noopWithAnimation(NoopMotion.reveal) {
                        picked = nil
                        name = ""
                        fields = [:]
                        servings = 1
                        showingDetails = false
                    }
                    focused = .name
                }
                Rectangle().fill(NoopHTMLColor.border).frame(width: 1, height: NoopSpace.xl)
                footerLink(showingDetails ? "Hide details" : "Details", symbol: "list.bullet.rectangle") {
                    noopWithAnimation(NoopMotion.reveal) { showingDetails.toggle() }
                }
            }
        }
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .noopAnimation(NoopMotion.quick, value: servings)
    }

    /// The total with its macros, and when it was eaten.
    private var foundTotals: some View {
        VStack(spacing: 0) {
            HStack(spacing: NoopSpace.s) {
                Text("\(Int(kcal.rounded()).formatted()) kcal")
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .contentTransition(.numericText(value: kcal))
                Spacer(minLength: 0)
                ForEach(Nutrient.macros, id: \.self) { n in
                    HStack(spacing: NoopSpace.xxs + 1) {
                        Circle().fill(NoopMacroTone.color(n)).frame(width: 7, height: 7)
                        Text("\(NoopFoodMacroUse.grams(eaten[n] ?? 0)) g")
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.inkSoft)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(NoopMacroTone.name(n)) \(NoopFoodMacroUse.grams(eaten[n] ?? 0)) g")
                }
            }
            .monospacedDigit()
            .padding(.horizontal, NoopSpace.cardPadding)
            .frame(minHeight: 50)
            Rectangle().fill(NoopHTMLColor.border).frame(height: 1).padding(.horizontal, NoopSpace.cardPadding)
            HStack(spacing: NoopSpace.xs) {
                Image(systemName: "clock").font(.system(size: 15, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                Text("When".noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                Spacer(minLength: 0)
                DatePicker("", selection: $at, in: Self.whenRange, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .tint(NoopHTMLColor.aqua)
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .frame(minHeight: 50)
        }
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .noopAnimation(NoopMotion.quick, value: servings)
    }

    /// Always on screen: the total, when, and Add.
    private var foundFooter: some View {
        VStack(spacing: NoopSpace.s) {
            NoopActionButton(title: isPicking ? "Add to recipe" : addTitle, systemImage: "plus", enabled: canSave && !poured) { pour() }
                .noopPageAccent(NoopAccent.aqua)
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.top, NoopSpace.xs)
        .padding(.bottom, NoopSpace.s)
        .background(NoopHTMLColor.canvas.opacity(0.94).ignoresSafeArea(edges: .bottom))
    }

    private func footerLink(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title.noopLocalized, systemImage: symbol)
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(NoopPlainHitStyle())
    }

    /// The new part pours into the day's ring and lights, then the food is added.
    private func pour() {
        NoopHaptics.play(.save)
        noopWithAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { poured = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { save() }
    }
}
