import SwiftUI
import WhoopStore

// MARK: - A score page's timeline
//
// What shaped this score on this day, not a place to log. Sleep and Recovery also read the evening
// before, since that is what last night answered to.

enum NoopPageTimelineKind {
    case sleep, recovery, strain

    var title: String {
        switch self {
        case .sleep: "Sleep timeline"
        case .recovery: "Recovery timeline"
        case .strain: "Strain timeline"
        }
    }

    fileprivate var span: LogTimeline.Span.Kind { self == .strain ? .workout : .sleep }
    fileprivate var readsEveningBefore: Bool { self != .strain }

    private static let sleepItems: Set<String> = [
        "coffee", "tea", "energyDrink", "lateCaffeine", "alcohol", "lateMeal", "magnesium", "melatonin",
        "sleepMeds", "nap", "intimacy", "tobacco", "vape", "cannabis", "cbd", "mindfulness",
        "breathing", "sauna", "hotTub", "stress",
    ]
    private static let strainItems: Set<String> = [
        "sauna", "hotTub", "iceBath", "coldShower", "stretching", "massage", "percussion", "compression",
        "physio", "injury", "protein", "creatine", "electrolytes",
    ]

    fileprivate func wants(_ item: LogItem) -> Bool {
        switch self {
        case .sleep:
            return item.group == .sleepSetup || item.group == .nightEvents || Self.sleepItems.contains(item.id)
        case .recovery:
            if item.id == "mood" || item.id == "weight" { return false }
            return [.recovery, .supplements, .nightEvents, .health, .medicines, .substances, .custom].contains(item.group)
                || ["alcohol", "nap", "lateMeal", "lateCaffeine"].contains(item.id)
        case .strain:
            return Self.strainItems.contains(item.id)
        }
    }
}

struct NoopPageTimeline: View {
    let kind: NoopPageTimelineKind
    /// The day key the page is showing.
    let day: String
    var navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    @Environment(\.noopKit) private var kit

    private struct Event: Identifiable, Equatable {
        let id: String
        let time: Int
        let symbol: String
        let tint: Color
        let title: String
        let detail: String?
        var picture: String? = nil
        /// The detail names a Sober habit, which a locked Sober hides.
        var isSober = false
        /// A workout, whose detail has more than its length.
        var isSession = false
        var pill: NoopTimelinePill.Value? = nil
    }

    /// nil until this view has read its day. Until then it shows the last reading of the same day, so a page
    /// gone back to is not drawn empty for a frame before its events come back.
    @State private var read: [Event]?
    @MainActor private static var lastRead: [String: [Event]] = [:]
    private var readKey: String { "\(kind.title)|\(day)" }
    private var events: [Event] { read ?? Self.lastRead[readKey] ?? [] }
    private let shown = 4

    private var viewAll: some View {
        NoopActionButton(title: events.count > shown ? String(localized: "View all \(events.count)") : String(localized: "View timeline"),
                         variant: .secondary, size: .medium, action: open)
    }
    private var count: String { events.count == 1 ? String(localized: "1 event") : String(localized: "\(events.count) events") }

    var body: some View {
        Group { if let kit, kit.opens { moments(kit) } else { card } }
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: "\(day)|\(repo.refreshSeq)|\(navigation.workoutRevision)|\(navigation.journalRevision)|\(navigation.logRevision)") { await reload() }
    }

    /// Every event a row of its own under the section's name.
    private func moments(_ kit: NoopThemeRecipe) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                NoopKitHeading(kind.title)
                Spacer(minLength: NoopSpace.xs)
                if !events.isEmpty { Text(verbatim: count).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(kit.quiet).lineLimit(1) }
            }
            .padding(.horizontal, 4)
            if events.isEmpty {
                Text("No events").font(NoopHTMLFont.sans(16)).foregroundStyle(kit.quiet)
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading).padding(.horizontal, 17)
                    .background { NoopKitSurface(recipe: kit) }
            }
            ForEach(events.prefix(shown)) { event in
                let detail = event.isSober && SoberLock.shared.hides ? nil : event.detail?.noopLocalized
                NoopKitMoment(recipe: kit, time: clock(event.time), title: event.title.noopLocalized, detail: event.isSession ? detail : nil,
                              right: event.isSession ? nil : detail, pill: event.pill, open: open) { NoopKitSymbol(name: event.symbol) }
            }
            viewAll
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title.noopLocalized)
                    .noopCardFont(.sans(NoopType.body, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text(count)
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(events.count)))
            }
            VStack(spacing: NoopSpace.m) {
                if events.isEmpty {
                    empty
                } else {
                    ForEach(events.prefix(shown)) { row($0) }
                }
                viewAll
            }
            .padding(NoopSpace.m)
            .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        }
    }

    private var empty: some View {
        HStack(spacing: 12) {
            Circle().fill(Color.white.opacity(0.05)).frame(width: 42, height: 42)
            Text("No events")
                .noopCardFont(.sans(NoopType.subhead, weight: .medium))
                .foregroundStyle(NoopHTMLColor.copy)
            Spacer(minLength: 0)
        }
    }

    private func row(_ event: Event) -> some View {
        Button(action: open) {
            HStack(spacing: 12) {
                NoopLogTile(symbol: event.symbol, tint: event.tint, side: 42, picture: event.picture)
                VStack(alignment: .leading, spacing: 1) {
                    Text(clock(event.time))
                        .noopCardFont(.sans(NoopType.eyebrow, weight: .medium))
                        .foregroundStyle(.noopCardFaint)
                        .monospacedDigit()
                    Text(event.title.noopLocalized)
                        .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    if let detail = event.detail, !(event.isSober && SoberLock.shared.hides) {
                        Text(detail.noopLocalized)
                            .noopCardFont(.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .monospacedDigit()
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.noopCardFaint)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private var dayStart: Int {
        Int((Repository.dayKeyDate(day) ?? Calendar.current.startOfDay(for: Date())).timeIntervalSince1970)
    }

    private func clock(_ ts: Int) -> String {
        ts < dayStart ? String(localized: "Day before, \(NoopLogDisplay.clock(ts))") : NoopLogDisplay.clock(ts)
    }

    private func open() {
        navigation.journalDay = day
        navigation.push(.journal)
    }

    private func reload() async {
        let start = dayStart
        let previous = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(start - 43_200)))
        // Noon the day before: late enough that a morning coffee does not read as last night's.
        let from = kind.readsEveningBefore ? start - 43_200 : start
        let rows = await repo.logEntries(from: kind.readsEveningBefore ? previous : day, to: day)
            .filter { row in
                guard let at = row.start, at >= from, at < start + 86_400, row.answer != false else { return false }
                return kind.wants(NoopLogDisplay.item(row.item))
            }
            .sorted { ($0.start ?? 0) < ($1.start ?? 0) }
        let logged = LogTimeline.stacks(rows).compactMap { stack -> Event? in
            guard let row = stack.first, let at = row.start else { return nil }
            let item = NoopLogDisplay.item(row.item)
            let sober = DetoxLog.items.contains(row.item)
            let value = sober ? DetoxLog.Target(key: row.note ?? "")?.title : NoopLogDisplay.value(row)
            return Event(id: row.id, time: at, symbol: item.symbol, tint: item.tint,
                         title: { let name = row.item == FoodLog.item ? (row.note ?? item.name) : item.name
                                  return stack.count > 1 ? "\(name) ×\(stack.count)" : name }(), detail: value,
                         picture: item.picture, isSober: sober)
        }
        let spans = await NoopLogDisplay.spans(repo: repo, dayStart: start).filter { $0.kind == kind.span }
        let sessions = spans.map { span -> Event in
            let length = LogTimeline.hoursMinutes(span.duration)
            let symbol = span.sport.map { NoopFitnessCardioLive.symbol(for: span.strength ? NoopSportIcon.strength : $0) } ?? span.symbol
            return Event(id: span.id, time: span.began ?? span.start, symbol: symbol, tint: NoopLogDisplay.tint(span),
                         title: span.kind == .sleep ? (span.isNap ? String(localized: "Nap") : String(localized: "Primary sleep")) : span.title,
                         detail: [length, span.detail].compactMap { $0 }.joined(separator: " · "), isSession: span.kind == .workout,
                         pill: .of(span, scale: noopEffortScale))
        }
        let fresh = (logged + sessions).sorted { $0.time > $1.time }
        Self.lastRead[readKey] = fresh
        if fresh == events, read == nil { read = fresh; return }
        noopWithAnimation(NoopMotion.settle) { read = fresh }
    }
}
