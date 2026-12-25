import SwiftUI
import WhoopStore

// MARK: - My foods (9 Nov 2026)
//
// Everything the wearer has kept, in four lists: favourites, meals they saved, foods they made themselves,
// and Biscuit memory (foods the AI read once, kept so the next time costs no AI). A tap logs one serving now; the star keeps it as a favourite; a long
// press can remove a meal or a food they made.

struct NoopMyFoodsSheet: View {
    let day: String
    @Environment(Repository.self) private var repo
    @Environment(\.dismiss) private var dismiss

    enum List: Int, CaseIterable { case favourites, meals, custom, memory
        var title: String {
            switch self { case .favourites: String(localized: "Favourites"); case .meals: String(localized: "Meals"); case .custom: String(localized: "Yours"); case .memory: String(localized: "Biscuit") }
        }
    }

    @State private var list: List = .favourites
    @State private var items: [FoodItemRow] = []
    @State private var loaded = false
    @State private var justLogged: String?
    /// The recipe sheet: a new one (nil inside), or a saved one to change.
    @State private var recipe: RecipeEdit?
    /// A recipe tapped to log: Add food opens on it and asks how much.
    @State private var logging: FoodItemRow?
    /// The food whose 3D picture is being chosen, and a count that redraws its icon after (15 Nov 2026).
    @State private var choosingPicture: FoodItemRow?
    @State private var pictureVersion = 0
    /// A recipe tapped: its page, with Edit and Log.
    @State private var page: FoodItemRow?
    @State private var query = ""
    /// The kept foods a typing slip away from `query`, for a search that finds nothing.
    @State private var slips: (query: String, foods: [FoodItemRow]) = ("", [])
    /// Add food opened empty, to make a food by hand and keep it in Yours.
    @State private var makingFood = false
    @FocusState private var searching: Bool

    struct RecipeEdit: Identifiable {
        var item: FoodItemRow?
        var id: String { item?.id ?? "new" }
    }

    private var shown: [FoodItemRow] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.isEmpty else {
            // Search looks through everything kept, whichever list is open.
            let held = items.filter { $0.name.localizedCaseInsensitiveContains(q) || ($0.brand ?? "").localizedCaseInsensitiveContains(q) }
                .sorted { ($0.lastUsed ?? $0.createdAt) > ($1.lastUsed ?? $1.createdAt) }
            return held.isEmpty && slips.query == q ? slips.foods : held
        }
        return listed
    }

    private var listed: [FoodItemRow] {
        switch list {
        case .favourites: items.filter(\.favorite).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .meals: items.filter { $0.source == "recipe" }.sorted { ($0.lastUsed ?? $0.createdAt) > ($1.lastUsed ?? $1.createdAt) }
        case .custom: items.filter { ["custom", "label"].contains($0.source) }.sorted { $0.createdAt > $1.createdAt }
        case .memory: items.filter { $0.source == FoodLog.memorySource }.sorted { ($0.lastUsed ?? 0) > ($1.lastUsed ?? 0) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                Text(counts).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .padding(.top, -NoopSpace.xs)
                HStack(spacing: NoopSpace.xs) {
                    Image(systemName: "magnifyingglass").foregroundStyle(NoopQuietInk())
                    TextField("", text: $query, prompt: Text("Search my foods").foregroundStyle(NoopQuietInk()))
                        .autocorrectionDisabled()
                        .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                        // The list filters as you type, so Return only puts the keyboard away.
                        .focused($searching)
                        .submitLabel(.search)
                        .onSubmit { searching = false }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(NoopQuietInk()).frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }
                .padding(.leading, NoopSpace.cardPadding)
                .frame(minHeight: 48)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                if query.isEmpty {
                    NoopTabs(options: List.allCases.map { ($0.title, $0) }, selection: $list)
                }
                if query.isEmpty, list == .meals {
                    Button { recipe = RecipeEdit(item: nil) } label: {
                        NoopRecipeAddTile(title: "New recipe", symbol: "plus")
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .transition(.opacity)
                }
                if query.isEmpty, list == .custom {
                    Button { makingFood = true } label: {
                        NoopRecipeAddTile(title: "New custom food", symbol: "plus")
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .transition(.opacity)
                }
                if loaded && shown.isEmpty {
                    empty
                        .transition(.opacity)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, item in
                            if i > 0 { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1).padding(.leading, NoopSpace.cardPadding) }
                            row(item)
                        }
                    }
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                    .id(list)
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
            .noopAnimation(NoopMotion.swap, value: list)
        }
        .noopSheetHeader { NoopSheetHeader(title: "My foods") { dismiss() } }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
        .sensoryFeedback(.selection, trigger: list)
        .task(id: "\(query)|\(items.count)") {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 4 else { return }
            let foods = await Repository.slipped(q, in: items)
            if !Task.isCancelled { slips = (q, foods) }
        }
        .task {
            await reload()
        }
        .sheet(item: $recipe) { edit in
            NoopRecipeSheet(existing: edit.item) { _ in Task { await reload() } }
                .environment(repo).noopSheet()
        }
        .sheet(isPresented: $makingFood) {
            NoopFoodSheet(day: day, onDone: { _ in Task { await reload() } }, customOnly: true)
                .environment(repo).noopSheet()
        }
        .sheet(item: $page) { item in
            NoopRecipePage(recipe: item,
                           onEdit: { then { recipe = RecipeEdit(item: item) } },
                           onLog: { then { logging = item } })
                .noopSheet()
        }
        .sheet(item: $choosingPicture) { item in
            NoopFoodPicturePicker(current: NoopFoodPictures.chosen(id: item.id, name: item.name)) { picked in
                NoopFoodPictures.set(picked, id: item.id, name: item.name)
                pictureVersion += 1
            }
            .noopSheet()
        }
        .sheet(item: $logging) { item in
            // Logging one of your foods: the one food sheet, like every other way in (15 Nov 2026).
            NoopFoodAISheet(day: day, initialItems: [FoodAI.Item(candidate: FoodCandidate(item))],
                            onDone: { Task { await reload() } })
                .environment(repo).noopSheet()
        }
    }

    /// "4 favourites · 2 recipes · 25 foods": what is kept, at a glance.
    private var counts: String {
        let fav = items.filter(\.favorite).count
        let recipes = items.filter { $0.source == Recipe.source }.count
        let foods = items.count - recipes
        return [fav == 1 ? String(localized: "1 favourite") : String(localized: "\(fav) favourites"),
                recipes == 1 ? String(localized: "1 recipe") : String(localized: "\(recipes) recipes"),
                foods == 1 ? String(localized: "1 food") : String(localized: "\(foods) foods")].joined(separator: " · ")
    }

    private var empty: some View {
        let byList: String = switch list {
        case .favourites: String(localized: "Tap the star on any food to keep it here.")
        case .meals: String(localized: "Make your shake or dish from its ingredients, or log two or more foods and Save as a meal.")
        case .custom: String(localized: "Make a food with every number on its label, or scan one: it's kept here.")
        case .memory: String(localized: "When Biscuit's AI works out a food for you, Biscuit remembers it here. Next time it's logged straight away, with no AI.")
        }
        let line = query.trimmingCharacters(in: .whitespaces).isEmpty ? byList : String(localized: "Nothing kept matches that.")
        // No card: the empty list is the sheet itself, its icon and line set a third of the way down (11 Nov 2026).
        return VStack(spacing: NoopSpace.s) {
            Image(systemName: list == .favourites ? "star" : list == .meals ? "square.stack" : list == .custom ? "square.and.pencil" : "sparkles")
                .font(NoopHTMLFont.sans(NoopType.title2, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.aqua)
                .frame(width: 64, height: 64)
                .background(NoopHTMLColor.aqua.opacity(0.12), in: Circle())
            Text(line.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.subhead))
                .foregroundStyle(NoopHTMLColor.copy)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, NoopSpace.xxl * 3)
        .padding(.horizontal, NoopSpace.xl)
    }

    private func row(_ item: FoodItemRow) -> some View {
        let kcal = item.nutrients[.energy] ?? item.nutrients.energyFromMacros
        let logged = justLogged == item.id
        return HStack(spacing: NoopSpace.s) {
            // A recipe that makes several servings asks how much; everything else logs one serving now.
            Button {
                if item.source == Recipe.source, item.ingredients?.isEmpty == false { page = item } else { log(item) }
            } label: {
                HStack(spacing: NoopSpace.s) {
                    // Tap the picture to change it (15 Nov 2026); the rest of the row logs the food.
                    NoopFoodIcon(id: item.id, name: item.name, size: 44)
                        .id("\(item.id)-\(pictureVersion)")
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "pencil.circle.fill")
                                .font(.system(size: 15))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(NoopHTMLColor.ink, Color.black.opacity(0.65))
                                .offset(x: 3, y: 3)
                        }
                        .contentShape(Rectangle())
                        .highPriorityGesture(TapGesture().onEnded { choosingPicture = item })
                        .accessibilityAction(named: "Choose picture") { choosingPicture = item }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name)
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text("\(Int(kcal.rounded()).formatted()) kcal")
                                .monospacedDigit()
                            if let serving = item.servings.first?.label {
                                Text("·")
                                Text(serving).lineLimit(1)
                            }
                        }
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        NoopMacroBar(nutrients: item.nutrients).frame(width: 120, height: 3)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: logged ? "checkmark.circle.fill" : "plus.circle")
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(logged ? NoopHTMLColor.green : NoopHTMLColor.blueLight)
                        .contentTransition(.symbolEffect(.replace))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopPlainHitStyle())
            .accessibilityLabel("Log \(item.name), \(Int(kcal.rounded())) kilocalories")
            Button { toggleFavourite(item) } label: {
                Image(systemName: item.favorite ? "star.fill" : "star")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(item.favorite ? AnyShapeStyle(NoopHTMLColor.warm) : AnyShapeStyle(NoopQuietInk()))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(NoopPlainHitStyle())
            .accessibilityLabel(item.favorite ? "Remove from favourites" : "Add to favourites")
        }
        .padding(.leading, NoopSpace.cardPadding)
        .padding(.trailing, NoopSpace.xs)
        .padding(.vertical, 8)
        .contextMenu {
            Button { toggleFavourite(item) } label: {
                Label(item.favorite ? String(localized: "Remove from favourites") : String(localized: "Add to favourites"), systemImage: item.favorite ? "star.slash" : "star")
            }
            if item.source == Recipe.source, item.ingredients?.isEmpty == false {
                Button { recipe = RecipeEdit(item: item) } label: { Label("Edit recipe", systemImage: "pencil") }
                Button { logging = item } label: { Label("Log a part of it", systemImage: "chart.pie") }
            }
            Button { choosingPicture = item } label: { Label("Choose picture", systemImage: "photo") }
            if !["usda", "bls", "dish", "off"].contains(item.source) {
                Button(role: .destructive) { delete(item) } label: { Label("Delete", systemImage: "trash") }
            }
        }
    }

    // MARK: Actions

    private func reload() async {
        let all = await repo.foodLibrary()
        noopWithAnimation(NoopMotion.reveal) {
            items = all
            loaded = true
        }
    }

    private func log(_ item: FoodItemRow) {
        let first = item.servings.first
        let draft = FoodDraft(name: item.name, brand: item.brand, serving: first?.label, servings: 1, grams: first?.grams,
                              nutrients: item.nutrients, source: item.source, barcode: item.barcode, foodId: item.id,
                              estimate: item.estimate, makeup: item.madeOf)
        NoopHaptics.play(.save)
        noopWithAnimation(NoopMotion.pop) { justLogged = item.id }
        Task {
            _ = await repo.addFood(draft, day: day, start: NoopCycleDay.logMoment(onDay: day))
            await reload()
            try? await Task.sleep(for: .seconds(1.6))
            if justLogged == item.id { noopWithAnimation(NoopMotion.fade) { justLogged = nil } }
        }
    }

    /// Closes the recipe page, then opens the next sheet once it has gone.
    private func then(_ next: @escaping () -> Void) {
        page = nil
        NoopSheetExit.then { next() }
    }

    private func toggleFavourite(_ item: FoodItemRow) {
        var changed = item
        changed.favorite.toggle()
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            noopWithAnimation(NoopMotion.pop) { items[i] = changed }
        }
        Task { await repo.saveFoodItem(changed) }
    }

    private func delete(_ item: FoodItemRow) {
        noopWithAnimation(NoopMotion.reveal) { items.removeAll { $0.id == item.id } }
        Task {
            await repo.deleteFoodItem(id: item.id)
            let undo = NoopToastCenter.Action(title: String(localized: "Undo")) {
                Task { await repo.saveFoodItem(item); await reload() }
            }
            NoopToastCenter.shared.show(String(localized: "Food deleted"), symbol: "trash", actions: [undo])
            // The photo outlives the toast, so Undo brings the food back with it; then it goes too.
            try? await Task.sleep(for: .seconds(30))
            if !(await repo.foodLibrary()).contains(where: { $0.id == item.id }) { NoopFoodPhotos.remove(for: item.id) }
        }
    }
}
