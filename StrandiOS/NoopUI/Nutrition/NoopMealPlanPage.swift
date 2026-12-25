import StrandAnalytics
import SwiftUI
import WhoopStore

// MARK: - What to eat today (24 Dec 2026)
//
// The page answers "what do I eat today to hit my targets?": where the day lands with these meals, the meals
// themselves with their one action, then the list to buy. Opened from its card on Nutrition.

/// Words the card and the page share.
enum NoopMealText {
    static func name(_ slot: MealSlot) -> String {
        switch slot {
        case .breakfast: String(localized: "Breakfast")
        case .lunch: String(localized: "Lunch")
        case .dinner: String(localized: "Dinner")
        case .snack: String(localized: "Snack")
        }
    }

    static func servings(_ n: Double) -> String {
        n == 1 ? String(localized: "1 serving") : String(localized: "\(n.formatted(.number.precision(.fractionLength(0...2)))) servings")
    }

    static func grams(_ g: Double) -> String { String(localized: "\(g < 10 ? g.formatted(.number.precision(.fractionLength(0...1))) : Int(g.rounded()).formatted()) g") }

    /// "520 kcal · 44 g protein · 25 min"
    static func facts(_ dish: NoopMealDish, servings: Double) -> String {
        let m = MealMacros(dish.dish.nutrients)
        var parts = [String(localized: "\(Int((m.kcal * servings).rounded()).formatted()) kcal"),
                     String(localized: "\(Int((m.protein * servings).rounded())) g protein")]
        if let minutes = dish.recipe?.minutes { parts.append(String(localized: "\(minutes) min")) }
        return parts.joined(separator: " · ")
    }

    /// Foods of a recipe whose packets can hold something the wearer leaves out.
    static func labels(_ dish: NoopMealDish, diet: MealDiet) -> String? {
        let foods = (dish.recipe?.readLabel ?? []).filter { !$0.mayHold.isDisjoint(with: diet.marks) }
        return foods.isEmpty ? nil : String(localized: "Read the label: \(foods.map(\.name.noopLocalized).joined(separator: ", "))")
    }
}

// MARK: The card on Nutrition

struct NoopMealPlanSlot: View {
    /// Changes when the page's food or goals do.
    let stamp: Int
    let open: () -> Void
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @Environment(\.noopVisits) private var visits
    @State private var model = NoopMealPlan()

    var body: some View {
        Button(action: open) {
            NoopIntakeCard(tint: NoopIntakeTone.food) {
                NoopIntakeHeader(symbol: "menucard.fill", tint: NoopIntakeTone.food, title: "Meal plan", detail: detail)
                switch model.phase {
                // Holds the line's place until the first read.
                case .loading: NoopIntakeNote(text: " ")
                case .noTargets: NoopIntakeNote(text: String(localized: "Set your targets and Aura picks meals that meet them."))
                case .noDiet: NoopIntakeNote(text: String(localized: "Say what you leave out and Aura picks today's meals."))
                case .ready:
                    if let meal = model.upcoming.first, let dish = model.all[meal.dish] {
                        HStack(spacing: NoopSpace.s) {
                            NoopFoodGroupTile(name: dish.pictureName, size: 44)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(dish.name).noopCardFont(.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                                    .lineLimit(2).multilineTextAlignment(.leading)
                                Text(NoopMealText.facts(dish, servings: meal.servings)).noopCardFont(.sans(NoopType.caption))
                                    .foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                            }
                        }
                    } else {
                        NoopIntakeNote(text: model.hasDishes ? String(localized: "No more meals to plan today.")
                                       : String(localized: "No recipe fits what you leave out."))
                    }
                }
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
        .noopFrontTask(id: "\(repo.days.count)-\(NoopCycleDay.day())-\(visits)-\(stamp)") { await model.load(repo: repo, profile: profile) }
    }

    private var detail: String? { model.phase == .ready ? model.upcoming.first.map { NoopMealText.name($0.slot) } : nil }
}

// MARK: The page

struct NoopMealPlanPage: View {
    var navigation: NoopNavigation
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @Environment(\.noopVisits) private var visits
    @State private var model = NoopMealPlan()
    @State private var choosing = false
    @State private var settingTargets = false
    @State private var reading: Reading?

    private struct Reading: Identifiable { let slot: MealSlot; var id: MealSlot { slot } }

    var body: some View {
        NoopScreen(topInset: 58) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Act2BackBar(label: "Meal plan") { navigation.back(or: .nutrition) }
                    if model.phase == .ready {
                        NoopIconButton(systemImage: "slider.horizontal.3", size: .small, label: "What you leave out") { choosing = true }
                    }
                }
                .padding(.bottom, 18)
                switch model.phase {
                case .loading: EmptyView()
                case .noTargets:
                    start(symbol: "target", title: "Your targets come first",
                          text: "Aura plans your meals to meet your calories and protein. Say what you are aiming for, and they are worked out for you.",
                          button: "Set your targets") { settingTargets = true }
                case .noDiet:
                    start(symbol: "menucard.fill", title: "What do you eat?",
                          text: "Say what you leave out, and Aura picks today's meals from its own recipes and yours. Nothing is logged until you say you ate it.",
                          button: "Choose") { choosing = true }
                case .ready: day.noopThemeCards(theme, .move, neon: .food).environment(\.noopOutlineFigures, true)
                }
            }
            .noopGlowPage(theme, .move)
        }
        .noopFrontTask(id: "\(repo.days.count)-\(NoopCycleDay.day())-\(visits)") { await load() }
        .onReceive(NotificationCenter.default.publisher(for: FoodLog.didChange)) { _ in Task { await load() } }
        .sheet(isPresented: $settingTargets, onDismiss: { Task { await load() } }) {
            NoopNutritionGoalsSheet(targets: model.targets, weightKg: profile.weightKg)
                .environment(repo).environment(profile).noopSheet()
        }
        .sheet(isPresented: $choosing) {
            NoopMealDietSheet(diet: model.diet, own: model.own) { diet in
                Task { await model.save(diet, repo: repo, profile: profile) }
            }
            .noopSheet()
        }
        .sheet(item: $reading) { reading in
            if let meal = model.plan[reading.slot], let dish = model.all[meal.dish] {
                NoopMealSheet(meal: meal, dish: dish, diet: model.diet).noopSheet()
            }
        }
    }

    private func load() async { await model.load(repo: repo, profile: profile) }

    /// One step to take before there can be a plan.
    private func start(symbol: String, title: String, text: String, button: String, action: @escaping () -> Void) -> some View {
        NoopIntakeCard(tint: NoopIntakeTone.food) {
            NoopIntakeHeader(symbol: symbol, tint: NoopIntakeTone.food, title: title, chevron: false)
            NoopIntakeNote(text: text.noopLocalized)
            NoopActionButton(title: button, size: .medium, action: action).padding(.top, NoopSpace.xxs)
        }
        .noopThemeCards(theme, .move, neon: .food)
    }

    // MARK: The day

    private var day: some View {
        VStack(alignment: .leading, spacing: NoopSpace.cardGap) {
            summary
            ForEach(model.plan.meals) { meal in
                if let dish = model.all[meal.dish] { card(meal, dish) }
            }
            if !model.shopping.isEmpty { list }
            NoopIntakeNote(text: String(localized: "With an allergy, read the label of everything you buy. Aura goes by the usual ingredients and cannot see the packet."))
                .padding(.horizontal, NoopSpace.xs)
                .padding(.top, NoopSpace.xs)
        }
    }

    private var summary: some View {
        let total = model.total, target = model.need.target
        return NoopIntakeCard(tint: NoopIntakeTone.food) {
            NoopSectionLabel(model.upcoming.isEmpty ? "Eaten today" : "Today with these meals")
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Int(total.kcal.rounded()).formatted())
                    .noopCardFont(.outfit200(NoopType.title1)).tracking(-1).monospacedDigit()
                    .foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                    .contentTransition(.numericText(value: total.kcal))
                    .noopGlowFigure(Int(total.kcal.rounded()).formatted(), pitch: 5)
                Text("of \(Int(target.kcal.rounded()).formatted()) kcal").noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            }
            HStack(spacing: NoopSpace.s) {
                macro(.protein, total.protein, target.protein)
                macro(.carbs, total.carbs, target.carbs)
                macro(.fat, total.fat, target.fat)
            }
            if let line { NoopIntakeNote(text: line) }
            if !model.hasDishes {
                NoopActionButton(title: "What you leave out", variant: .secondary, size: .medium) { choosing = true }
            } else if !model.misses.isEmpty, !model.need.slots.isEmpty {
                NoopActionButton(title: "Fit the rest of the day", systemImage: "arrow.triangle.2.circlepath", variant: .secondary, size: .medium,
                                 enabled: !model.busy) {
                    NoopHaptics.play(.tick)
                    Task { await model.refit(repo: repo) }
                }
            }
        }
    }

    /// What the plan does not reach, plainly; or why there is nothing to plan. Nil when the day meets its targets.
    private var line: String? {
        guard model.hasDishes else { return String(localized: "No recipe fits what you leave out.") }
        let left = model.need.target.kcal - model.need.eaten.kcal
        if model.upcoming.isEmpty {
            if left < 80 { return String(localized: "You are at your calories for today, so there is nothing left to plan.") }
            return model.need.slots.isEmpty ? String(localized: "No more meals to plan today.")
                : String(localized: "No recipe fits what is left of today.")
        }
        let misses = model.misses
        var parts: [String] = []
        if let kcal = misses.kcal {
            let n = Int(abs(kcal).rounded()).formatted()
            parts.append(kcal < 0 ? String(localized: "\(n) kcal under your target") : String(localized: "\(n) kcal over your target"))
        }
        if let g = misses.protein { parts.append(String(localized: "\(Int(g.rounded(.up))) g of protein short")) }
        if let g = misses.carbs { parts.append(String(localized: "\(Int(g.rounded())) g of carbs over your limit")) }
        guard !parts.isEmpty else { return nil }
        return String(localized: "This lands \(parts.formatted(.list(type: .and))).")
    }

    private func macro(_ n: Nutrient, _ value: Double, _ goal: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(Int(value.rounded()))").noopCardFont(.outfit(NoopType.body, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .contentTransition(.numericText(value: value))
                    .noopGlowFigure("\(Int(value.rounded()))", pitch: 2.7)
                Text("/\(Int(goal.rounded())) g").noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
            }
            .monospacedDigit()
            if theme.outlines { NoopOutlineBar(fill: value / max(1, goal), color: NoopMacroTone.color(n)) } else {
                Capsule().fill(Color.white.opacity(0.07)).frame(height: 5)
                    .overlay(alignment: .leading) {
                        Capsule().fill(NoopMacroTone.color(n)).scaleEffect(x: min(1, value / max(1, goal)), anchor: .leading)
                    }
                    .clipShape(Capsule())
                    .noopInGlow { NoopGlowDotLine(fill: value / max(1, goal), color: NoopMacroTone.color(n)) }
            }
            Text(NoopMacroTone.name(n).noopLocalized).noopCardFont(.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: A meal

    @ViewBuilder private func card(_ meal: MealDay.Meal, _ dish: NoopMealDish) -> some View {
        let ahead = model.upcoming.contains { $0.slot == meal.slot }
        if model.eaten(meal) {
            quiet(meal, dish) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 20, weight: .medium)).foregroundStyle(NoopIntakeTone.food)
                    .frame(width: 44, height: 44)
                    .accessibilityLabel("Eaten")
            }
        } else if ahead {
            NoopIntakeCard(tint: NoopIntakeTone.food) {
                HStack {
                    NoopSectionLabel(NoopMealText.name(meal.slot))
                    if meal.leftover {
                        Text("From yesterday").noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    }
                    Spacer(minLength: 0)
                    NoopIconButton(systemImage: meal.locked ? "lock.fill" : "lock.open", size: .small, label: "Keep this meal") {
                        NoopHaptics.play(.tick)
                        Task { await model.toggleLock(meal.slot, repo: repo) }
                    }
                    .accessibilityAddTraits(meal.locked ? .isSelected : [])
                }
                about(meal, dish)
                if let labels = NoopMealText.labels(dish, diet: model.diet) {
                    Label(labels, systemImage: "exclamationmark.circle").noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.inkSoft).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: NoopSpace.xs) {
                    stepper(meal)
                    Spacer(minLength: 0)
                    if !meal.locked {
                        NoopCapsuleAction(title: "Swap meal", tint: NoopHTMLColor.inkSoft) {
                            NoopHaptics.play(.tick)
                            Task { await model.swap(meal.slot, repo: repo) }
                        }
                        .disabled(model.busy)
                    }
                }
                if let rest = MealPlanner.leftover(makes: dish.dish.makes, servings: meal.servings), !meal.leftover {
                    NoopToggleRow(title: "Cook tomorrow's lunch too", subtitle: String(localized: "Puts aside \(NoopMealText.servings(rest))"),
                                  isOn: Binding(get: { meal.rest != nil }, set: { on in Task { await model.keepRest(meal.slot, on: on, repo: repo) } }))
                }
                NoopActionButton(title: "Ate it", systemImage: "checkmark", size: .medium, enabled: !model.busy) { ate(meal) }
            }
        } else {
            // Its time has gone by. It can still be logged; nothing is said about it.
            quiet(meal, dish) { NoopCapsuleAction(title: "Ate it", tint: NoopIntakeTone.food) { ate(meal) }.disabled(model.busy) }
        }
    }

    private func ate(_ meal: MealDay.Meal) {
        NoopHaptics.play(.save)
        Task { await model.ate(meal.slot, repo: repo, profile: profile) }
    }

    /// The dish; a tap opens its amounts and steps.
    private func about(_ meal: MealDay.Meal, _ dish: NoopMealDish) -> some View {
        Button { reading = Reading(slot: meal.slot) } label: {
            HStack(spacing: NoopSpace.s) {
                NoopFoodGroupTile(name: dish.pictureName, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(dish.name).noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Text(NoopMealText.facts(dish, servings: meal.servings)).noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold)).foregroundStyle(NoopHTMLColor.chevronDim)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 48)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows what goes in and how to make it")
    }

    private func stepper(_ meal: MealDay.Meal) -> some View {
        HStack(spacing: NoopSpace.xxs) {
            NoopIconButton(systemImage: "minus", size: .small, label: "Less") { resize(meal, -MealPlanner.servingStep) }
                .disabled(meal.servings <= MealPlanner.servingRange.lowerBound)
                .opacity(meal.servings <= MealPlanner.servingRange.lowerBound ? 0.35 : 1)
            Text(NoopMealText.servings(meal.servings)).noopCardFont(.sans(NoopType.footnote, weight: .medium)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.8)
                .frame(minWidth: 96)
                .contentTransition(.numericText(value: meal.servings))
            NoopIconButton(systemImage: "plus", size: .small, label: "More") { resize(meal, MealPlanner.servingStep) }
                .disabled(meal.servings >= MealPlanner.servingRange.upperBound)
                .opacity(meal.servings >= MealPlanner.servingRange.upperBound ? 0.35 : 1)
        }
    }

    private func resize(_ meal: MealDay.Meal, _ step: Double) {
        NoopHaptics.play(.tick)
        Task { await model.resize(meal.slot, by: step, repo: repo) }
    }

    /// A meal eaten or gone by, on one line.
    private func quiet(_ meal: MealDay.Meal, _ dish: NoopMealDish, @ViewBuilder _ end: () -> some View) -> some View {
        HStack(spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: 3) {
                NoopSectionLabel(NoopMealText.name(meal.slot))
                Text(dish.name).noopCardFont(.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            end()
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.vertical, NoopSpace.s)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    // MARK: The shopping list

    private var list: some View {
        VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
            NoopSectionLabel("Shopping list")
            VStack(spacing: 0) {
                ForEach(model.shopping) { item in shopRow(item) }
            }
            .padding(.vertical, NoopSpace.xxs)
            .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        }
        .padding(.top, NoopSpace.sectionGap - NoopSpace.cardGap)
    }

    private func shopRow(_ item: MealShopItem) -> some View {
        let on = model.plan.ticked.contains(item.id)
        return Button {
            NoopHaptics.play(.tick)
            Task { await model.tick(item.id, repo: repo) }
        } label: {
            HStack(spacing: NoopSpace.s) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 20, weight: .medium))
                    .foregroundStyle(NoopCardInk(on ? NoopIntakeTone.food : NoopHTMLColor.muted))
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
                Text(item.name.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .medium))
                    .foregroundStyle(NoopCardInk(on ? NoopHTMLColor.faint : NoopHTMLColor.ink)).strikethrough(on, color: NoopHTMLColor.faint)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: NoopSpace.xs)
                Text(Self.amount(item)).noopCardFont(.sans(NoopType.caption)).monospacedDigit().foregroundStyle(NoopHTMLColor.copy)
                    .multilineTextAlignment(.trailing)
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopPlainHitStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// "150 g · about 3", or the wearer's own amounts where a recipe of theirs has no weight.
    static func amount(_ item: MealShopItem) -> String {
        var parts = item.grams.map { [NoopMealText.grams($0)] } ?? []
        if let n = item.pieces { parts.append(String(localized: "about \(n)")) }
        return (parts + item.amounts).joined(separator: " · ")
    }
}

// MARK: - What goes in, and how to make it

struct NoopMealSheet: View {
    let meal: MealDay.Meal
    let dish: NoopMealDish
    let diet: MealDiet
    @Environment(\.dismiss) private var dismiss

    /// What is cooked: today's servings and any put aside for tomorrow.
    private var cooked: Double { meal.servings + (meal.rest ?? 0) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                NoopIntakeNote(text: NoopMealText.facts(dish, servings: meal.servings))
                section("What goes in") {
                    ForEach(dish.shopping(servings: cooked)) { item in
                        HStack(spacing: NoopSpace.s) {
                            Text(item.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: NoopSpace.xs)
                            Text(NoopMealPlanPage.amount(item)).font(NoopHTMLFont.sans(NoopType.footnote)).monospacedDigit().foregroundStyle(NoopHTMLColor.copy)
                        }
                        .frame(minHeight: 44)
                        .accessibilityElement(children: .combine)
                    }
                }
                if meal.rest != nil { NoopIntakeNote(text: String(localized: "The amounts include tomorrow's lunch.")) }
                if let recipe = dish.recipe {
                    section("How to make it") {
                        Text(recipe.steps.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                            .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, NoopSpace.s)
                    }
                    if let labels = NoopMealText.labels(dish, diet: diet) { NoopIntakeNote(text: labels) }
                    NoopIntakeNote(text: String(localized: "Weights are for raw food. Values: USDA FoodData Central."))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: dish.name, subtitle: NoopMealText.servings(cooked)) { dismiss() } }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
    }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
            NoopSectionLabel(title)
            VStack(alignment: .leading, spacing: 0) { content() }
                .padding(.horizontal, NoopSpace.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        }
    }
}

// MARK: - What you leave out

struct NoopMealDietSheet: View {
    @State var diet: MealDiet
    let own: [NoopMealDish]
    let save: (MealDiet) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""

    static func name(_ avoid: MealAvoid) -> String {
        switch avoid {
        case .vegetarian: "Vegetarian"
        case .vegan: "Vegan"
        case .gluten: "No gluten"
        case .dairy: "No dairy"
        case .nuts: "No nuts"
        case .pork: "No pork"
        }
    }

    static func name(_ mark: MealMark) -> String {
        switch mark {
        case .meat: "Meat"
        case .pork: "Pork"
        case .fish: "Fish"
        case .shellfish: "Shellfish"
        case .egg: "Eggs"
        case .dairy: "Dairy"
        case .gluten: "Gluten"
        case .nuts: "Nuts and peanuts"
        case .soy: "Soy"
        case .sesame: "Sesame"
        case .honey: "Honey"
        }
    }

    /// A kind of food, or one food.
    enum Found: Hashable {
        case kind(MealMark)
        case food(String)
    }

    /// What the typed word names: a kind by its name or by any food of it ("milk" finds dairy), then the foods.
    static func search(_ text: String) -> [Found] {
        guard text.trimmingCharacters(in: .whitespaces).count > 1 else { return [] }
        func named(_ name: String) -> Bool { MealDiet.names(text, in: name.noopLocalized) || MealDiet.names(text, in: name) }
        let foods = MealFoods.all.filter { named($0.name) }
        let kinds = MealMark.allCases.filter { mark in named(name(mark)) || foods.contains { $0.holds.contains(mark) } }
        return kinds.map(Found.kind) + foods.map { .food($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                NoopFlowLayout(spacing: NoopSpace.xs) {
                    ForEach(MealAvoid.allCases, id: \.self) { avoid in
                        NoopChip(title: Self.name(avoid), isOn: diet.avoids.contains(avoid), size: .medium) {
                            NoopHaptics.play(.tick)
                            change { if $0.avoids.contains(avoid) { $0.avoids.removeAll { $0 == avoid } } else { $0.avoids.append(avoid) } }
                        }
                    }
                }
                named
                if !own.isEmpty { recipes }
                NoopIntakeNote(text: String(localized: "With an allergy, read the label of everything you buy. Aura goes by the usual ingredients and cannot see the packet."))
                NoopActionButton(title: "Save") {
                    NoopHaptics.play(.save)
                    save(diet)
                    dismiss()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollDismissesKeyboard(.interactively)
        .noopSheetHeader { NoopSheetHeader(title: "What you leave out", subtitle: "Leave it empty if you eat everything") { dismiss() } }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
    }

    private func change(_ edit: (inout MealDiet) -> Void) {
        let before = diet
        edit(&diet)
        diet.changed(from: before)
    }

    // MARK: Foods by name

    private var named: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel("Other foods")
            TextField("", text: $typed, prompt: Text("Eggs, fish, avocado").foregroundStyle(NoopQuietInk()))
                .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .padding(.horizontal, NoopSpace.cardPadding)
                .frame(minHeight: 52)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                .accessibilityLabel("A food to leave out")
            let found = Self.search(typed), word = typed.trimmingCharacters(in: .whitespaces)
            if !found.isEmpty {
                NoopFlowLayout(spacing: NoopSpace.xs) {
                    ForEach(found, id: \.self) { item in
                        NoopChip(title: Self.title(item), systemImage: "plus", isOn: false) { add(item) }
                    }
                }
            } else if word.count > 1 {
                // It may be another name for a food the recipes hold, so nothing is promised: the kinds are offered.
                NoopIntakeNote(text: String(localized: "Aura does not know “\(word)” and cannot tell which recipes hold it. Choose the kind of food it is. Adding the word only leaves out recipes that name it."))
                NoopFlowLayout(spacing: NoopSpace.xs) {
                    ForEach(MealMark.allCases, id: \.self) { kind in
                        NoopChip(title: Self.title(.kind(kind)), systemImage: "plus", isOn: false) { add(.kind(kind)) }
                    }
                    NoopChip(title: word, systemImage: "plus", isOn: false) {
                        NoopHaptics.play(.tick)
                        change { if !$0.words.contains(word) { $0.words.append(word) } }
                        typed = ""
                    }
                }
            }
            if !(diet.kinds.isEmpty && diet.foods.isEmpty && diet.words.isEmpty) {
                NoopFlowLayout(spacing: NoopSpace.xs) {
                    ForEach(diet.kinds, id: \.self) { kind in
                        chosen(Self.title(.kind(kind))) { $0.kinds.removeAll { $0 == kind } }
                    }
                    ForEach(diet.foods, id: \.self) { food in
                        chosen(Self.title(.food(food))) { $0.foods.removeAll { $0 == food } }
                    }
                    ForEach(diet.words, id: \.self) { word in
                        chosen(word) { $0.words.removeAll { $0 == word } }
                    }
                }
            }
        }
    }

    /// A kind says that it is all of it, so it is not taken for the one food.
    private static func title(_ item: Found) -> String {
        switch item {
        case .kind(let mark): String(localized: "\(name(mark).noopLocalized) (all)")
        case .food(let id): MealFoods.byId[id]?.name.noopLocalized ?? id
        }
    }

    private func add(_ item: Found) {
        NoopHaptics.play(.tick)
        change {
            switch item {
            case .kind(let mark): if !$0.kinds.contains(mark) { $0.kinds.append(mark) }
            case .food(let id): if !$0.foods.contains(id) { $0.foods.append(id) }
            }
        }
        typed = ""
    }

    private func chosen(_ title: String, remove: @escaping (inout MealDiet) -> Void) -> some View {
        NoopChip(title: title, systemImage: "xmark", isOn: true) {
            NoopHaptics.play(.tick)
            change(remove)
        }
        .accessibilityHint("Removes it")
    }

    // MARK: The wearer's recipes

    private var recipes: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel("Plan with your recipes")
            if !diet.isOpen {
                NoopIntakeNote(text: String(localized: "Aura cannot tell what your own recipes hold. Turn on the ones that fit what you leave out."))
            }
            LazyVStack(spacing: 0) {
                ForEach(own) { item in
                    let blocked = !allowed(item, diet: unasked(item))
                    NoopToggleRow(title: item.name, subtitle: blocked ? "Names a food you leave out" : nil,
                                  isOn: Binding(get: { allowed(item, diet: diet) }, set: { set(item, $0) }), enabled: !blocked)
                        .padding(.horizontal, NoopSpace.cardPadding)
                }
            }
            .padding(.vertical, NoopSpace.xxs)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        }
    }

    private func allowed(_ item: NoopMealDish, diet: MealDiet) -> Bool {
        !NoopMealPlan.offered([item.id: item], diet: diet).isEmpty
    }

    /// The choices with this recipe said to fit: still not allowed then, it names a food left out.
    private func unasked(_ item: NoopMealDish) -> MealDiet {
        var out = diet
        out.ownFits = [item.id]
        out.ownOff = []
        return out
    }

    private func set(_ item: NoopMealDish, _ on: Bool) {
        diet.ownFits.removeAll { $0 == item.id }
        diet.ownOff.removeAll { $0 == item.id }
        if !on { diet.ownOff.append(item.id) } else if !diet.isOpen { diet.ownFits.append(item.id) }
    }
}
