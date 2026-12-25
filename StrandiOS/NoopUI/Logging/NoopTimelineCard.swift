import SwiftUI
import WhoopStore

// MARK: - The Timeline's card
//
// The last three things on the day, on any page that wants it. Foods eaten together are one meal. A tap opens the
// Timeline.

struct NoopTimelineCard: View {
    var navigation: NoopNavigation
    /// Days back; a past day is read only, so it has no tiles to log with.
    var daysBack = 0
    @Environment(Repository.self) private var repo
    @Environment(\.noopKit) private var kit

    @State private var rows: [LogEntryRow] = []
    @State private var spans: [LogTimeline.Span] = []
    /// Each logged food's nutrients, by its row id, for the macro line.
    @State private var foods: [String: FoodLogRow] = [:]
    /// The first read has finished; until then the empty line keeps its room but says nothing.
    @State private var loaded = false
    @AppStorage(NoopFood.key) private var foodOn = true
    @AppStorage(NoopHydration.key) private var waterOn = true

    /// Today is the day you are in, which after midnight is still yesterday's until you sleep (`NoopCycleDay`).
    private var dayDate: Date {
        if daysBack == 0 { return NoopCycleDay.date(NoopCycleDay.today(repo)) ?? Calendar.current.startOfDay(for: Date()) }
        return Calendar.current.date(byAdding: .day, value: -daysBack, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    }
    private var dayStart: Int { Int(dayDate.timeIntervalSince1970) }
    private var today: String { Repository.localDayKey(dayDate) }

    /// Only what happened at a known time.
    private var timed: [LogEntryRow] {
        rows.filter { $0.start != nil && $0.answer != false && !LogCatalog.automatic.contains($0.item) }
    }

    /// Everything but food (and water while water tracking is off), latest first, with repeats folded.
    private var latest: [[LogEntryRow]] {
        LogTimeline.stacks(timed.filter { $0.item != FoodLog.item && (waterOn || $0.item != "water") }
            .sorted { ($0.start ?? 0) > ($1.start ?? 0) })
    }

    /// Foods logged close together, as the Timeline gathers them (`LogTimeline.mealWindow`).
    private var meals: [[LogEntryRow]] {
        var out: [[LogEntryRow]] = []
        for food in timed.filter({ $0.item == FoodLog.item }).sorted(by: { ($0.start ?? 0) < ($1.start ?? 0) }) {
            if let last = out.last?.last?.start, (food.start ?? 0) - last <= LogTimeline.mealWindow {
                out[out.count - 1].append(food)
            } else {
                out.append([food])
            }
        }
        return out
    }

    private enum LatestEvent: Identifiable {
        case logged([LogEntryRow])
        case meal([LogEntryRow])
        case session(LogTimeline.Span)
        var id: String {
            switch self {
            case .logged(let stack): stack.first?.id ?? ""
            case .meal(let foods): "meal-" + (foods.first?.id ?? "")
            case .session(let span): span.id
            }
        }
        var time: Int {
            switch self {
            case .logged(let stack): stack.first?.start ?? 0
            case .meal(let foods): foods.last?.start ?? 0
            case .session(let span): span.start
            }
        }
    }

    /// A workout you logged is part of the day like anything else.
    private var latestEvents: [LatestEvent] {
        let sessions = spans.filter { $0.kind == .workout }.map(LatestEvent.session)
        let all = latest.map(LatestEvent.logged) + (foodOn ? meals : []).map(LatestEvent.meal) + sessions
        return Array(all.sorted { $0.time > $1.time }.prefix(3))
    }

    var body: some View {
        Group { if let kit, kit.opens { moments(kit) } else { card } }
            .noopFrontTask(id: "\(daysBack)|\(repo.refreshSeq)|\(navigation.workoutRevision)|\(navigation.journalRevision)|\(navigation.logRevision)") { await reload() }
    }

    private var nothing: LocalizedStringKey { daysBack == 0 ? "Nothing logged yet today." : "Nothing logged this day." }

    /// Every moment a row of its own under the section's name.
    private func moments(_ kit: NoopThemeRecipe) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            NoopKitHeading("Timeline").padding(.horizontal, 4)
            if latestEvents.isEmpty {
                Text(nothing).font(NoopHTMLFont.sans(16)).foregroundStyle(kit.quiet).opacity(loaded ? 1 : 0).accessibilityHidden(!loaded)
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading).padding(.horizontal, 17)
                    .background { NoopKitSurface(recipe: kit) }
            }
            ForEach(latestEvents) { event in
                switch event {
                case .logged(let stack): if let row = stack.first { moment(kit, row, stack: stack) }
                case .meal(let foods): meal(kit, foods)
                case .session(let span): session(kit, span)
                }
            }
            NoopActionButton(title: "View timeline", variant: .secondary, size: .medium) { navigation.push(.journal) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func session(_ kit: NoopThemeRecipe, _ span: LogTimeline.Span) -> some View {
        NoopKitMoment(recipe: kit, time: NoopLogDisplay.clock(span.start), title: span.title.noopLocalized,
                      detail: [LogTimeline.hoursMinutes(span.duration), span.detail].compactMap { $0 }.joined(separator: " · "),
                      pill: .of(span, scale: noopEffortScale), open: { navigation.push(.journal) }) {
            NoopKitSymbol(name: NoopFitnessCardioLive.symbol(for: span.strength ? NoopSportIcon.strength : (span.sport ?? "")))
        }
    }

    private func moment(_ kit: NoopThemeRecipe, _ row: LogEntryRow, stack: [LogEntryRow]) -> some View {
        let words = said(row, stack: stack)
        return NoopKitMoment(recipe: kit, time: NoopLogDisplay.clock(row.start ?? dayStart), title: words.title, right: words.detail,
                             open: { navigation.push(.journal) }) { NoopKitSymbol(name: NoopLogDisplay.item(row.item).symbol) }
    }

    private func meal(_ kit: NoopThemeRecipe, _ group: [LogEntryRow]) -> some View {
        let words = said(group)
        return NoopKitMoment(recipe: kit, time: NoopLogDisplay.clock(group.first?.start ?? dayStart), title: words.title, macros: words.total,
                             open: { navigation.push(.journal) }) {
            NoopFoodIcon(id: words.main.flatMap { foods[$0.id]?.foodId }, name: words.main?.note ?? "", size: 30)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack {
                NoopSectionLabel("Timeline")
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.noopCardFaint)
            }
            if latestEvents.isEmpty {
                Text(nothing)
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .opacity(loaded ? 1 : 0)
                    .accessibilityHidden(!loaded)
            } else {
                // The last three things, newest first, each on its own line.
                VStack(spacing: 0) {
                    ForEach(Array(latestEvents.enumerated()), id: \.element.id) { index, event in
                        if index > 0 { Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5) }
                        switch event {
                        case .logged(let stack): if let row = stack.first { line(row, stack: stack) }
                        case .meal(let foods): mealLine(foods)
                        case .session(let span): sessionLine(span)
                        }
                    }
                }
            }
            NoopActionButton(title: "View timeline", variant: .secondary, size: .medium) { navigation.push(.journal) }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .noopCardGround(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
            .fill(LinearGradient(colors: [Color.white.opacity(0.075), Color.white.opacity(0.045)], startPoint: .top, endPoint: .bottom)))
        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.borderStrong, lineWidth: 0.5))
        .contentShape(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .multilineTextAlignment(.leading)
        .noopPressableCard { navigation.push(.journal) }
        .accessibilityAction(named: "Open the Timeline") { navigation.push(.journal) }
    }

    private func sessionLine(_ span: LogTimeline.Span) -> some View {
        entry(time: span.start, title: span.title.noopLocalized,
              detail: [LogTimeline.hoursMinutes(span.duration), span.detail].compactMap { $0 }.joined(separator: " · ")) {
            NoopLogTile(symbol: NoopFitnessCardioLive.symbol(for: span.strength ? NoopSportIcon.strength : (span.sport ?? "")),
                        tint: NoopLogDisplay.tint(span))
        }
    }

    private func line(_ row: LogEntryRow, stack: [LogEntryRow]) -> some View {
        let item = NoopLogDisplay.item(row.item), words = said(row, stack: stack)
        return entry(time: row.start ?? dayStart, title: words.title, detail: words.detail) {
            NoopLogTile(symbol: item.symbol, tint: item.tint, picture: item.picture)
        }
    }

    private func said(_ row: LogEntryRow, stack: [LogEntryRow]) -> (title: String, detail: String?) {
        let repeats = stack.count
        // Two glasses of 250 ml read "Water ×2 · 500 ml", the whole of what was had.
        var total = row
        if repeats > 1, row.unit == "ml" || row.unit == "mg" { total.amount = stack.compactMap(\.amount).reduce(0, +) }
        return (NoopLogDisplay.item(row.item).name.noopLocalized + (repeats > 1 ? " ×\(repeats)" : ""), NoopLogDisplay.value(total)?.noopLocalized)
    }

    /// One food by its own name; several eaten together by their meal, with what they came to together.
    private func mealLine(_ group: [LogEntryRow]) -> some View {
        let words = said(group)
        return entry(time: group.first?.start ?? dayStart, title: words.title, detail: nil, macros: words.total) {
            NoopFoodIcon(id: words.main.flatMap { foods[$0.id]?.foodId }, name: words.main?.note ?? "", size: 36)
        }
    }

    private func said(_ group: [LogEntryRow]) -> (title: String, total: Nutrients, main: LogEntryRow?) {
        let start = group.first?.start ?? dayStart
        let title = group.count == 1 ? NoopLogDisplay.name(group[0])
            : FoodLog.mealName(at: Date(timeIntervalSince1970: TimeInterval(start))).noopLocalized
        let total = Nutrients.total(group.compactMap { foods[$0.id]?.nutrients })
        // The meal wears its biggest food's picture, not the first one logged (a fish-oil capsule is not the snack).
        let main = group.max { ($0.amount ?? 0) < ($1.amount ?? 0) }
        return (title, total, main)
    }

    /// One past moment: its icon, the time over its name, and what it came to.
    private func entry<Icon: View>(time: Int, title: String, detail: String?, macros: Nutrients? = nil,
                                   @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: 12) {
            icon()
            VStack(alignment: .leading, spacing: 2) {
                Text(NoopLogDisplay.clock(time))
                    .noopCardFont(.sans(NoopType.eyebrow, weight: .medium))
                    .foregroundStyle(.noopCardFaint)
                    .monospacedDigit()
                Text(title)
                    .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                if let food = macros {
                    // The same marks as the Timeline's rows: flame, drumstick, wheat, drop.
                    NoopMacroLine(kcal: food[.energy] ?? food.energyFromMacros, nutrients: food)
                } else if let detail, !detail.isEmpty {
                    Text(detail)
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .monospacedDigit()
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func reload() async {
        let fresh = await repo.logEntries(day: today)
        let food = await repo.foodDay(today)
        foods = Dictionary(food.foods.map { ($0.entry.id, $0.food) }, uniquingKeysWith: { a, _ in a })
        noopWithAnimation(NoopMotion.settle) { rows = fresh }
        spans = await NoopLogDisplay.spans(repo: repo, dayStart: dayStart,
                                           through: daysBack == 0 ? Int(Date().timeIntervalSince1970) : nil)
        loaded = true
    }
}
