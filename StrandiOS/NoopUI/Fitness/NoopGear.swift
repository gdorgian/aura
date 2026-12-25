#if os(iOS)
import SwiftUI
import UserNotifications
import WhoopStore

// MARK: - Store

/// Shoes and bikes, and the distance each has carried. A preference-level record kept in UserDefaults: the
/// gear list, which sessions used which gear, and nothing else. Distance is worked out from the sessions.
///
/// A session uses the gear picked for it on its screen; otherwise, a run, walk or ride started after a
/// pair was added falls to that sport's default gear, as long as the gear was not retired by then. Older
/// sessions stay unassigned unless picked, so adding a pair never claims history it did not run.
@MainActor
@Observable
final class NoopGearStore {
    static let shared = NoopGearStore()

    enum Kind: String, Codable, CaseIterable, Identifiable {
        case shoes, bike
        var id: String { rawValue }
        var title: String { self == .shoes ? "Shoes" : "Bike" }
        var symbol: String { self == .shoes ? "shoe.2.fill" : "bicycle" }
    }

    enum Use: String, Codable, CaseIterable, Identifiable {
        case running, walking, cycling
        var id: String { rawValue }
        var title: String {
            switch self {
            case .running: "Running"
            case .walking: "Walking"
            case .cycling: "Cycling"
            }
        }
        static func of(_ sport: String) -> Use? {
            let s = sport.lowercased()
            if s.contains("run") || s.contains("jog") { return .running }
            if s.contains("walk") || s.contains("hik") { return .walking }
            if s.contains("cycl") || s.contains("ride") || s.contains("bik") { return .cycling }
            return nil
        }
    }

    struct Gear: Codable, Identifiable, Equatable {
        var id = UUID()
        var kind: Kind
        var name: String
        /// Distance already on it when added, metres.
        var startM: Double = 0
        /// Replace at this distance, metres; nil for no reminder.
        var limitM: Double?
        var defaults: Set<Use> = []
        var addedAt = Date()
        var retiredAt: Date?
        /// The reminder for reaching the limit has been sent.
        var warned = false
    }

    private(set) var gear: [Gear] = []
    /// Session natural key ("<startTs>|<sport>") → gear id, or the "none" sentinel for "no gear".
    private(set) var picks: [String: String] = [:]
    /// Gear id → metres, from the last read of the sessions.
    private(set) var distance: [UUID: Double] = [:]
    private(set) var sessions: [UUID: Int] = [:]
    private(set) var loaded = false

    static let none = "none"
    private let d = UserDefaults.standard
    private enum K {
        static let gear = "noop.gear.list"
        static let picks = "noop.gear.picks"
    }

    var active: [Gear] { gear.filter { $0.retiredAt == nil } }
    var retired: [Gear] { gear.filter { $0.retiredAt != nil } }

    private init() {
        if let data = d.data(forKey: K.gear), let list = try? JSONDecoder().decode([Gear].self, from: data) { gear = list }
        picks = (d.dictionary(forKey: K.picks) as? [String: String]) ?? [:]
    }

    static func key(_ row: WorkoutRow) -> String { "\(row.startTs)|\(row.sport)" }

    /// The gear a session used: its pick, else its sport's default at the time.
    func gear(for row: WorkoutRow) -> Gear? {
        if let pick = picks[Self.key(row)] {
            return pick == Self.none ? nil : gear.first { $0.id.uuidString == pick }
        }
        guard let use = Use.of(row.sport) else { return nil }
        let date = Date(timeIntervalSince1970: TimeInterval(row.startTs))
        return gear.first { g in
            g.defaults.contains(use) && date >= g.addedAt && (g.retiredAt.map { date < $0 } ?? true)
        }
    }

    func choices(for row: WorkoutRow) -> [Gear] {
        guard let use = Use.of(row.sport) else { return [] }
        let kind: Kind = use == .cycling ? .bike : .shoes
        return active.filter { $0.kind == kind }
    }

    func pick(_ gear: Gear?, for row: WorkoutRow, repo: Repository) {
        picks[Self.key(row)] = gear?.id.uuidString ?? Self.none
        d.set(picks, forKey: K.picks)
        Task { await refresh(repo: repo) }
    }

    func save(_ item: Gear, repo: Repository) {
        var item = item
        item.name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        // A new default for a sport takes it from any other active gear of the same kind.
        for i in gear.indices where gear[i].id != item.id && gear[i].kind == item.kind {
            gear[i].defaults.subtract(item.defaults)
        }
        if let i = gear.firstIndex(where: { $0.id == item.id }) { gear[i] = item } else { gear.append(item) }
        persist()
        Task { await refresh(repo: repo) }
    }

    func retire(_ item: Gear, _ retire: Bool, repo: Repository) {
        guard let i = gear.firstIndex(where: { $0.id == item.id }) else { return }
        gear[i].retiredAt = retire ? Date() : nil
        if retire { gear[i].defaults = [] }
        persist()
        Task { await refresh(repo: repo) }
    }

    func delete(_ item: Gear, repo: Repository) {
        gear.removeAll { $0.id == item.id }
        picks = picks.filter { $0.value != item.id.uuidString }
        d.set(picks, forKey: K.picks)
        persist()
        Task { await refresh(repo: repo) }
    }

    func total(_ g: Gear) -> Double { g.startM + (distance[g.id] ?? 0) }

    func fraction(_ g: Gear) -> Double? {
        guard let limit = g.limitM, limit > 0 else { return nil }
        return total(g) / limit
    }

    /// Re-add every session's distance to the gear it used, then remind once for any pair at its limit.
    func refresh(repo: Repository) async {
        let rows = await NoopWorkoutList.rows(repo)
        var meters: [UUID: Double] = [:], counts: [UUID: Int] = [:]
        for row in rows {
            guard let g = gear(for: row), let m = row.distanceM, m > 0 else { continue }
            meters[g.id, default: 0] += m
            counts[g.id, default: 0] += 1
        }
        distance = meters
        sessions = counts
        loaded = true
        await remindIfWorn()
    }

    private func remindIfWorn() async {
        var changed = false
        for i in gear.indices where gear[i].retiredAt == nil && !gear[i].warned {
            guard let limit = gear[i].limitM, total(gear[i]) >= limit else { continue }
            gear[i].warned = true
            changed = true
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .authorized else { continue }
            let content = UNMutableNotificationContent()
            let done = Int(NoopDistance.value(total(gear[i])).rounded()), set = Int(NoopDistance.value(limit).rounded())
            content.title = gear[i].kind == .shoes ? String(localized: "Time for a new pair?") : String(localized: "Time for a service?")
            content.opens("fitness")
            content.body = switch (gear[i].kind == .shoes, NoopDistance.miles) {
            case (true, false): String(localized: "\(gear[i].name) have run \(done) km, past the \(set) km you set.")
            case (false, false): String(localized: "\(gear[i].name) has ridden \(done) km, past the \(set) km you set.")
            case (true, true): String(localized: "\(gear[i].name) have run \(done) mi, past the \(set) mi you set.")
            case (false, true): String(localized: "\(gear[i].name) has ridden \(done) mi, past the \(set) mi you set.")
            }
            try? await center.add(UNNotificationRequest(identifier: "noop.gear.\(gear[i].id.uuidString)",
                                                        content: content, trigger: nil))
        }
        if changed { persist() }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(gear) { d.set(data, forKey: K.gear) }
    }
}

// MARK: - Text

enum NoopGearText {
    static func distance(_ m: Double, imperial: Bool) -> String {
        let v = imperial ? m / 1609.344 : m / 1000
        let unit = imperial ? "mi" : "km"
        return v >= 10 ? "\(Int(v.rounded()).formatted()) \(unit)" : String(format: "%.1f \(unit)", locale: AppLanguage.activeLocale, v)
    }

    /// Blue while fresh, warm from 80 % of its distance, amber once at or past it.
    static func tone(_ fraction: Double?) -> Color {
        guard let f = fraction else { return NoopHTMLColor.blueLight }
        return f >= 1 ? NoopHTMLColor.amber : f >= 0.8 ? NoopHTMLColor.warm : NoopHTMLColor.blueLight
    }
}

// MARK: - Fitness section

/// The Fitness page's "Gear" section: one card per pair or bike with the distance it has carried against
/// the distance to replace it at, and Add gear.
struct NoopFitnessGearSection: View {
    @Environment(Repository.self) private var repo
    private let store = NoopGearStore.shared
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    @State private var editing: NoopGearStore.Gear?
    @State private var showRetired = false

    private var imperial: Bool {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceSystemRaw) == .imperial
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.active.isEmpty {
                Button { editing = NoopGearStore.Gear(kind: .shoes, name: "", limitM: 700_000, defaults: [.running]) } label: {
                    HStack(spacing: 13) {
                        Image(systemName: "shoe.2.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.blueLight)
                            .frame(width: 44, height: 44)
                            .background(NoopHTMLColor.blueLight.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Add your shoes or bike")
                                .noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            Text("Each run, walk or ride adds its distance, and Aura says when a pair is worn out.")
                                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "plus").font(.system(size: 14, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                    }
                    .padding(16)
                    .modifier(NoopFitnessDashed())
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
            } else {
                ForEach(store.active) { g in
                    Button { editing = g } label: { NoopGearCard(gear: g, imperial: imperial) }
                        .buttonStyle(NoopHTMLPressStyle())
                }
                HStack {
                    NoopActionButton(title: "Add gear", systemImage: "plus", variant: .plain, size: .small, fullWidth: false) {
                        editing = NoopGearStore.Gear(kind: .shoes, name: "", limitM: 700_000,
                                                     defaults: store.active.contains { $0.defaults.contains(.running) } ? [] : [.running])
                    }
                    Spacer()
                    if !store.retired.isEmpty {
                        NoopActionButton(title: showRetired ? String(localized: "Hide retired") : String(localized: "Retired (\(store.retired.count))"),
                                         variant: .plain, size: .small, fullWidth: false) {
                            noopWithAnimation(NoopMotion.swap) { showRetired.toggle() }
                        }
                    }
                }
            }
            if showRetired {
                ForEach(store.retired) { g in
                    Button { editing = g } label: { NoopGearCard(gear: g, imperial: imperial).opacity(0.55) }
                        .buttonStyle(NoopHTMLPressStyle())
                        .transition(.opacity)
                }
            }
        }
        .padding(.bottom, 22)
        .task {
            await store.refresh(repo: repo)
        }
        .sheet(item: $editing) { g in NoopGearSheet(gear: g, isNew: !store.gear.contains { $0.id == g.id }).noopSheet() }
    }
}

/// One pair or bike: its figure, name, what it's the default for, the distance carried and, when it has a
/// replace distance, a thin bar towards it that warms as the pair wears.
struct NoopGearCard: View {
    let gear: NoopGearStore.Gear
    let imperial: Bool
    private let store = NoopGearStore.shared

    var body: some View {
        let fraction = store.fraction(gear)
        let tone = NoopGearText.tone(fraction)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 13) {
                Image(systemName: gear.kind.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tone)
                    .frame(width: 44, height: 44)
                    .background(tone.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text((gear.name.isEmpty ? gear.kind.title : gear.name).noopLocalized)
                        .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Text(subtitle.noopLocalized)
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 8)
                if let f = fraction, f >= 1, gear.retiredAt == nil {
                    Text(gear.kind == .shoes ? "Time to replace" : "Service due")
                        .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.amber)
                        .padding(.horizontal, 9).frame(minHeight: 24)
                        .background(NoopHTMLColor.amber.opacity(0.14), in: Capsule())
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(NoopGearText.distance(store.total(gear), imperial: imperial))
                    .noopCardFont(.outfit(NoopType.title3))
                    .foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: store.total(gear)))
                if let limit = gear.limitM {
                    Text("of \(NoopGearText.distance(limit, imperial: imperial))")
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                Spacer()
                if let f = fraction, f < 1, let limit = gear.limitM {
                    Text("\(NoopGearText.distance(limit - store.total(gear), imperial: imperial)) left")
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(.noopCardFaint)
                        .monospacedDigit()
                }
            }
            if let f = fraction {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.07))
                        Capsule().fill(tone).frame(width: max(6, geo.size.width * min(1, f)))
                    }
                }
                .frame(height: 6)
                .noopAnimation(.smooth(duration: 0.5), value: f)
            }
        }
        .padding(16)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText.noopLocalized)
        .accessibilityAddTraits(.isButton)
    }

    private var subtitle: String {
        if let retired = gear.retiredAt { return "Retired " + retired.formatted(.dateTime.month(.abbreviated).year()) }
        let count = store.sessions[gear.id] ?? 0
        let uses = gear.defaults.sorted { $0.rawValue < $1.rawValue }.map { $0.title.lowercased() }
        let sessions = count == 0 ? String(localized: "No sessions yet") : count == 1 ? String(localized: "1 session") : String(localized: "\(count) sessions")
        return uses.isEmpty ? sessions : String(localized: "\(sessions) · default for \(uses.formatted(.list(type: .and).locale(AppLanguage.activeLocale)))")
    }

    private var accessibilityText: String {
        var line = "\(gear.name.isEmpty ? gear.kind.title : gear.name), \(NoopGearText.distance(store.total(gear), imperial: imperial))"
        if let limit = gear.limitM { line += String(localized: " of \(NoopGearText.distance(limit, imperial: imperial))") }
        return line
    }
}

// MARK: - Add and edit

struct NoopGearSheet: View {
    @State var gear: NoopGearStore.Gear
    let isNew: Bool
    @Environment(Repository.self) private var repo
    @Environment(\.dismiss) private var dismiss
    private let store = NoopGearStore.shared
    /// In the wearer's distance unit, like the limit below.
    @State private var startDistance: Double = 0
    @State private var hasLimit = true
    @State private var limitDistance: Double = 700
    @State private var confirmDelete = false
    @FocusState private var nameFocused: Bool

    private var limitRange: ClosedRange<Double> {
        switch (gear.kind == .shoes, NoopDistance.miles) {
        case (true, false): 300...1200
        case (true, true): 200...750
        case (false, false): 1000...10000
        case (false, true): 500...6000
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                HStack(spacing: 8) {
                    ForEach(NoopGearStore.Kind.allCases) { k in
                        NoopChip(title: k.title, systemImage: k.symbol, isOn: gear.kind == k, size: .medium) {
                            noopWithAnimation(NoopMotion.swap) {
                                gear.kind = k
                                gear.defaults = k == .bike ? [.cycling] : [.running]
                                hasLimit = k == .shoes
                            }
                        }
                    }
                }

                field("Name") {
                    TextField(gear.kind == .shoes ? "Pegasus 41" : "Road bike", text: $gear.name)
                        .font(NoopHTMLFont.sans(NoopType.subhead))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .focused($nameFocused)
                        .submitLabel(.done)
                }

                field(gear.kind == .shoes ? "Distance already on them" : "Distance already on it") {
                    HStack {
                        TextField("0", value: $startDistance, format: .number.precision(.fractionLength(0...1)))
                            .keyboardType(.decimalPad)
                            .font(NoopHTMLFont.sans(NoopType.subhead))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text(NoopDistance.unit).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.copy)
                    }
                }

                VStack(alignment: .leading, spacing: NoopSpace.s) {
                    NoopToggleRow(title: gear.kind == .shoes ? "Remind me to replace them" : "Remind me to service it",
                                  subtitle: gear.kind == .shoes ? (NoopDistance.miles ? "Most running shoes are worn out between 300 and 550 miles." : "Most running shoes are worn out between 500 and 900 km.") : nil,
                                  isOn: $hasLimit)
                    if hasLimit {
                        HStack {
                            Text("At").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                            Slider(value: $limitDistance, in: limitRange,
                                   step: (gear.kind == .shoes ? 50 : 500) / (NoopDistance.miles ? 2 : 1))
                                .tint(NoopHTMLColor.blueLight)
                            Text(NoopDistance.text(limitDistance * NoopDistance.metres, decimals: 0))
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                                .monospacedDigit()
                                .frame(minWidth: 76, alignment: .trailing)
                                .contentTransition(.numericText(value: limitDistance))
                        }
                        .sensoryFeedback(.selection, trigger: limitDistance)
                        .transition(.opacity)
                    }
                }
                .padding(NoopSpace.m)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))

                VStack(alignment: .leading, spacing: NoopSpace.s) {
                    NoopSectionLabel("Use by default for")
                    HStack(spacing: 8) {
                        ForEach(gear.kind == .bike ? [NoopGearStore.Use.cycling] : [.running, .walking]) { u in
                            NoopChip(title: u.title, isOn: gear.defaults.contains(u)) {
                                noopWithAnimation(NoopMotion.swap) {
                                    if gear.defaults.contains(u) { gear.defaults.remove(u) } else { gear.defaults.insert(u) }
                                }
                            }
                        }
                    }
                    Text(gear.kind == .shoes ? "New sessions of that sport use this pair. Change any session on its own screen." : "New sessions of that sport use this bike. Change any session on its own screen.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                        .fixedSize(horizontal: false, vertical: true)
                }

                NoopActionButton(title: isNew ? "Add" : "Save", systemImage: "checkmark",
                                 enabled: !gear.name.trimmingCharacters(in: .whitespaces).isEmpty) {
                    gear.startM = startDistance * NoopDistance.metres
                    gear.limitM = hasLimit ? limitDistance * NoopDistance.metres : nil
                    if let limit = gear.limitM, store.total(gear) < limit { gear.warned = false }
                    store.save(gear, repo: repo)
                    dismiss()
                }

                if !isNew {
                    HStack {
                        NoopActionButton(title: gear.retiredAt == nil ? "Retire" : "Bring back", variant: .secondary, size: .medium) {
                            store.retire(gear, gear.retiredAt == nil, repo: repo)
                            dismiss()
                        }
                        NoopActionButton(title: "Delete", variant: .destructive, size: .medium) { confirmDelete = true }
                    }
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: isNew ? "Add gear" : "Gear") { dismiss() } }
        .scrollDismissesKeyboard(.interactively)
        .background(NoopCanvasFill())
        .onAppear {
            startDistance = (NoopDistance.value(gear.startM) * 10).rounded() / 10
            hasLimit = gear.limitM != nil
            limitDistance = NoopDistance.value(gear.limitM ?? (gear.kind == .shoes ? 700_000 : 5_000_000))
            if isNew { nameFocused = true }
        }
        .confirmationDialog(String(localized: "Delete \(gear.name)?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { store.delete(gear, repo: repo); dismiss() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its distance and which sessions used it are forgotten. Retire it instead to keep the history.")
        }
    }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel(label)
            content()
                .padding(.horizontal, NoopSpace.m)
                .frame(height: 52)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        }
    }
}

// MARK: - Session row

/// The session screen's gear row for a run, walk or ride: the pair or bike it used, with a menu to change it.
struct NoopSessionGearRow: View {
    let row: WorkoutRow
    @Environment(Repository.self) private var repo
    private let store = NoopGearStore.shared

    var body: some View {
        let choices = store.choices(for: row)
        if !choices.isEmpty {
            let current = store.gear(for: row)
            Menu {
                ForEach(choices) { g in
                    Button { store.pick(g, for: row, repo: repo) } label: {
                        if current?.id == g.id { Label(g.name, systemImage: "checkmark") } else { Text(g.name.noopLocalized) }
                    }
                }
                Divider()
                Button { store.pick(nil, for: row, repo: repo) } label: {
                    if current == nil { Label("No gear", systemImage: "checkmark") } else { Text("No gear") }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: (current?.kind ?? (NoopGearStore.Use.of(row.sport) == .cycling ? .bike : .shoes)).symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .frame(width: 22)
                    Text(current?.kind == .bike || NoopGearStore.Use.of(row.sport) == .cycling ? "Bike" : "Shoes")
                        .font(NoopHTMLFont.sans(NoopType.subhead))
                        .foregroundStyle(NoopHTMLColor.copy)
                    Spacer()
                    Text(current?.name ?? "None")
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(current == nil ? NoopHTMLColor.faint : NoopHTMLColor.ink)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.chevronDim)
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 56)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                .contentShape(Rectangle())
            }
            .sensoryFeedback(.selection, trigger: current?.id)
            .accessibilityLabel("Gear, \(current?.name ?? String(localized: "none"))")
        }
    }
}
#endif
