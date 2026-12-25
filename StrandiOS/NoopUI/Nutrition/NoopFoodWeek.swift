#if os(iOS)
import StrandAnalytics
import SwiftUI
import WhoopStore

// How varied and how processed the last seven days of food were (22 Dec 2026): the different plants in it, each
// counted once, and how much of its energy was ultra-processed, was not, or is not known (`FoodWeek`).

/// The wearer's own word on which plants a food holds, by the food's name. Rides backups (`BackupAuraState`).
enum NoopPlantCorrections {
    static let key = "noop.food.plants.v1"
    static var all: [String: [String]] { UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] ?? [:] }

    /// `plants` nil goes back to what the name says.
    static func set(_ plants: [String]?, for food: String) {
        var map = all
        map[FoodWeek.key(food)] = plants
        UserDefaults.standard.set(map, forKey: key)
    }
}

extension FoodWeek {
    static var language: String { AppLanguage.activeLocale.language.languageCode?.identifier ?? "en" }

    /// The food of the seven days up to `day`. A food logged before Aura kept how it was made takes it from the
    /// saved food it came from.
    @MainActor static func eaten(repo: Repository, day: String) async -> [Eaten] {
        guard let end = NoopCycleDay.date(day), let start = Calendar.current.date(byAdding: .day, value: -6, to: end) else { return [] }
        let foods = await repo.foodDays(from: Repository.localDayKey(start), to: day).values.flatMap(\.foods)
            .sorted { ($0.entry.start ?? 0, $0.food.id) < ($1.entry.start ?? 0, $1.food.id) }.map(\.food)
        let library = foods.contains { $0.makeup == nil } ? await repo.foodLibrary().filter { $0.madeOf != nil } : []
        let byId = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let byCode = Dictionary(library.compactMap { f in f.barcode.map { ($0, f) } }, uniquingKeysWith: { a, _ in a })
        let recipes = Dictionary(library.filter { $0.ingredients != nil }.map { (key($0.name), $0) }, uniquingKeysWith: { a, _ in a })
        return foods.map { f in
            let saved = f.foodId.flatMap { byId[$0] } ?? f.barcode.flatMap { byCode[$0] } ?? recipes[key(f.name)]
            // A meal from another app carries that app's name as its brand: it says nothing about a packet.
            return Eaten(name: f.name, kcal: f.nutrients[.energy] ?? f.nutrients.energyFromMacros,
                         packaged: f.barcode != nil || (f.brand != nil && f.source != "health"), makeup: f.makeup ?? saved?.madeOf)
        }
    }

    static func read(_ eaten: [Eaten]) -> FoodWeek { FoodWeek(eaten, corrections: NoopPlantCorrections.all, language: language) }

    func percent(_ part: Double) -> String { share(part).formatted(.percent.precision(.fractionLength(0)).locale(AppLanguage.activeLocale)) }

    /// The processed half in one sentence. No share is stated while most of the food is unknown.
    var processedLine: String {
        guard kcal > 0 else { return String(localized: "Your food has no calories logged, so its processed share cannot be worked out.") }
        guard canSay else {
            return String(localized: "\(percent(unknown)) of your calories came from food Aura cannot place, too much to say how processed the week was.")
        }
        return unknown / kcal < 0.005
            ? String(localized: "\(percent(ultra)) of your calories came from ultra-processed food.")
            : String(localized: "\(percent(ultra)) of your calories came from ultra-processed food. \(percent(unknown)) is not known.")
    }
}

private extension Plant.Kind {
    var title: String {
        switch self {
        case .fruit: String(localized: "Fruit")
        case .vegetable: String(localized: "Vegetables")
        case .wholegrain: String(localized: "Whole grains")
        case .legume: String(localized: "Beans, peas and lentils")
        case .nut: String(localized: "Nuts")
        case .seed: String(localized: "Seeds")
        case .herb: String(localized: "Herbs and spices")
        }
    }
}

/// Ultra-processed, not ultra-processed, not known: three parts of the week's energy.
private struct NoopProcessedBar: View {
    let week: FoodWeek
    static let ultra = Color(hex: 0xE3C18F)
    static let unknown = Color.white.opacity(0.16)
    @Environment(\.noopKit) private var kit

    var body: some View {
        if kit?.dotted == true {
            NoopKitDotShares(parts: [(week.ultra, .white), (week.other, NoopKitDots.beside), (week.unknown, NoopKitDots.unlit)]).accessibilityHidden(true)
        } else {
            solid
        }
    }

    private var solid: some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                part(week.ultra, Self.ultra, geo.size.width)
                part(week.other, NoopIntakeTone.plants, geo.size.width)
                part(week.unknown, Self.unknown, geo.size.width)
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func part(_ kcal: Double, _ color: Color, _ width: CGFloat) -> some View {
        if kcal > 0 { Capsule().fill(color).frame(width: max(4, (width - 4) * week.share(kcal))) }
    }
}

struct NoopFoodWeekSlot: View {
    /// Read again each time the page comes back into view (the shell keeps it alive beneath pushed pages).
    @Environment(\.noopVisits) private var visits
    let day: String
    /// Changes when the shown day's food does.
    let stamp: Int
    @Environment(Repository.self) private var repo
    @State private var eaten: [FoodWeek.Eaten] = []
    @State private var week = FoodWeek()
    @State private var loaded = false
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            NoopIntakeCard(tint: NoopIntakeTone.plants) {
                NoopIntakeHeader(symbol: "leaf.fill", tint: NoopIntakeTone.plants, title: "Plants and processed food",
                                 detail: String(localized: "7 days"))
                if !loaded {
                    Color.clear.frame(height: 40)
                } else if eaten.isEmpty {
                    NoopIntakeNote(text: String(localized: "Log what you eat, and the different plants in it add up here."))
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(week.plants.count.formatted()).noopCardFont(.outfit(NoopType.title1, weight: .medium))
                            .foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink)).monospacedDigit()
                        Text(week.plants.count == 1 ? String(localized: "plant") : String(localized: "different plants"))
                            .noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    }
                    if week.kcal > 0 { NoopProcessedBar(week: week) }
                    NoopIntakeNote(text: week.processedLine)
                }
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(eaten.isEmpty)
        .accessibilityElement(children: .combine)
        .accessibilityHint(eaten.isEmpty ? Text(verbatim: "") : Text("Shows the plants and lets you correct them"))
        .noopFrontTask(id: "\(day)-\(visits)-\(stamp)") {
            await load()
            // The card is drawn; now a few old packets, and again only if one of them was learned.
            if await repo.learnOldPackagedFood(), !Task.isCancelled { await load() }
        }
        .sheet(isPresented: $open) {
            NoopFoodWeekSheet(eaten: eaten, week: $week).noopSheet()
        }
    }

    private func load() async {
        let foods = await FoodWeek.eaten(repo: repo, day: day)
        let corrections = NoopPlantCorrections.all, language = FoodWeek.language
        let fresh = await Task.detached(priority: .userInitiated) { FoodWeek(foods, corrections: corrections, language: language) }.value
        eaten = foods
        if fresh != week { week = fresh }
        loaded = true
    }
}

/// The week behind the card: the plants by kind, how processed the food was, and every food with the plants counted
/// for it, which a tap corrects.
struct NoopFoodWeekSheet: View {
    let eaten: [FoodWeek.Eaten]
    @Binding var week: FoodWeek
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Food?

    private struct Food: Identifiable { let id: String }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.xl) {
                Text(week.plants.count == 1 ? String(localized: "1 plant") : String(localized: "\(week.plants.count) different plants"))
                    .font(NoopHTMLFont.outfit(NoopType.title2, weight: .light)).foregroundStyle(NoopHTMLColor.ink)
                    .noopSheetEntrance(0)
                if !week.plants.isEmpty { plants.noopSheetEntrance(1) }
                processed.noopSheetEntrance(2)
                foods.noopSheetEntrance(3)
                section("How it is counted") {
                    VStack(alignment: .leading, spacing: NoopSpace.s) {
                        note(String(localized: "A plant counts once in seven days, found by its name in the food or its ingredients. Juice, oil, crisps and sweets made from a plant do not count. Neither do white grains, coffee and tea."))
                        note(String(localized: "Ultra-processed is group 4 of NOVA, a four-step scale researchers use. The group comes from the product's page on Open Food Facts. Without one, Aura places only plain foods and a few clear cases. The rest is not known."))
                        note(String(localized: "Packaged food saved before Aura kept this group has none until you search for it and log the online result."))
                    }
                    .padding(NoopSpace.cardPadding).frame(maxWidth: .infinity, alignment: .leading)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                }
                .noopSheetEntrance(4)
            }
            .padding(.horizontal, NoopSpace.l).padding(.top, NoopSpace.s).padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: "Plants and processed food", subtitle: String(localized: "7 days")) { dismiss() } }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
        .sheet(item: $editing) { food in
            NoopPlantPicker(food: food.id, counted: week.foods[food.id] ?? []) { plants in
                NoopPlantCorrections.set(plants, for: food.id)
                noopWithAnimation(NoopMotion.reveal) { week = FoodWeek.read(eaten) }
            }
            .noopSheet()
        }
    }

    private var plants: some View {
        section("Plants") {
            card(Plant.Kind.allCases.compactMap { kind -> (kind: Plant.Kind, names: [String])? in
                let names = week.plants.keys.compactMap { Plant.byId[$0] }.filter { $0.kind == kind }.map { $0.name(FoodWeek.language) }.sorted()
                return names.isEmpty ? nil : (kind, names)
            }, id: \.kind) { group in
                HStack(alignment: .firstTextBaseline, spacing: NoopSpace.m) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(group.kind.title).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        Text(group.names.joined(separator: ", ")).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(group.names.count.formatted()).font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).monospacedDigit()
                        .foregroundStyle(NoopIntakeTone.plants)
                }
                .padding(.vertical, 13)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var processed: some View {
        section("How processed") {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                note(week.processedLine)
                if week.kcal > 0 {
                    NoopProcessedBar(week: week)
                    row(String(localized: "Ultra-processed"), NoopProcessedBar.ultra, week.ultra)
                    row(String(localized: "Not ultra-processed"), NoopIntakeTone.plants, week.other)
                    row(String(localized: "Not known"), NoopProcessedBar.unknown, week.unknown)
                }
            }
            .padding(NoopSpace.cardPadding).frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        }
    }

    private func row(_ title: String, _ color: Color, _ kcal: Double) -> some View {
        HStack(spacing: NoopSpace.s) {
            Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(title).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
            Spacer()
            Text(week.percent(kcal)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
        }
        .accessibilityElement(children: .combine)
    }

    private var foods: some View {
        section("Your foods") {
            note(String(localized: "Tap a food to correct its plants.")).padding(.horizontal, 2)
            card(week.foods.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map(Food.init), id: \.id) { food in
                Button { editing = food } label: {
                    HStack(spacing: NoopSpace.m) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: food.id).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            Text(names(week.foods[food.id] ?? [])).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        }
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold))
                            .foregroundStyle(NoopHTMLColor.chevronDim).accessibilityHidden(true)
                    }
                    .padding(.vertical, 13).contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityHint(Text("Corrects the plants counted for it"))
            }
        }
    }

    private func names(_ ids: [String]) -> String {
        ids.isEmpty ? String(localized: "No plants counted") : ids.compactMap { Plant.byId[$0]?.name(FoodWeek.language) }.joined(separator: ", ")
    }

    private func note(_ text: String) -> some View {
        Text(text).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel(title).padding(.horizontal, 2)
            content()
        }
    }

    private func card<Item, ID: Hashable>(_ items: [Item], id: KeyPath<Item, ID>, @ViewBuilder row: @escaping (Item) -> some View) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(items, id: id) { item in
                VStack(spacing: 0) {
                    if item[keyPath: id] != items.first?[keyPath: id] { Divider().overlay(NoopHTMLColor.border) }
                    row(item)
                }
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }
}

/// Which plants one food holds. Each tap is saved; the name's own reading is one tap back.
private struct NoopPlantPicker: View {
    let food: String
    let save: ([String]?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var counted: [String]
    @State private var query = ""
    @State private var corrected: Bool

    init(food: String, counted: [String], save: @escaping ([String]?) -> Void) {
        self.food = food
        self.save = save
        _counted = State(initialValue: counted)
        _corrected = State(initialValue: NoopPlantCorrections.all[FoodWeek.key(food)] != nil)
    }

    private func matches(_ kind: Plant.Kind) -> [(plant: Plant, name: String)] {
        Plant.all.filter { $0.kind == kind }.map { ($0, $0.name(FoodWeek.language)) }
            .filter { query.isEmpty || $0.1.localizedStandardContains(query) }.sorted { $0.1 < $1.1 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.xl) {
                TextField("", text: $query, prompt: Text("Search plants").foregroundStyle(NoopQuietInk()))
                    .font(NoopHTMLFont.sans(NoopType.body)).foregroundStyle(NoopHTMLColor.ink)
                    .autocorrectionDisabled()
                    .padding(.horizontal, NoopSpace.cardPadding).frame(minHeight: 48)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                    .accessibilityLabel(Text("Search plants"))
                if corrected {
                    NoopChip(title: "Use the food's name again", systemImage: "arrow.uturn.backward", isOn: false) {
                        counted = PlantVariety.plants(in: food, language: FoodWeek.language)
                        corrected = false
                        NoopHaptics.play(.tick)
                        save(nil)
                    }
                }
                ForEach(Plant.Kind.allCases, id: \.self) { kind in
                    let plants = matches(kind)
                    if !plants.isEmpty {
                        VStack(alignment: .leading, spacing: NoopSpace.s) {
                            NoopSectionLabel(kind.title)
                            NoopFlowLayout(spacing: NoopSpace.s) {
                                ForEach(plants, id: \.plant.id) { item in
                                    NoopChip(title: item.name, isOn: counted.contains(item.plant.id)) { toggle(item.plant.id) }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, NoopSpace.l).padding(.top, NoopSpace.s).padding(.bottom, NoopSpace.xxl)
        }
        .scrollDismissesKeyboard(.interactively)
        .noopSheetHeader { NoopSheetHeader(title: "Plants in this food", subtitle: food) { dismiss() } }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
    }

    private func toggle(_ id: String) {
        if let i = counted.firstIndex(of: id) { counted.remove(at: i) } else { counted.append(id) }
        corrected = true
        NoopHaptics.play(.tick)
        save(counted)
    }
}
#endif
