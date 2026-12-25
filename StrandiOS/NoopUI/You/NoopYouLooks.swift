#if os(iOS)
import Biscuit
import StrandFitness
import SwiftUI

/// Everything the Looks page shows, worked out when something changes.
struct NoopYouLooks: Equatable {
    struct Item: Identifiable, Equatable {
        let look: NoopLook
        let owned: Bool
        let inUse: Bool
        /// Under a locked coat: "100 days".
        var needs: String?
        /// In a locked coat's sheet: "41 of 100 days".
        var progress: String?
        var id: String { look.id }
    }

    struct Group: Identifiable, Equatable {
        let kind: NoopLook.Kind
        let items: [Item]
        /// The plain look in use when none of the others is: None, the body age colours, the recovery coat.
        var plain: Bool?
        var note: String?
        /// The season's background and those of other seasons already won.
        var seasons: [Item] = []
        var id: NoopLook.Kind { kind }
        var inUse: Item? { (items + seasons).first(where: \.inUse) }
    }

    enum Shown: Hashable { case all, owned, locked }

    /// The looks won by healthy days (`AuraPremium`), on a card of their own.
    var premium: [Item] = []
    var groups: [Group] = []

    func premium(_ filter: Shown) -> [Item] { filter == .all ? premium : premium.filter { $0.owned == (filter == .owned) } }

    func shown(_ filter: Shown) -> [Group] {
        guard filter != .all else { return groups }
        return groups.compactMap { group in
            let keep = { (item: Item) in item.owned == (filter == .owned) }
            let kept = Group(kind: group.kind, items: group.items.filter(keep), plain: filter == .owned ? group.plain : nil,
                             note: filter == .locked ? group.note : nil, seasons: group.seasons.filter(keep))
            return kept.items.isEmpty && kept.seasons.isEmpty && kept.plain == nil ? nil : kept
        }
    }

    /// The painting of the season a day is in, winter from December.
    static func season(on date: Date, calendar: Calendar = .current) -> String {
        AuraRoomStore.seasonScenes[calendar.component(.month, from: date) % 12 / 3]
    }

    /// `chosen` is the app icon just put on: iOS reports a new app icon only a moment later.
    @MainActor static func read(chosen: NoopLook? = nil, now: Date = Date()) -> NoopYouLooks {
        func item(_ look: NoopLook, coat: NoopBiscuitEarnedCoat? = nil) -> Item {
            let owned = look.isOwned, locked = owned ? nil : coat
            return Item(look: look, owned: owned, inUse: chosen.map { $0.kind == look.kind ? $0.id == look.id : look.inUse } ?? look.inUse, needs: locked.map(needs), progress: locked.map(progress))
        }
        let offered = NoopCollectible.offered
        func won(_ kind: NoopCollectible.Kind) -> [Item] { offered.filter { $0.kind == kind }.compactMap { NoopLook.named($0.id) }.map { item($0) } }

        let season = season(on: now)
        let scenes = ["reef", "pines", "lights", "garden", "ridge", "frost", "court", "studio"].map { item(.background($0)) }
        let seasons = ([season] + AuraRoomStore.seasonScenes.filter { $0 != season }).map { item(.background($0)) }.filter { $0.owned || $0.id == season }
        let left = scenes.filter { !$0.owned }.count
        var groups = [Group(kind: .background, items: scenes, plain: AuraRoomStore.shared.equipped.isEmpty, note: backgroundNote(left: left), seasons: seasons)]

        let orbs = won(.orb)
        // No chest gives orbs any more; whoever has one keeps it.
        if !orbs.isEmpty { groups.append(Group(kind: .orb, items: orbs, plain: !orbs.contains(where: \.inUse))) }

        let chests = String(localized: "Found in streak, trophy and quest chests.")
        let flames = (["ember"] + NoopFlameSkin.catalog.map(\.id)).compactMap(NoopLook.named).map { item($0) }
        groups.append(Group(kind: .flame, items: flames, note: flames.allSatisfy(\.owned) ? nil : chests))

        // Four of the icons, the one in use first whatever it is; the rest are on their own page.
        let choice = chosen.flatMap { NoopCollectible.named($0.id)?.iconChoice ?? $0.unlock?.freeIcon } ?? NoopAppIconChoice.current
        let icons = [choice] + [NoopAppIconChoice.frost, .ember, .aurora, .orbMint].filter { $0 != choice }
        groups.append(Group(kind: .icon, items: icons.prefix(4).map { icon in
            let look = NoopLook.named(icon.wonWith ?? "app-icon-\(icon.rawValue)") ?? NoopLook(id: icon.rawValue, kind: .icon, name: icon.rawValue.noopLocalized)
            return Item(look: look, owned: look.isOwned, inUse: icon == choice)
        }))

        let widgets = won(.widget)
        groups.append(Group(kind: .widget, items: widgets, note: widgets.allSatisfy(\.owned) ? String(localized: "Add a won widget from your Home Screen.")
                            : String(localized: "Found in chests. Add a won one from your Home Screen.")))

        if NoopAISwitches.biscuitOn {
            let outfits = won(.face)
            groups.append(Group(kind: .outfit, items: outfits, plain: !outfits.contains(where: \.inUse), note: outfits.allSatisfy(\.owned) ? nil : chests))
            let coats = NoopBiscuitEarnedCoat.allCases.compactMap { coat in
                NoopLook.named("coat-\(coat.rawValue)").map { item($0, coat: coat) }
            }
            groups.append(Group(kind: .coat, items: coats, plain: NoopBiscuitStyle.shared.coat == .recovery,
                                note: coats.allSatisfy(\.owned) ? nil : String(localized: "Ember, Gold and Aurora use your longest wear streak.")))
        }
        return NoopYouLooks(premium: AuraPremium.catalog.compactMap { NoopLook.named($0.id) }.map { item($0) }, groups: groups)
    }

    @MainActor private static func needs(_ coat: NoopBiscuitEarnedCoat) -> String {
        coat == .toasted ? String(localized: "\(coat.need) pokes") : String(localized: "\(coat.need) days")
    }

    @MainActor private static func progress(_ coat: NoopBiscuitEarnedCoat) -> String {
        coat == .toasted ? String(localized: "\(coat.count) of \(coat.need) pokes") : String(localized: "\(coat.count) of \(coat.need) days")
    }

    @MainActor private static func backgroundNote(left: Int) -> String {
        if AuraRewards.shared.waiting.contains(where: { if case .gift = $0 { true } else { false } }) { return String(localized: "A chest is waiting") }
        if left == 0 { return String(localized: "All 8 backgrounds won") }
        let stamps = NoopGoalsStore.shared.focusWinCount
        let more = NoopYouChallenge.nextChest(after: stamps) - stamps
        if left == 1 { return more == 1 ? String(localized: "One more focus stamp brings the last background.") : String(localized: "\(more) more focus stamps bring the last background.") }
        return more == 1 ? String(localized: "One more focus stamp to choose between two backgrounds.")
            : String(localized: "\(more) more focus stamps to choose between two backgrounds.")
    }

    /// The four looks won last, of any kind. What was won before a date was kept comes after what has one.
    static func newest(chests: [RewardChest], claims: [AuraRoomStore.Claim], owned: [String], hidden: (NoopLook) -> Bool) -> [NoopLook] {
        var dated = [(id: String, at: Date)]()
        for chest in chests { if case let .item(id)? = chest.reward, let at = chest.openedAt { dated.append((id, at)) } }
        dated += claims.map { ($0.look, $0.at ?? .distantPast) }
        // Equal dates keep the later one in the record first.
        let order = dated.enumerated().sorted { ($0.element.at, $0.offset) > ($1.element.at, $1.offset) }.map(\.element.id) + owned.reversed()
        var looks = [NoopLook]()
        for look in order.compactMap(NoopLook.named) where looks.count < 4 && !looks.contains(where: { $0.id == look.id }) && !hidden(look) { looks.append(look) }
        return looks
    }
}

// MARK: - The card

struct NoopYouLooksCard: View {
    let navigation: NoopNavigation
    private let goals = NoopGoalsStore.shared
    private let room = AuraRoomStore.shared
    private let premium = AuraPremium.shared
    @AppStorage(NoopAISwitches.biscuitKey) private var biscuitOn = false
    @State private var newest: [NoopLook]?

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopYouCardHead(title: "Looks") { navigation.push(.youLooks) }
            if let newest {
                if newest.isEmpty {
                    Text("Complete a challenge to earn your first look.").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: NoopSpace.s) {
                        ForEach(newest) { look in
                            NoopLookTile(look: look, height: 72)
                        }
                        ForEach(newest.count..<4, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: newest.map(\.name).formatted(.list(type: .and))))
                }
            }
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                if let active = premium.active, let look = NoopLook.named(active.look) {
                    Text(verbatim: "\(look.name) · \(NoopPremiumWords.left(active))").foregroundStyle(NoopHTMLColor.ink)
                    NoopPremiumLine(fraction: active.fraction)
                    Text(verbatim: NoopPremiumWords.next(active, plan: AuraPremium.named(active.look).flatMap { premium.plan($0, path: active.path) }, week: premium.week))
                        .foregroundStyle(NoopHTMLColor.copy)
                } else {
                    Text("Healthy days bring premium looks.").foregroundStyle(NoopHTMLColor.copy)
                }
            }
            .font(NoopHTMLFont.sans(NoopType.caption)).fixedSize(horizontal: false, vertical: true)
            .padding(.top, NoopSpace.xxs)
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, NoopSpace.cardPadding).padding(.top, NoopSpace.xs).padding(.bottom, NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
        .contentShape(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .onTapGesture { navigation.push(.youLooks) }
        .onChange(of: goals.owned, initial: true) { _, _ in read() }
        .onChange(of: room.owned) { _, _ in read() }
        .onChange(of: biscuitOn) { _, _ in read() }
    }

    private func read() {
        newest = NoopYouLooks.newest(chests: goals.chests, claims: room.claims, owned: goals.owned) { $0.kind == .outfit && !biscuitOn }
    }
}

/// A look's rounded square.
struct NoopLookTile: View {
    let look: NoopLook
    var height: CGFloat = 72
    var size: CGFloat = 46

    var body: some View {
        ZStack { NoopLookPicture(look: look, size: size) }
            .frame(maxWidth: .infinity).frame(height: height)
            .background(Color.black.opacity(0.22))
            .clipShape(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
    }
}

// MARK: - The page

struct NoopYouLooksPage: View {
    let navigation: NoopNavigation
    private let goals = NoopGoalsStore.shared
    private let room = AuraRoomStore.shared
    @Environment(Repository.self) private var repo
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    @AppStorage(NoopAISwitches.biscuitKey) private var biscuitOn = false
    @State private var looks = NoopYouLooks()
    @State private var filter = NoopYouLooks.Shown.all
    @State private var opened: NoopYouLooks.Item?
    @State private var chosen: NoopLook?
    @State private var reward: AuraRewards.Waiting?
    @State private var after: NoopLookSheet.After?
    @State private var challenge = false

    var body: some View {
        NoopScreen(topInset: 56) {
            VStack(alignment: .leading, spacing: NoopSpace.cardGap) {
                NoopBackHeader(label: navigation.previousScreenTitle ?? "You", title: "Looks") { navigation.back(or: .youPage) }
                NoopTabs(options: [(String(localized: "All"), .all), (String(localized: "Owned"), .owned), (String(localized: "Locked"), .locked)], selection: $filter)
                    .environment(\.noopAccent, .of(NoopHTMLColor.inkSoft))
                    .padding(.bottom, NoopSpace.xxs)
                if !looks.premium(filter).isEmpty {
                    NoopPremiumCard(items: looks.premium(filter)) { opened = $0 }.noopThemeCards(theme, .night, neon: .bedtime)
                }
                ForEach(looks.shown(filter)) { group in
                    NoopLookGroupCard(group: group, plainTapped: { plain(group.kind) }, open: { opened = $0 },
                                      note: noteAction(group), allIcons: { chosen = nil; navigation.push(.appIcon) })
                        .noopThemeCards(theme, topic(group.kind).0, neon: topic(group.kind).1)
                }
                if filter == .all { themeRow.noopThemeCards(theme, .night, neon: .journal) }
            }
            .noopAnimation(NoopMotion.swap, value: filter)
        }
        .onAppear { read() }
        .noopFrontTask(id: repo.refreshSeq) { await AuraPremium.shared.refresh(repo: repo, asked: true) }
        .onChange(of: goals.owned) { _, _ in read() }
        .onChange(of: room.owned) { _, _ in read() }
        .onChange(of: biscuitOn) { _, _ in read() }
        .sheet(item: $opened, onDismiss: followUp) { item in
            NoopLookSheet(item: item) { after = $0; opened = nil }
                .noopFloatingSheet(height: !item.owned && AuraPremium.named(item.id) != nil && !room.premiumWaiting.contains(where: { $0.id == item.id }) ? 560 : 470)
        }
        .sheet(isPresented: $challenge) { NoopYouChallengeSheet { challenge = false }.noopSheet() }
        .fullScreenCover(item: $reward, onDismiss: { chosen = nil; read() }) { waiting in NoopRewardsCover(first: waiting) { reward = nil } }
    }

    private func read() { looks = NoopYouLooks.read(chosen: chosen) }

    /// A sheet's button does its work once the sheet is away, so nothing opens over a closing sheet.
    private func followUp() {
        defer { after = nil }
        switch after {
        case let .use(look):
            look.use()
            chosen = look.kind == .icon ? look : nil
            NoopHaptics.play(.settle)
            read()
        case .bare:
            room.wear(strap: "")
            NoopHaptics.play(.settle)
            read()
        case .challenge: challenge = true
        case .chest: reward = AuraRewards.shared.waiting.first
        case .trophies: navigation.push(.youTrophies)
        case nil: break
        }
    }

    private func plain(_ kind: NoopLook.Kind) {
        switch kind {
        case .background: room.equip("")
        case .orb: UserDefaults.standard.set("", forKey: NoopOrbSkin.storageKey)
        case .outfit:
            UserDefaults.standard.set("", forKey: NoopCollectible.faceKey)
            NoopCompanionPublish.publish(trainedToday: false)
        case .coat: NoopBiscuitStyle.shared.coat = .recovery
        case .flame, .icon, .widget, .strap: return
        }
        NoopHaptics.play(.settle)
        read()
    }

    private func noteAction(_ group: NoopYouLooks.Group) -> (() -> Void)? {
        guard group.kind == .background, let gift = AuraRewards.shared.waiting.first(where: { if case .gift = $0 { true } else { false } }) else { return nil }
        return { reward = gift }
    }

    private func topic(_ kind: NoopLook.Kind) -> (NoopGlowTopic, NeonTopic) {
        switch kind {
        case .background: (.night, .bedtime)
        case .orb: (.body, .vitals)
        case .flame: (.move, .energy)
        case .icon, .widget: (.energy, .journal)
        case .outfit, .coat, .strap: (.move, .workout)
        }
    }

    private var themeRow: some View {
        NoopYouLinkCard(title: "Theme", value: (NoopTheme.all.first { $0.family == theme }?.title ?? "Aura").noopLocalized) {
            navigation.push(.settingsLook)
        }
    }
}

/// One kind of look: its name with what is in use, the plain look first, the tiles and how the others are won.
private struct NoopLookGroupCard: View {
    let group: NoopYouLooks.Group
    let plainTapped: () -> Void
    let open: (NoopYouLooks.Item) -> Void
    let note: (() -> Void)?
    let allIcons: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var title: LocalizedStringKey {
        switch group.kind {
        case .background: "Today backgrounds"
        case .orb: "Orbs"
        case .flame: "Flames"
        case .icon: "App icons"
        case .widget: "Widgets"
        case .outfit: "Biscuit on your widget"
        case .coat: "Biscuit's coats"
        case .strap: "Strap weave"
        }
    }

    private var columns: Int {
        if typeSize.isAccessibilitySize { return 2 }
        return switch group.kind {
        case .widget: 2
        case .orb: 3
        case .flame: 5
        default: 4
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
                Text(title).font(NoopHTMLFont.outfit(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let used = group.inUse {
                    HStack(spacing: NoopSpace.xxs) {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).accessibilityHidden(true)
                        Text("\(used.look.name) in use").multilineTextAlignment(.trailing)
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopYouColor.good)
                }
            }
            if let plain = group.plain { plainRow(plain) }
            if !group.items.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: NoopSpace.xs, alignment: .top), count: columns), spacing: NoopSpace.s) {
                    ForEach(group.items) { tile($0) }
                }
            }
            if group.kind == .icon { icons } else if let words = group.note { noteRow(words) }
            if !group.seasons.isEmpty { seasons }
        }
        .padding(NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
    }

    private func plainRow(_ on: Bool) -> some View {
        Button { if !on { plainTapped() } } label: {
            HStack(spacing: NoopSpace.s) {
                ZStack { plainPicture }
                    .frame(width: 84, height: 48)
                    .background(Color.black.opacity(0.22))
                    .clipShape(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                    .overlay(ring(on))
                    .overlay(alignment: .topTrailing) { if on { check } }
                Text(plainName).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(on ? NoopYouColor.good : NoopHTMLColor.ink)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var plainName: LocalizedStringKey {
        switch group.kind {
        case .orb: "Follows your body age"
        case .coat: "Recovery"
        default: "None"
        }
    }

    @ViewBuilder private var plainPicture: some View {
        switch group.kind {
        case .orb:
            Circle().fill(LinearGradient(colors: [Color(hex: 0x8FE5AC), Color(hex: 0x639ED0)], startPoint: .top, endPoint: .bottom)).frame(width: 32, height: 32)
        case .coat:
            BiscuitStillView(mood: .happy, eyes: NoopBiscuitStyle.shared.eyes).frame(width: 38, height: 38)
        default:
            Image(systemName: "nosign").font(.system(size: 22, weight: .regular)).foregroundStyle(Color(hex: 0xBFD3D4))
        }
    }

    private var check: some View {
        Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Color(hex: 0x10342B))
            .frame(width: 20, height: 20).background(Color(hex: 0x96EFD2), in: Circle()).padding(5)
            .accessibilityHidden(true)
    }

    private func ring(_ on: Bool) -> some View {
        RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
            .strokeBorder(on ? Color(hex: 0x90E9CE) : .white.opacity(0.1), lineWidth: on ? 1.5 : 0.5)
    }

    private func tile(_ item: NoopYouLooks.Item) -> some View {
        Button { open(item) } label: {
            VStack(spacing: NoopSpace.xxs) {
                NoopLookTile(look: item.look, height: group.kind == .widget ? 96 : 72, size: group.kind == .flame ? 40 : group.kind == .widget ? 72 : 48)
                    .saturation(item.owned ? 1 : 0.55).opacity(item.owned ? 1 : 0.6)
                    .overlay(ring(item.inUse))
                    .overlay(alignment: .topTrailing) {
                        if item.inUse { check } else if !item.owned {
                            Image(systemName: "lock.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 20, height: 20).background(Color.black.opacity(0.55), in: Circle()).padding(5)
                                .accessibilityHidden(true)
                        }
                    }
                Text(verbatim: item.look.name).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                    .foregroundStyle(item.inUse ? NoopYouColor.good : item.owned ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
                if let needs = item.needs {
                    Text(verbatim: needs).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy).lineLimit(1).minimumScaleFactor(0.85)
                }
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: item.look.name))
        .accessibilityValue(Text(verbatim: [item.inUse ? String(localized: "In use") : item.owned ? String(localized: "Owned") : String(localized: "Locked"), item.needs]
            .compactMap { $0 }.joined(separator: ", ")))
        .accessibilityAddTraits(item.inUse ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private func noteRow(_ words: String) -> some View {
        let won = group.items.allSatisfy(\.owned)
        let label = HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
            Image(systemName: note != nil ? "gift" : won ? "checkmark" : "lock").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(note != nil ? NoopYouGold.ink : won ? NoopYouColor.good : NoopHTMLColor.copy).accessibilityHidden(true)
            Text(verbatim: words).font(NoopHTMLFont.sans(NoopType.caption, weight: note == nil ? .regular : .semibold))
                .foregroundStyle(note == nil ? NoopHTMLColor.copy : NoopYouGold.ink).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if note != nil { NoopFixedChevron(direction: .right, color: NoopYouGold.ink) }
        }
        if let note {
            Button(action: note) { label.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(NoopHTMLPressStyle())
        } else { label }
    }

    private var icons: some View {
        let count = NoopYouLooks.iconCount
        return Button(action: allIcons) {
            HStack(spacing: NoopSpace.xs) {
                Text("\(count.all) icons · \(count.free) free").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                Spacer(minLength: NoopSpace.xs)
                Text("See all icons").font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.blueLight)
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.blueLight)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
    }

    private var seasons: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Rectangle().fill(NoopHTMLColor.borderStrong).frame(height: 0.5)
            Text("Seasonal backgrounds").font(NoopHTMLFont.outfit(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
            ForEach(group.seasons) { item in
                Button { open(item) } label: {
                    NoopScenePicture(scene: item.id).frame(height: 104)
                        .overlay(LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .leading, endPoint: .trailing))
                        .overlay {
                            HStack(alignment: .center) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label { Text(Self.season(item.id).0) } icon: { Image(systemName: Self.season(item.id).1).foregroundStyle(Color(hex: 0xC3EEFF)) }
                                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                                    Text(verbatim: item.look.name).font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
                                }
                                .foregroundStyle(.white)
                                Spacer(minLength: NoopSpace.xs)
                                Image(systemName: item.inUse ? "checkmark" : item.owned ? "chevron.right" : "lock.fill")
                                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                            }
                            .padding(.horizontal, NoopSpace.m)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                        .overlay(ring(item.inUse))
                        .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityElement(children: .combine)
                .accessibilityValue(Text(item.inUse ? "In use" : item.owned ? "Owned" : "Locked"))
            }
        }
        .padding(.top, NoopSpace.xxs)
    }

    private static func season(_ scene: String) -> (LocalizedStringKey, String) {
        switch scene {
        case "spring": ("Spring", "leaf")
        case "summer": ("Summer", "sun.max")
        case "autumn": ("Autumn", "wind")
        default: ("Winter", "snowflake")
        }
    }
}

extension NoopYouLooks {
    /// The icon choices this wearer sees, and how many everyone has.
    @MainActor static var iconCount: (all: Int, free: Int) {
        let all = NoopAppIconChoice.allCases.filter { $0 != .crema || NoopSupportPrompt.isSupporter || NoopGoalsStore.shared.owned.contains("icon-crema") }
        return (all.count, all.filter { $0.wonWith == nil }.count)
    }
}

// MARK: - One look

/// The one sheet of a look: owned, it is put on here; locked, it says how it is won and goes there.
struct NoopLookSheet: View {
    /// `bare` gives the strap its own weave back.
    enum After: Equatable { case use(NoopLook), bare, challenge, chest, trophies }

    let item: NoopYouLooks.Item
    let act: (After?) -> Void
    @State private var path: LookChallenge.Path

    init(item: NoopYouLooks.Item, act: @escaping (After?) -> Void) {
        self.item = item
        self.act = act
        let begun = AuraPremium.shared.progress.first { $0.look == item.id }?.path
        _path = State(initialValue: begun ?? AuraPremium.suggested(item.id))
    }

    /// A premium look still to be won.
    private var premium: PremiumLook? { item.owned ? nil : AuraPremium.named(look.id) }
    private var won: Bool { AuraRoomStore.shared.premiumWaiting.contains { $0.id == look.id } }

    private var look: NoopLook { item.look }
    private var season: Bool { AuraRoomStore.seasonScenes.contains(look.id) }

    var body: some View {
        VStack(spacing: NoopSpace.m) {
            NoopSheetHeader(title: look.name) { act(nil) }.padding(.top, NoopSpace.m)
            // Scrolls only with text larger than the sheet.
            ScrollView {
                VStack(spacing: NoopSpace.m) {
                    NoopLookHero(look: look, owned: item.owned)
                    VStack(spacing: NoopSpace.xxs) {
                        HStack(spacing: NoopSpace.xs) {
                            Text(verbatim: look.kindTitle).foregroundStyle(NoopHTMLColor.ink)
                            if let rarity = look.unlock?.rarity ?? AuraPremium.named(look.id)?.rarity {
                                Text(verbatim: "· \(rarity.label)").foregroundStyle(rarity.color)
                            }
                        }
                        .font(NoopHTMLFont.outfit(NoopType.body, weight: .semibold))
                        if premium == nil {
                            Text(verbatim: item.owned ? look.place : how).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        }
                        if let progress = item.progress {
                            Text(verbatim: progress).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
                        }
                        if item.owned, look.kind != .coat, let line = look.unlock?.line, !line.isEmpty {
                            Text(verbatim: line).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        }
                    }
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    if let premium, !won { NoopPremiumAsk(look: premium, path: $path) }
                }
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            button.noopGoldButton()
        }
        .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.m)
    }

    @ViewBuilder private var button: some View {
        if item.owned {
            if look.kind == .strap, item.inUse { NoopActionButton(title: "Use the strap's own") { act(.bare) } }
            else if look.canUse { NoopActionButton(title: item.inUse ? "In use" : "Use it", enabled: !item.inUse) { act(.use(look)) } }
        } else if let premium {
            let progress = AuraPremium.shared.progress.first { $0.look == premium.id }
            if won { NoopActionButton(title: "Open chest") { act(.chest) } }
            else if progress?.isActive == true, progress?.path == path { NoopActionButton(title: "You're on it", enabled: false) {} }
            else {
                NoopActionButton(title: progress == nil ? "Start" : "Continue", enabled: AuraPremium.shared.evidence != nil) {
                    AuraPremium.shared.pick(premium, path: path)
                    NoopHaptics.play(.settle)
                }
            }
        } else if look.kind != .coat {
            if AuraRewards.shared.waitingCount > 0 { NoopActionButton(title: "Open chest") { act(.chest) } }
            // With medals off the trophies stay out of sight; the quests' chest holds these looks too.
            else if look.kind == .background || !ProgressMedals.shown() { NoopActionButton(title: "See the weekly challenge") { act(.challenge) } }
            else { NoopActionButton(title: "See all trophies") { act(.trophies) } }
        }
    }

    /// How a locked look is won.
    private var how: String {
        switch look.kind {
        case .background:
            season ? String(localized: "The first weekly focus you finish in a season brings its background.")
                : String(localized: "Each weekly chest offers two backgrounds you do not have yet.")
        case .coat: look.unlock?.line ?? ""
        case .strap: ""
        default: String(localized: "Found in streak, trophy and quest chests.")
        }
    }
}
#endif
