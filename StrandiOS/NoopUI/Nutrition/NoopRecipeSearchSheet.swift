import SwiftUI
import WhoopStore

// MARK: - Add several ingredients at once (14 Nov 2026)
//
// One search for a recipe: your own foods first, then everyday foods and Open Food Facts. Tap + on as many as
// go in; they collect as chips at the top (tap a chip to take it back), and Add puts them all in the recipe at
// their usual serving. Amounts are changed afterwards on the ingredient itself.

struct NoopRecipeSearchSheet: View {
    var onAdd: ([FoodCandidate]) -> Void

    @Environment(Repository.self) private var repo
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [FoodCandidate] = []
    @State private var recent: [FoodCandidate] = []
    @State private var chosen: [FoodCandidate] = []
    @State private var searching = false
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var typing: Bool

    private var shown: [FoodCandidate] { query.trimmingCharacters(in: .whitespaces).count >= 2 ? results : recent }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                field
                if !chosen.isEmpty { chips.transition(.opacity.combined(with: .move(edge: .top))) }
                Text(query.trimmingCharacters(in: .whitespaces).count >= 2 ? "RESULTS" : "YOUR FOODS")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.2)
                    .foregroundStyle(NoopQuietInk())
                if shown.isEmpty {
                    Text(searching ? "Searching…" : query.isEmpty ? "Type a food to search." : "Nothing found yet.")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, food in
                            if i > 0 { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1).padding(.leading, NoopSpace.cardPadding) }
                            row(food)
                        }
                    }
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
            .animation(NoopMotion.reveal, value: chosen.map(\.id))
        }
        .scrollDismissesKeyboard(.interactively)
        .noopSheetHeader {
            NoopSheetHeader(title: "Add ingredients",
                            subtitle: chosen.isEmpty ? String(localized: "Tap + on each one") : String(localized: "\(chosen.count) chosen"),
                            closeLabel: "Cancel") { dismiss() } trailing: {
                NoopSheetAction(title: chosen.count > 1 ? String(localized: "Add \(chosen.count)") : "Add", enabled: !chosen.isEmpty) {
                    onAdd(chosen)
                    NoopHaptics.play(.add)
                    dismiss()
                }
            }
        }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
        .onChange(of: query) { _, text in search(text) }
        .task {
            recent = await repo.foodLibrary().filter { $0.source != Recipe.source }.prefix(20).map(FoodCandidate.init)
            typing = query.isEmpty
        }
    }

    private var field: some View {
        HStack(spacing: NoopSpace.xs) {
            Image(systemName: "magnifyingglass").foregroundStyle(NoopQuietInk())
            TextField("", text: $query, prompt: Text("Search foods").foregroundStyle(NoopQuietInk()))
                .focused($typing)
                .autocorrectionDisabled()
                .font(NoopHTMLFont.sans(NoopType.body)).foregroundStyle(NoopHTMLColor.ink)
            if searching { ProgressView().controlSize(.small).tint(NoopHTMLColor.muted) }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .frame(minHeight: 52)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: NoopSpace.xs) {
                ForEach(chosen) { food in
                    Button { toggle(food) } label: {
                        HStack(spacing: 6) {
                            Text(food.name).lineLimit(1)
                            Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        }
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .padding(.horizontal, NoopSpace.s)
                        .frame(height: 32)
                        .background(Color.white.opacity(0.10), in: Capsule())
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityLabel("Take out \(food.name)")
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func row(_ food: FoodCandidate) -> some View {
        let on = chosen.contains { $0.id == food.id }
        let ing = Recipe.ingredient(food)
        let kcal = ing.nutrients[.energy] ?? ing.nutrients.energyFromMacros
        return Button { toggle(food) } label: {
            HStack(spacing: NoopSpace.s) {
                NoopFoodIcon(id: food.id.hasPrefix("food-") ? food.id : nil, name: food.name, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(food.name).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        .lineLimit(1)
                    Text([food.brand, ing.amount, FoodTrust.of(source: food.source).title].compactMap { $0 }.joined(separator: " · "))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineLimit(1)
                }
                Spacer(minLength: NoopSpace.xs)
                Text("\(Int(kcal.rounded())) kcal").font(NoopHTMLFont.sans(NoopType.footnote)).monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                Image(systemName: on ? "checkmark.circle.fill" : "plus.circle")
                    .font(.system(size: 22))
                    .foregroundStyle(on ? NoopHTMLColor.green : NoopHTMLColor.blueLight)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
            }
            .padding(.leading, NoopSpace.cardPadding)
            .padding(.trailing, NoopSpace.xxs)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopPlainHitStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func toggle(_ food: FoodCandidate) {
        NoopHaptics.play(.tick)
        if let i = chosen.firstIndex(where: { $0.id == food.id }) { chosen.remove(at: i) } else { chosen.append(food) }
    }

    private func search(_ text: String) {
        searchTask?.cancel()
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.count >= 2 else { results = []; searching = false; return }
        searchTask = Task {
            let own = await repo.libraryMatches(words).filter { $0.source != Recipe.source }
            let everyday = await FoodDatabase.shared.search(words, limit: 8).map(\.candidate)
            guard !Task.isCancelled else { return }
            let local = own + everyday.filter { e in !own.contains { $0.name == e.name } }
            withAnimation(NoopMotion.fade) { results = local }
            // Open Food Facts asks apps to search sparingly: wait for a pause in the typing.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, words.count >= 3 else { return }
            searching = true
            let found = (try? await OpenFoodFacts.search(words)) ?? []
            guard !Task.isCancelled else { return }
            searching = false
            let known = Set(own.compactMap(\.barcode))
            withAnimation(NoopMotion.fade) { results = local + found.filter { $0.barcode.map { !known.contains($0) } ?? true }.prefix(8) }
        }
    }
}
