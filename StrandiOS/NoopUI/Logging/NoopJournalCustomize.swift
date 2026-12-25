import SwiftUI

// MARK: - Customize: category tabs, search, toggles, your own items

struct NoopJournalCustomizeSheet: View {
    @Binding var enabledRaw: String
    @Binding var nightCustomsRaw: String
    let customs: JournalCatalogStore
    @Environment(\.dismiss) private var dismiss

    @State private var enabled: [String] = []
    @State private var order = NoopJournalPrefs.Order()
    @State private var group: LogItem.Group?
    @State private var query = ""
    @State private var newName = ""
    @State private var newNight = false
    @State private var newCounted = false
    /// The icon and colour picked for the entry being added; nil keeps the ones its name suggests.
    @State private var newSymbol: String?
    @State private var newColor: String?
    /// Whose icon the picker is choosing.
    @State private var picking: NoopLogIconPicker.Target?
    @FocusState private var naming: Bool

    /// A short check-in gets answered; past this the sheet suggests trimming (WHOOP's advice).
    private let suggestedCap = 10

    private var customItems: [LogItem] {
        let night = Set(nightCustomsRaw.split(separator: "\n").map(String.init))
        return customs.items.filter { $0.custom && !$0.hidden }.sorted { $0.sortIndex < $1.sortIndex }.map { c in
            let numeric = if case .numeric = c.kind { true } else { false }
            let base = LogCatalog.custom(question: c.canonical, numeric: numeric)
            return LogItem(id: base.id, name: c.displayName ?? base.name, symbol: base.symbol, group: .custom,
                           when: night.contains(base.id) ? .night : .day, kind: base.kind, aliases: [],
                           questions: base.questions)
        }
    }

    private var all: [LogItem] {
        // Tally sets are counted on Fitness, never asked about in the journal.
        [LogCatalog.energy] + LogCatalog.items.filter { !LogBook.ownedElsewhere.contains($0.id) && !LogCatalog.automatic.contains($0.id) && !Tally.isTally($0.id) } + customItems
    }

    private var shown: [LogItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return all.filter { item in
            (group == nil || item.group == group)
                && (q.isEmpty || item.name.lowercased().contains(q) || item.aliases.contains { $0.contains(q) })
        }
    }

    var body: some View {
        List {
            if group == nil || group == .custom {
                Section { addRow } header: { header("Add your own") }
            }
            if group == nil, query.isEmpty, ordered.count > 1 { orderSection }
            Section {
                ForEach(shown) { item in row(item) }
                if shown.isEmpty {
                    Text("Nothing called \u{201C}\(query)\u{201D}. Add it as your own above.")
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .listRowBackground(Rectangle().fill(NoopThemeFill()))
                }
            } header: {
                header(enabled.count > suggestedCap
                       ? String(localized: "\(enabled.count) tracked · a shorter list gets answered more")
                       : String(localized: "\(enabled.count) tracked"))
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
        .scrollDismissesKeyboard(.interactively)
        .noopSheetHeader {
            VStack(spacing: NoopSpace.s) {
                NoopSheetHeader(title: "Customize", closeLabel: "Cancel", close: { dismiss() }) {
                    NoopSheetAction(title: "Done") {
                        enabledRaw = NoopJournalPrefs.encode(enabled)
                        UserDefaults.standard.setIfChanged(order.own ? true : nil, forKey: NoopJournalPrefs.ownOrderKey)
                        dismiss()
                    }
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 15)).foregroundStyle(NoopQuietInk())
                    TextField("Search", text: $query)
                        .font(NoopHTMLFont.sans(NoopType.subhead))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(NoopThemeFill(part: .raised), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                groupChips
            }
        }
        .background(NoopCanvasFill())
        .onAppear {
            enabled = NoopJournalPrefs.ids(enabledRaw)
            order = NoopJournalPrefs.order()
        }
        .sheet(item: $picking) { target in
            NoopLogIconPicker(name: target.name, symbol: target.symbol, color: target.color) { symbol, color in
                switch target.kind {
                case .new: newSymbol = symbol; newColor = color
                case .existing(let question): customs.setLook(symbol: symbol, color: color, for: question)
                }
                picking = nil
            }
            .noopSheet([.large])
        }
    }

    /// The tracked items as the journal shows them.
    private var ordered: [LogItem] {
        guard !enabled.isEmpty else { return [] }
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return order.ids(NoopJournalPrefs.encode(enabled)).compactMap { byID[$0] }
    }

    /// Drag an item to where the journal should ask it. Until the first move, the most used stand first.
    private var orderSection: some View {
        Section {
            ForEach(ordered) { item in
                HStack(spacing: 12) {
                    NoopLogIcon(item: item, size: 18)
                    Text(item.name.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.ink)
                }
                .id("order-\(item.id)")
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: Text("Move up")) { step(item, by: -1) }
                .accessibilityAction(named: Text("Move down")) { step(item, by: 1) }
                .listRowBackground(Rectangle().fill(NoopThemeFill()))
            }
            .onMove(perform: move)
            if order.own {
                Button {
                    NoopHaptics.play(.tick)
                    noopWithAnimation(NoopMotion.settle) { order.own = false }
                } label: {
                    Text("Most used first")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.blueLight)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(NoopPlainHitStyle())
                .listRowBackground(Rectangle().fill(NoopThemeFill()))
            }
        } header: {
            header(order.own ? "Your order" : "Most used first · drag to change")
        }
    }

    private func move(from: IndexSet, to: Int) {
        var ids = ordered.map(\.id)
        ids.move(fromOffsets: from, toOffset: to)
        // Tracked ids this list does not show keep their place at the end.
        enabled = ids + enabled.filter { !ids.contains($0) }
        order.own = true
    }

    private func step(_ item: LogItem, by offset: Int) {
        let ids = ordered.map(\.id)
        guard let at = ids.firstIndex(of: item.id), ids.indices.contains(at + offset) else { return }
        move(from: [at], to: offset > 0 ? at + 2 : at - 1)
    }

    private var groupChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("All", selected: group == nil) { group = nil }
                ForEach(LogItem.Group.allCases, id: \.self) { g in
                    chip(g.title, selected: group == g) { group = g }
                }
            }
            .padding(.horizontal, 1)
        }
        .scrollClipDisabled()
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { noopWithAnimation(NoopMotion.swap, action) } label: {
            Text(title.noopLocalized).lineLimit(1).minimumScaleFactor(0.8)
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(selected ? NoopHTMLColor.canvas : NoopHTMLColor.copy)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(selected ? NoopHTMLColor.ink : Color.white.opacity(0.06), in: Capsule())
        }
        .buttonStyle(NoopPlainHitStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func header(_ title: String) -> some View {
        Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
            .textCase(nil)
    }

    @ViewBuilder private func row(_ item: LogItem) -> some View {
        if item.group == .custom, item.id.hasPrefix("q:") {
            // Your own entry: its icon is a button of its own, to pick another.
            HStack(spacing: 12) {
                let question = String(item.id.dropFirst(2))
                Button {
                    let picked = JournalCatalogStore.picked(for: question)
                    picking = .init(kind: .existing(question), name: item.name,
                                    symbol: picked?.symbol, color: picked?.color)
                } label: {
                    NoopLogIcon(item: item, lit: enabled.contains(item.id), size: 26, picture: true)
                        // The picture is read from the stored pick, not from the item, so a new pick redraws it.
                        .id(customs.items.first { $0.canonical == question }.map { "\($0.symbol ?? "")|\($0.color ?? "")" })
                        .overlay(alignment: .bottomTrailing) { iconEditBadge }
                }
                .buttonStyle(NoopPlainHitStyle())
                .accessibilityLabel("Change the icon for \(item.name)")
                toggleRow(item, showsIcon: false)
            }
            .listRowBackground(Rectangle().fill(NoopThemeFill()))
        } else {
            toggleRow(item, showsIcon: true)
        }
    }

    /// The small pencil that says an icon can be changed.
    private var iconEditBadge: some View {
        Image(systemName: "pencil")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(NoopHTMLColor.canvas)
            .frame(width: 14, height: 14)
            .background(NoopHTMLColor.inkSoft, in: Circle())
            .offset(x: 2, y: 2)
            .accessibilityHidden(true)
    }

    private func toggleRow(_ item: LogItem, showsIcon: Bool) -> some View {
        let on = enabled.contains(item.id)
        return Button {
            noopWithAnimation(NoopMotion.swap) {
                if on { enabled.removeAll { $0 == item.id } } else { enabled.append(item.id) }
            }
        } label: {
            HStack(spacing: 12) {
                if showsIcon { NoopLogIcon(item: item, lit: on, size: 26, picture: true) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(kindLine(item))
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                Spacer()
                NoopHTMLToggle(isOn: on, color: NoopHTMLColor.blue) {}
                    .allowsHitTesting(false)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopPlainHitStyle())
        .sensoryFeedback(.selection, trigger: on)
        .listRowBackground(Rectangle().fill(NoopThemeFill()))
        .accessibilityElement(children: .combine)
        .accessibilityValue(on ? "Tracked" : "Not tracked")
    }

    private func kindLine(_ item: LogItem) -> String {
        let when = item.when == .night ? "Night" : "Day"
        switch item.kind {
        case .count: return String(localized: "\(when) · a count")
        case .scale: return String(localized: "\(when) · 1 to 5")
        default: return String(localized: "\(when) · yes or no")
        }
    }

    private var addRow: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: 12) {
                Button {
                    picking = .init(kind: .new, name: newName, symbol: newSymbol, color: newColor)
                } label: {
                    Group {
                        if let picture = newSymbol.flatMap({ LogCatalog.isPicture($0) ? $0 : nil })
                            ?? (newSymbol == nil ? LogCatalog.match(forName: newName)?.picture ?? NoopFoodEmoji.icon(newName) : nil) {
                            Image(picture).resizable().interpolation(.high).scaledToFit()
                        } else {
                            Image(systemName: newSymbol ?? LogCatalog.symbol(forName: newName))
                                .font(.system(size: 20))
                                .foregroundStyle(newSymbol == nil && newColor == nil && LogCatalog.match(forName: newName) == nil
                                                 ? NoopHTMLColor.faint : NoopLogPalette.tint(newColor, name: newName))
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                        .frame(width: 30, height: 30)
                        .overlay(alignment: .bottomTrailing) { iconEditBadge }
                }
                .buttonStyle(NoopPlainHitStyle())
                .accessibilityLabel("Pick an icon")
                TextField("Name it — \u{201C}Took creatine\u{201D}", text: $newName)
                    .font(NoopHTMLFont.sans(NoopType.subhead))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .focused($naming)
                    .submitLabel(.done)
                    .onSubmit(add)
            }
            if !newName.trimmingCharacters(in: .whitespaces).isEmpty {
                HStack(spacing: 6) {
                    chip("Day", selected: !newNight) { newNight = false }
                    chip("Night", selected: newNight) { newNight = true }
                    Spacer().frame(width: 8)
                    chip("Yes or no", selected: !newCounted) { newCounted = false }
                    chip("Count", selected: newCounted) { newCounted = true }
                }
                Button(action: add) {
                    Text("Add")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopActionFill(.blue, ink: true))
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(NoopActionFill(.blue), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                }
                .buttonStyle(NoopHTMLPressStyle())
            }
        }
        .padding(.vertical, 6)
        .listRowBackground(Rectangle().fill(NoopThemeFill()))
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        // A name the catalog already has turns that item on rather than making a twin.
        if let known = LogCatalog.items.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            if !enabled.contains(known.id) { enabled.append(known.id) }
            NoopHaptics.play(.add)
            newName = ""
            naming = false
            return
        }
        customs.addCustom(name, kind: newCounted ? .numeric(unitLabel: nil) : .bool, symbol: newSymbol, color: newColor)
        let id = "q:" + name
        if newNight {
            var night = nightCustomsRaw.split(separator: "\n").map(String.init)
            if !night.contains(id) { night.append(id) }
            nightCustomsRaw = night.joined(separator: "\n")
        }
        if !enabled.contains(id) { enabled.append(id) }
        NoopHaptics.play(.add)
        newName = ""
        newNight = false
        newCounted = false
        newSymbol = nil
        newColor = nil
        naming = false
    }
}

// MARK: - Icon and colour picker

/// The colours a wearer's own entry can take: Aura's own, so it sits well beside the built-in ones.
enum NoopLogPalette {
    static let colors: [(key: String, name: String, color: Color)] = [
        ("blue", String(localized: "Blue"), Color(hex: 0x35C2FF)), ("teal", String(localized: "Teal"), Color(hex: 0x2FD8B4)),
        ("green", String(localized: "Green"), Color(hex: 0x5BE49B)), ("yellow", String(localized: "Yellow"), Color(hex: 0xFFD23F)),
        ("orange", String(localized: "Orange"), Color(hex: 0xFF9142)), ("rose", String(localized: "Rose"), Color(hex: 0xFF5C8A)),
        ("pink", String(localized: "Pink"), Color(hex: 0xFF8FC7)), ("violet", String(localized: "Violet"), Color(hex: 0xB78CFF)),
        ("periwinkle", String(localized: "Periwinkle"), Color(hex: 0x8FA2FF)),
    ]

    static func color(_ key: String?) -> Color? { key.flatMap { k in colors.first { $0.key == k }?.color } }

    /// An entry's colour: the one picked, else the one its name suggests (the built-in entry it mentions),
    /// else the neutral one.
    static func tint(_ key: String?, name: String) -> Color {
        color(key) ?? LogCatalog.match(forName: name)?.tint ?? LogItem.Group.custom.tint
    }
}

/// Icon and colour for the wearer's own entries. Both start as the ones the name suggests; "As named" goes
/// back to those. The preview shows the pick before Done keeps it.
struct NoopLogIconPicker: View {
    struct Target: Identifiable {
        enum Kind { case new, existing(String) }
        let id = UUID()
        let kind: Kind
        let name: String
        let symbol: String?
        let color: String?
    }

    let name: String
    let save: (String?, String?) -> Void
    @State private var symbol: String?
    @State private var color: String?
    @Environment(\.dismiss) private var dismiss

    init(name: String, symbol: String?, color: String?, save: @escaping (String?, String?) -> Void) {
        self.name = name
        self.save = save
        _symbol = State(initialValue: symbol)
        _color = State(initialValue: color)
    }

    static let groups: [(title: String, symbols: [String])] = [
        ("Supplements and care", ["pills.fill", "capsule.fill", "cross.vial.fill", "syringe.fill", "bandage.fill", "cross.case.fill"]),
        ("Food and drink", ["cup.and.saucer.fill", "mug.fill", "wineglass.fill", "waterbottle.fill", "drop.fill",
                            "takeoutbag.and.cup.and.straw.fill", "fork.knife", "carrot.fill", "leaf.fill", "fish.fill",
                            "birthday.cake.fill"]),
        ("Movement", ["figure.walk", "figure.run", "figure.yoga", "figure.strengthtraining.traditional", "dumbbell.fill",
                      "bicycle", "figure.pool.swim", "figure.mind.and.body"]),
        ("Body and mind", ["heart.fill", "brain.head.profile", "lungs.fill", "thermometer.medium", "moon.zzz.fill",
                           "bed.double.fill", "sun.max.fill", "snowflake", "flame.fill"]),
        (String(localized: "Everyday"), ["book.fill", "music.note", "headphones", "iphone", "tv.fill", "gamecontroller.fill", "pawprint.fill",
                      "person.2.fill", "briefcase.fill", "airplane", "car.fill", "star.fill", "sparkles"]),
    ]

    private enum Tab: Hashable { case pictures, symbols }
    @State private var tab: Tab = .pictures
    @State private var query = ""

    private let pictureColumns = Array(repeating: GridItem(.flexible(), spacing: NoopSpace.xs), count: 5)
    private let columns = Array(repeating: GridItem(.flexible(), spacing: NoopSpace.xs), count: 6)
    private var isPicture: Bool { symbol.map(LogCatalog.isPicture) ?? false }
    /// What shows when nothing is picked: the picture the name earns, else its symbol.
    private var suggestedPicture: String? {
        LogCatalog.match(forName: name)?.picture ?? NoopFoodEmoji.icon(name)
    }
    private var shownSymbol: String { symbol.flatMap { LogCatalog.isPicture($0) ? nil : $0 } ?? LogCatalog.symbol(forName: name) }
    private var shownPicture: String? { symbol == nil ? suggestedPicture : (isPicture ? symbol : nil) }
    private var shownTint: Color { NoopLogPalette.tint(color, name: name) }

    /// Pictures whose words meet the search, or the entry's name while the search is empty.
    private var matches: [String] {
        let typed = query.trimmingCharacters(in: .whitespaces).lowercased()
        let source = typed.isEmpty ? name.lowercased() : typed
        let terms = source.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count >= 3 }
        guard !terms.isEmpty else { return [] }
        var found: [String] = suggestedPicture.map { typed.isEmpty ? [$0] : [] } ?? []
        for group in NoopLogPictures.Group.allCases {
            for picture in NoopLogPictures.byGroup[group] ?? [] where !found.contains(picture) {
                let words = NoopLogPictures.words(picture)
                if terms.contains(where: { term in
                    words.split(separator: " ").contains { $0.hasPrefix(term) || (term.count >= 4 && term.hasPrefix($0) && $0.count >= 4) }
                }) { found.append(picture) }
            }
        }
        return found
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                preview
                search
                NoopTabs(options: [(String(localized: "Pictures"), Tab.pictures), (String(localized: "Symbols"), Tab.symbols)],
                         selection: $tab)
                if tab == .pictures { pictures } else { symbols }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.m)
            .padding(.bottom, NoopSpace.xl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .noopSheetHeader {
            NoopSheetHeader(title: "Icon", closeLabel: "Cancel", close: { dismiss() }) {
                NoopSheetAction(title: "Done") { save(symbol, color) }
            }
        }
        .background(NoopCanvasFill())
        .sensoryFeedback(.selection, trigger: "\(symbol ?? "")|\(color ?? "")")
        .onAppear { if isPicture == false, symbol != nil { tab = .symbols } }
    }

    // MARK: Parts

    /// The entry as it will look, and the way back to what its name suggests.
    private var preview: some View {
        HStack(spacing: NoopSpace.m) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(shownPicture == nil ? shownTint.opacity(0.16) : Color.white.opacity(0.07))
                if let shownPicture {
                    Image(shownPicture).resizable().interpolation(.high).scaledToFit().padding(10)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                        .id(shownPicture)
                } else {
                    Image(systemName: shownSymbol)
                        .font(.system(size: 34))
                        .foregroundStyle(shownTint)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 84, height: 84)
            .animation(.spring(duration: 0.35, bounce: 0.25), value: shownPicture)
            VStack(alignment: .leading, spacing: 3) {
                Text(name.isEmpty ? "Your entry" : name)
                    .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(2)
                if symbol != nil || color != nil {
                    Button("As named") { noopWithAnimation(NoopMotion.swap) { symbol = nil; color = nil } }
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.blueLight)
                } else {
                    Text("Suggested from the name")
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
    }

    private var search: some View {
        HStack(spacing: NoopSpace.xs) {
            Image(systemName: "magnifyingglass").foregroundStyle(NoopQuietInk())
            TextField(tab == .pictures ? "Search 388 pictures" : "Search symbols", text: $query)
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(NoopQuietInk())
                }
                .buttonStyle(NoopPlainHitStyle())
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, NoopSpace.m)
        .frame(minHeight: 44)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
    }

    @ViewBuilder
    private var pictures: some View {
        let found = matches
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            if found.isEmpty {
                Text("No picture for \u{201C}\(query)\u{201D}. Try another word, or pick a symbol.")
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
            } else {
                pictureSection(String(localized: "\(found.count) found"), found)
            }
        } else {
            if !found.isEmpty { pictureSection(String(localized: "For \u{201C}\(name)\u{201D}"), Array(found.prefix(10))) }
            ForEach(NoopLogPictures.Group.allCases) { group in
                let list = NoopLogPictures.byGroup[group] ?? []
                pictureSection("\(group.title) \u{00B7} \(list.count)", list)
            }
        }
    }

    private func pictureSection(_ title: String, _ list: [String]) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel(title)
            LazyVGrid(columns: pictureColumns, spacing: NoopSpace.xs) {
                ForEach(list, id: \.self) { pictureCell($0) }
            }
        }
    }

    private func pictureCell(_ picture: String) -> some View {
        let isSelected = picture == symbol
        return Button {
            noopWithAnimation(.spring(duration: 0.3, bounce: 0.2)) { symbol = picture }
        } label: {
            Image(picture).resizable().interpolation(.high).scaledToFit()
                .padding(8)
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .background(isSelected ? AnyShapeStyle(NoopHTMLColor.warm.opacity(0.18)) : AnyShapeStyle(NoopThemeFill()),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isSelected ? NoopHTMLColor.warm : Color.clear, lineWidth: 2))
                .scaleEffect(isSelected ? 1.04 : 1)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(NoopLogPictures.words(picture))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var symbols: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel("Colour")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: NoopSpace.xs) {
                    ForEach(NoopLogPalette.colors, id: \.key) { swatch($0) }
                }
                .padding(.vertical, 3)
            }
            .scrollClipDisabled()
        }
        let typed = query.trimmingCharacters(in: .whitespaces).lowercased()
        ForEach(Self.groups, id: \.title) { group in
            let list = typed.isEmpty ? group.symbols : group.symbols.filter { $0.contains(typed) }
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: NoopSpace.s) {
                    NoopSectionLabel(group.title)
                    LazyVGrid(columns: columns, spacing: NoopSpace.xs) {
                        ForEach(list, id: \.self) { cell($0) }
                    }
                }
            }
        }
    }

    private func swatch(_ entry: (key: String, name: String, color: Color)) -> some View {
        let isSelected = color == entry.key
        return Button {
            noopWithAnimation(NoopMotion.swap) { color = entry.key }
        } label: {
            Circle()
                .fill(entry.color)
                .frame(width: 34, height: 34)
                .overlay(Circle().strokeBorder(NoopHTMLColor.canvas, lineWidth: isSelected ? 3 : 0))
                .overlay(Circle().strokeBorder(Color.white, lineWidth: isSelected ? 2 : 0).padding(-3))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(entry.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func cell(_ value: String) -> some View {
        let isSelected = value == symbol
        return Button {
            noopWithAnimation(NoopMotion.swap) { symbol = value }
        } label: {
            Image(systemName: value)
                .font(.system(size: 20))
                .foregroundStyle(isSelected ? NoopHTMLColor.canvas : shownTint)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(isSelected ? AnyShapeStyle(shownTint) : AnyShapeStyle(NoopThemeFill()),
                            in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(value.replacingOccurrences(of: ".fill", with: "").replacingOccurrences(of: ".", with: " "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
