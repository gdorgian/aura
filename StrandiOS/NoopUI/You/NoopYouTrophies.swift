#if os(iOS)
import StrandFitness
import SwiftUI

/// Every medal in one list: trophies and sports, one entry per design at its highest tier.
struct NoopYouTrophies: Equatable {
    struct Item: Identifiable, Equatable {
        let subject: NoopTrophySubject
        /// 0 while nothing is held.
        let tier: Int
        let earned: Date?
        /// A rare trophy shows itself only once it is earned.
        let hidden: Bool
        let family: Trophy.Family?
        var id: String { subject.id }
        var isRare: Bool { family == .rare }
    }

    /// The chips over the list. A sport's medals are one area.
    enum Area: Hashable {
        case all, sports, family(Trophy.Family)

        var name: String {
            switch self {
            case .all: String(localized: "All")
            case .sports: String(localized: "Sports")
            case let .family(f): NoopTrophyLook.area(f)
            }
        }
    }

    /// Newest first.
    var held: [Item] = []
    /// The nearest to its first tier first, then the hidden ones.
    var ahead: [Item] = []
    /// Sports with no medal yet.
    var sports: [AuraSportMedals.Sport] = []

    var isEmpty: Bool { held.isEmpty && ahead.isEmpty }
    var rare: Int { held.filter(\.isRare).count }
    /// The four on You. What is private stays off it.
    var newest: [Item] { Array(held.lazy.filter { !$0.subject.isPrivate }.prefix(4)) }
    var areas: [Area] {
        let present = Set((held + ahead).compactMap(\.family))
        let order: [Trophy.Family] = [.rest, .effort, .training, .wear, .logging, .records, .fitness, .firsts, .rare]
        return [.all, .sports] + order.filter(present.contains).map(Area.family)
    }

    func items(_ area: Area) -> (held: [Item], ahead: [Item]) {
        switch area {
        case .all: (held, ahead)
        case .sports: (held.filter { $0.family == nil }, [])
        case let .family(f): (held.filter { $0.family == f }, ahead.filter { $0.family == f })
        }
    }

    init() {}

    init(trophies: [TrophyProgress], sports medals: [AuraSportMedals.Progress]) {
        var held = medals.map { Item(subject: .sport($0), tier: $0.tier, earned: $0.crossed.last, hidden: false, family: nil) }
        var ahead: [(Item, Double)] = []
        for p in trophies {
            let family = p.trophy.family
            if p.tier > 0 {
                held.append(Item(subject: .trophy(p), tier: p.tier, earned: p.crossed.last, hidden: false, family: family))
            } else if p.trophy.id != TrophyCatalog.backAtIt.id || p.value > 0 {
                // Back at It is about a streak that starts again: before a break there is nothing to come back from.
                let rare = family == .rare
                ahead.append((Item(subject: .trophy(p), tier: 0, earned: nil, hidden: rare, family: family), rare ? -1 : p.toNext ?? 0))
            }
        }
        self.held = held.sorted { ($0.earned ?? .distantPast, $1.id) > ($1.earned ?? .distantPast, $0.id) }
        self.ahead = ahead.sorted { ($0.1, $1.0.id) > ($1.1, $0.0.id) }.map(\.0)
        let earned = Set(medals.map(\.sport))
        sports = AuraSportMedals.catalog.filter { !$0.isPrivate && !earned.contains($0) }
    }
}

/// Keeps a list of every medal while the view that shows it is up; sorted when the medals change, never in `body`.
private struct NoopYouTrophiesReader: ViewModifier {
    @Binding var list: NoopYouTrophies

    func body(content: Content) -> some View {
        let trophies = NoopProgressSnapshot.current.trophies, sports = NoopProgressStore.shared.sportMedals
        content
            .onChange(of: trophies, initial: true) { _, now in list = NoopYouTrophies(trophies: now, sports: sports) }
            .onChange(of: sports) { _, now in list = NoopYouTrophies(trophies: trophies, sports: now) }
    }
}

/// "9 earned · 2 rare".
private struct NoopYouTrophyCount: View {
    let list: NoopYouTrophies
    var size: CGFloat = NoopType.footnote

    var body: some View {
        HStack(spacing: NoopSpace.xs) {
            Text(list.held.isEmpty ? String(localized: "None earned yet") : String(localized: "\(list.held.count) earned"))
                .foregroundStyle(NoopHTMLColor.copy)
            if list.rare > 0 {
                Text(verbatim: "·").foregroundStyle(NoopQuietInk()).accessibilityHidden(true)
                HStack(spacing: NoopSpace.xxs) {
                    Image(systemName: "diamond").font(.system(size: size * 0.85, weight: .semibold)).accessibilityHidden(true)
                    Text("\(list.rare) rare")
                }
                .foregroundStyle(NoopYouGold.ink)
            }
        }
        .font(NoopHTMLFont.sans(size, weight: .medium)).monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}

/// A title with an arrow, or words, that opens the page behind the card.
struct NoopYouCardHead: View {
    let title: String
    var more: String?
    let open: () -> Void
    @Environment(\.noopRecipe) private var recipe
    /// A theme with a serif sets the card's name in it, in its own colours.
    private var serif: NoopThemeRecipe? { recipe?.figures == .serif ? recipe : nil }

    var body: some View {
        Button(action: open) {
            HStack(spacing: NoopSpace.xs) {
                Text(title.noopLocalized).font(serif != nil ? NoopKitSerif.title(23) : NoopHTMLFont.outfit(NoopType.body, weight: .semibold))
                    .foregroundStyle(serif?.letters ?? NoopHTMLColor.ink)
                Spacer(minLength: NoopSpace.xs)
                if let more {
                    Text(more.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(serif?.action ?? NoopHTMLColor.blueLight)
                }
                NoopChevron()
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - The card

struct NoopYouTrophiesCard: View {
    let navigation: NoopNavigation
    @AppStorage(ProgressMedals.key) private var medalsOn = true
    @State private var list = NoopYouTrophies()
    @State private var opened: NoopTrophySubject?

    var body: some View {
        if medalsOn {
            VStack(alignment: .leading, spacing: 0) {
                NoopYouCardHead(title: "Trophies", more: "See all") { navigation.push(.youTrophies) }
                if !list.isEmpty { NoopYouTrophyCount(list: list) }
                let newest = list.newest
                if !newest.isEmpty {
                    HStack(spacing: NoopSpace.s) {
                        ForEach(newest) { item in
                            Button { opened = item.subject } label: {
                                if let key = item.subject.key(tier: item.tier) { NoopMedalPicture(key: key) }
                            }
                            .buttonStyle(NoopHTMLPressStyle())
                            .frame(maxWidth: 96)
                            .accessibilityLabel(Text(verbatim: "\(item.subject.name), \(item.subject.tierName(item.tier))"))
                        }
                        // Fewer than four keep their size and stand at the left.
                        ForEach(newest.count..<4, id: \.self) { _ in Color.clear.frame(maxWidth: 96, maxHeight: 1) }
                    }
                    .padding(.top, NoopSpace.m)
                } else if NoopProgressStore.shared.loaded {
                    Text("Wear your band tonight. Your first trophy, First Night, comes with the morning.")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, NoopSpace.xs)
                }
            }
            .padding(.horizontal, NoopSpace.cardPadding).padding(.top, NoopSpace.xs).padding(.bottom, NoopSpace.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(NoopStackSurface(radius: NoopRadius.panel))
            .modifier(NoopYouTrophiesReader(list: $list))
            .sheet(item: $opened) { NoopTrophySheet(subject: $0).noopSheet() }
        }
    }
}

// MARK: - All trophies

struct NoopYouTrophiesPage: View {
    let navigation: NoopNavigation
    @State private var list = NoopYouTrophies()
    @State private var area = NoopYouTrophies.Area.all
    @State private var search = ""
    @State private var opened: NoopTrophySubject?
    @State private var about = false
    @State private var stats = false
    @FocusState private var searching: Bool

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: NoopSpace.s, alignment: .top), count: 3)

    var body: some View {
        NoopScreen(topInset: 56) {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                NoopBackHeader(label: navigation.previousScreenTitle ?? "You", title: "All trophies") { navigation.back(or: .youPage) }
                HStack {
                    NoopYouTrophyCount(list: list, size: NoopType.subhead)
                        .contentShape(Rectangle())
                        // Five taps open the hidden Trophy stats.
                        .onTapGesture(count: 5) { stats = true }
                    Spacer(minLength: NoopSpace.xs)
                    NoopIconButton(systemImage: "info", size: .small, label: "About trophies") { about = true }
                }
                chips
                if area == .sports { finder }
                grid
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .modifier(NoopYouTrophiesReader(list: $list))
        .sheet(item: $opened) { NoopTrophySheet(subject: $0).noopSheet() }
        .sheet(isPresented: $about) { NoopYouTrophyAbout { about = false }.noopFloatingSheet(height: 340) }
        .sheet(isPresented: $stats) { NoopTrophyStats().noopSheet() }
        .onReceive(NoopAutoScroll.shotSheets) { name in
            if name == "trophy" { opened = list.held.first?.subject }
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: NoopSpace.xs) {
                ForEach(list.areas, id: \.self) { a in
                    NoopChip(title: a.name, isOn: a == area) {
                        NoopHaptics.play(.tick)
                        search = ""
                        area = a
                    }
                }
            }
        }
        .scrollClipDisabled()
    }

    private var finder: some View {
        HStack(spacing: NoopSpace.xs) {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy).accessibilityHidden(true)
            TextField("Find a sport", text: $search)
                .focused($searching).submitLabel(.done).autocorrectionDisabled()
                .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
        }
        .padding(.horizontal, NoopSpace.m).frame(minHeight: 44)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
    }

    @ViewBuilder private var grid: some View {
        let items = list.items(area)
        let held = area == .sports ? items.held.filter { found($0.subject.name) } : items.held
        let undone = area == .sports ? list.sports.filter { found($0.name.noopLocalized) } : []
        if list.isEmpty, area != .sports {
            if NoopProgressStore.shared.loaded {
                Text("Wear your band tonight. Your first trophy, First Night, comes with the morning.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            LazyVGrid(columns: Self.columns, spacing: NoopSpace.l) {
                ForEach(held + items.ahead) { item in
                    NoopYouTrophyTile(item: item) { opened = item.subject }.equatable()
                }
            }
            if !undone.isEmpty {
                Text("Record one day to earn the first medal in each sport.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: Self.columns, spacing: NoopSpace.l) {
                    ForEach(undone, id: \.slug) { sport in
                        VStack(spacing: NoopSpace.xs) {
                            if let key = sport.key(tier: 1) { NoopMedalPicture(key: key, held: false).frame(maxWidth: 96) }
                            Text(sport.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                                .multilineTextAlignment(.center)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityValue("Not earned yet")
                    }
                }
            } else if area == .sports, held.isEmpty {
                Text("No matching sports").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            }
        }
    }

    private func found(_ name: String) -> Bool {
        search.trimmingCharacters(in: .whitespaces).isEmpty || name.localizedCaseInsensitiveContains(search.trimmingCharacters(in: .whitespaces))
    }
}

private struct NoopYouTrophyTile: View, Equatable {
    let item: NoopYouTrophies.Item
    let open: () -> Void

    static func == (a: Self, b: Self) -> Bool { a.item == b.item }

    var body: some View {
        Button(action: open) {
            VStack(spacing: NoopSpace.xs) {
                picture.frame(maxWidth: 96)
                HStack(spacing: NoopSpace.xxs) {
                    if item.isRare {
                        Image(systemName: "diamond").font(.system(size: 11, weight: .semibold)).foregroundStyle(NoopYouGold.ink).accessibilityHidden(true)
                    }
                    Text(verbatim: name).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                        .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
                }
                if let under {
                    HStack(spacing: NoopSpace.xxs) {
                        if !item.hidden { Image(systemName: "lock").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true) }
                        Text(verbatim: under).multilineTextAlignment(.center)
                    }
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(item.hidden)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: item.hidden ? String(localized: "Hidden trophy") : name))
        .accessibilityValue(Text(verbatim: under ?? item.subject.tierName(item.tier)))
        .accessibilityAddTraits(item.hidden ? [] : .isButton)
        .accessibilityIdentifier(item.tier > 0 ? "trophy-held" : "trophy")
    }

    private var name: String { item.hidden ? String(localized: "Rare") : item.subject.name }
    private var under: String? {
        item.hidden ? String(localized: "Shows itself when you earn it") : item.tier == 0 ? item.subject.count(toward: 1) : nil
    }

    @ViewBuilder private var picture: some View {
        if case let .trophy(p) = item.subject, item.hidden || p.trophy.isPrivate {
            NoopTrophyLook.medal(p, size: .grid).scaleEffect(0.9).aspectRatio(1, contentMode: .fit)
        } else if let key = item.subject.key(tier: max(1, item.tier)) {
            NoopMedalPicture(key: key, held: item.tier > 0)
        }
    }
}

private struct NoopYouTrophyAbout: View {
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            NoopSheetHeader(title: "About trophies", close: close).padding(.top, NoopSpace.l)
            line("medal", "Each design counts once, at its highest tier. A tier you earn is yours for good.")
            line("shippingbox", "Trophies can pay a chest from Tier II on. Your first sport medal at Tier II brings a background; the others bring no chest.")
            line("diamond", "Rare trophies stay hidden until you earn them.")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, NoopSpace.l)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ symbol: String, _ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(NoopYouGold.ink).frame(width: 22).accessibilityHidden(true)
            Text(words.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
