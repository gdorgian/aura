#if os(iOS)
import SwiftUI
import ScaleProtocol

/// Every scale Aura can read, as a grid of tiles by brand. The one
/// checked on a real scale stands apart from the experimental rest; what a scale asks for shows on its card in
/// Settings once it is chosen. About 40 tiles, so they wear the see-through card fill, not live glass.
struct NoopScalePicker: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    /// What the search leaves, worked out when the search changes, not in the body.
    @State private var groups = Self.brands
    @State private var showsS400 = true

    private static let brands = ScaleCatalog.byBrand
    /// The catalog's "Any other scale": the Bluetooth weight standard, for a model that is not listed.
    private static let other = "standard-weight"
    private static let columns = [GridItem(.adaptive(minimum: 96), spacing: NoopSpace.cardGap, alignment: .top)]

    var body: some View {
        VStack(spacing: 0) {
            searchField
                .padding(.horizontal, NoopSpace.l)
                .padding(.top, NoopSpace.xs)
                .padding(.bottom, NoopSpace.xs)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: NoopSpace.m) {
                    if showsS400 {
                        header("Checked on a real scale")
                        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: NoopSpace.m) {
                            tile(NoopScaleSettings.s400, title: "S400", brand: "Xiaomi", symbol: "checkmark.seal.fill")
                        }
                    }
                    if !groups.isEmpty {
                        Text("These haven't been tried on a real scale yet. Compare the first weigh-in with the number on your scale.")
                            .font(NoopHTMLFont.sans(NoopType.footnote))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, NoopSpace.xxs)
                            .padding(.top, NoopSpace.xs)
                    }
                    LazyVGrid(columns: Self.columns, alignment: .leading, spacing: NoopSpace.m) {
                        ForEach(groups, id: \.brand) { group in
                            Section {
                                ForEach(group.entries, id: \.id) { entry in
                                    tile(entry.id, title: entry.model, brand: entry.brand, symbol: "scalemass.fill")
                                }
                            } header: {
                                header(group.brand)
                            }
                        }
                    }
                    if groups.isEmpty && !showsS400 { noMatch }
                }
                // Forty tiles in a scrolling grid: the see-through card fill, not live glass.
                .environment(\.noopSurfaceInList, true)
                .padding(.horizontal, NoopSpace.l)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .noopScrollFade(top: NoopSpace.s, bottom: NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: "Your scale") { dismiss() } }
        .background(NoopCanvasFill())
        .sensoryFeedback(.selection, trigger: selection)
        .onChange(of: query) { _, next in filter(next) }
    }

    private func filter(_ query: String) {
        let words = query.lowercased().split(separator: " ")
        showsS400 = words.allSatisfy { "xiaomi s400".contains($0) }
        groups = words.isEmpty ? Self.brands : Self.brands.compactMap { group -> (brand: String, entries: [ScaleCatalogEntry])? in
            let found = group.entries.filter { entry in
                // The words on the tiles, and the English ones.
                let text = "\(entry.brand) \(entry.model) \(entry.brand.noopLocalized) \(entry.model.noopLocalized)".lowercased()
                return words.allSatisfy { text.contains($0) }
            }
            return found.isEmpty ? nil : (group.brand, found)
        }
    }

    private func header(_ title: String) -> some View {
        NoopSectionLabel(title)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, NoopSpace.xxs)
            .padding(.top, NoopSpace.xs)
    }

    /// Brand and model to VoiceOver; the tile shows the model under its brand's label.
    private func tile(_ id: String, title: String, brand: String, symbol: String) -> some View {
        NoopFilterTile(title: title, picture: .symbol(symbol), lit: selection == id, lines: 2) { choose(id) }
            .equatable()
            .accessibilityLabel(Text(verbatim: "\(brand.noopLocalized) \(title.noopLocalized)"))
    }

    private var searchField: some View {
        HStack(spacing: NoopSpace.xs) {
            Image(systemName: "magnifyingglass").foregroundStyle(NoopQuietInk())
            TextField("Search brand or model", text: $query)
                .font(NoopHTMLFont.sans(NoopType.subhead))
                .foregroundStyle(NoopHTMLColor.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($searchFocused)
                .submitLabel(.search)
                .onSubmit { searchFocused = false }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(NoopQuietInk())
                        .frame(width: 28, height: 44)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, NoopSpace.m)
        .frame(minHeight: 48)
        .background(Color.white.opacity(0.07), in: Capsule())
    }

    /// A model that is not listed: the Bluetooth weight standard may still read it.
    private var noMatch: some View {
        VStack(spacing: NoopSpace.xs) {
            Text("No scale by that name")
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                .foregroundStyle(NoopHTMLColor.ink)
            Text("If yours uses the Bluetooth weight standard, Any other scale may work.")
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .multilineTextAlignment(.center)
            NoopActionButton(title: "Use Any other scale", variant: .secondary, size: .medium, fullWidth: false) { choose(Self.other) }
            NoopActionButton(title: "Show all scales", variant: .plain, size: .small, fullWidth: false) { query = "" }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, NoopSpace.xl)
    }

    /// The tile lights first, so the choice is seen before the sheet leaves.
    private func choose(_ id: String) {
        noopWithAnimation(.spring(duration: 0.18, bounce: 0)) { selection = id }
        Task {
            try? await Task.sleep(for: .seconds(0.22))
            dismiss()
        }
    }
}

extension ScaleCatalogEntry {
    /// What the owner is asked before a profile is written to this scale, in Settings and in Measure now.
    var profileQuestion: (title: String, detail: String) {
        id == NoopScaleSettings.qn
            ? ("Let Aura use user 1",
               "Most of these scales only start with a profile. Aura puts a fixed one in place of user 1, so whoever uses that place has to set it up again in the maker's app.")
            : ("Store my profile on this scale",
               "This scale needs your age, sex and height, and may take a free user slot. Nothing is removed, and other people's slots stay as they are.")
    }
}

/// What a chosen scale needs from its owner: agreeing to a stored profile, and any values to enter.
struct NoopScaleDriverSetup: View {
    let entry: ScaleCatalogEntry
    @State private var saved: [String: String]
    @State private var showingGuide = false

    init(entry: ScaleCatalogEntry) {
        self.entry = entry
        _saved = State(initialValue: NoopScaleDriverStore.load(entry.id))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            if entry.writes == .userProfile {
                NoopToggleRow(title: entry.profileQuestion.title, subtitle: entry.profileQuestion.detail,
                              isOn: Binding(get: { saved[ScaleCatalogEntry.allowProfileKey] == "true" },
                                            set: { store(ScaleCatalogEntry.allowProfileKey, $0 ? "true" : "") }))
            }
            ForEach(entry.setupFields, id: \.key) { field in
                VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                    Text(field.title.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Group {
                        let text = Binding(get: { saved[field.key] ?? "" }, set: { store(field.key, $0) })
                        let hint = (field.required ? field.hint : "Optional").noopLocalized
                        if field.secret { SecureField(hint, text: text) } else { TextField(hint, text: text) }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .padding(NoopSpace.s)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                    // An optional field says when it is needed, which is too long for the field itself.
                    if !field.required {
                        Text(field.hint.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if entry.setup != .none {
                NoopActionButton(title: "What do I need here, and how do I get it?", variant: .plain, size: .small) { showingGuide = true }
                    .sheet(isPresented: $showingGuide) {
                        NoopScaleKeyGuide(kind: entry.id == "xiaomi-s800" ? .xiaomi : .huawei).noopSheet()
                    }
            }
            if entry.mixesPeople {
                Text("This scale can mix up who stepped on, so Aura only takes the weigh-in you do with Measure now open.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func store(_ key: String, _ value: String) {
        saved[key] = value.isEmpty ? nil : value
        NoopScaleDriverStore.save(saved, id: entry.id)
    }
}
/// Explains what a scale's key is and how an owner gets it, including the parts Aura can't do for them.
struct NoopScaleKeyGuide: View {
    enum Kind { case xiaomi, huawei }

    let kind: Kind
    @Environment(\.dismiss) private var dismiss
    @Environment(\.noopAccent) private var accent

    private static let extractor = URL(string: "https://github.com/PiotrMachowski/Xiaomi-cloud-tokens-extractor")!

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.xl) {
                switch kind {
                case .xiaomi: xiaomi
                case .huawei: huawei
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.xs)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .noopSheetHeader { NoopSheetHeader(title: kind == .xiaomi ? "Your scale key" : "Huawei and Honor setup") { dismiss() } }
        .background(NoopCanvasFill())
    }

    @ViewBuilder private var xiaomi: some View {
        paragraph("Your scale encrypts every weigh-in it sends. Its key lets this phone read them, with no Xiaomi app or server involved. It's 32 letters and numbers, is unique to your scale, and stays in this phone's keychain.")
        steps("How to get it", [
            "Set up the scale in Xiaomi Home and weigh in once.",
            "On a computer, run Xiaomi Cloud Tokens Extractor.",
            "Sign in with your Xiaomi account. The QR code option avoids typing your password.",
            "Find your scale in the list and copy its BLE key.",
            "Paste it here, in Settings.",
        ])
        Link(destination: Self.extractor) {
            Label("Open the tool's page", systemImage: "arrow.up.right")
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                .foregroundStyle(accent.words)
                .frame(minHeight: 44)
        }
        note("Before you run it", "It's a free community tool, not made by Xiaomi or Aura, and it signs in to your Xiaomi account from your computer. Aura never sees that sign-in. Use it only if you're comfortable with that.")
        note("If it stops working", "If Aura stops reading your scale after you add it to Xiaomi Home again, get the key again.")
    }

    @ViewBuilder private var huawei: some View {
        paragraph("These scales encrypt their data using their Bluetooth address, and iPhones hide that address from apps, so you have to enter it yourself. Scale 3, Scale 2 Pro and other newer models also need three keys: CAK, C1 and C2.")
        note("The hard part", "Huawei doesn't show the keys anywhere, and Aura has no simple way to get them. Getting them means pulling them out of Huawei's app on your own. Until every value is in, Measure now can't start with this scale.")
        note("Our advice", "Unless you already have these values, this scale isn't practical with Aura yet.")
    }

    private func paragraph(_ text: String) -> some View {
        Text(text.noopLocalized)
            .font(NoopHTMLFont.sans(NoopType.subhead))
            .foregroundStyle(NoopHTMLColor.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func steps(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            Text(title.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                .foregroundStyle(NoopHTMLColor.copy)
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
                    Text("\(index + 1)")
                        .font(NoopHTMLFont.outfit(NoopType.subhead, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(accent.words)
                        .frame(width: 18, alignment: .leading)
                    Text(line.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.subhead))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func note(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xxs) {
            Text(title.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                .foregroundStyle(NoopHTMLColor.ink)
            Text(text.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
