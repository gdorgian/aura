#if os(iOS)
import SwiftUI
import StrandAnalytics
import WhoopStore

/// "Last night", opened by itself on the first visit to Today after a scored night (12 Nov 2026; it grew
/// from the "How did you sleep?" card of 4 Nov). How the night felt, then the night questions the wearer
/// tracks, with what the food log already says offered as answers. "Skip" or a swipe away hides it until
/// the next night.
struct NoopLastNightSheet: View {
    static let skippedKey = "noop.morningCheckIn.skippedDay"

    /// Due from ten minutes after the night ended, on the day it ended, until 8 pm, unless answered or skipped.
    static func isDue(_ night: NoopRestRecord.Night?, now: Date = Date()) -> Bool {
        // A measurement launch (`--noop-sky`) never asks: the sheet rests the page being measured, and a test
        // that opens another sheet over it files the night as skipped (8 Dec 2026).
        if CommandLine.arguments.contains("--noop-sky") { return false }
        guard let night, Calendar.current.isDate(night.endDate, inSameDayAs: now),
              now.timeIntervalSince(night.endDate) >= 600, Calendar.current.component(.hour, from: now) < 20,
              UserDefaults.standard.string(forKey: skippedKey) != night.dayKey else { return false }
        return MorningCheckIns.answer(for: night.dayKey) == nil
    }

    /// Answered or skipped: not asked again for this night.
    static func close(_ night: NoopRestRecord.Night) {
        UserDefaults.standard.set(night.dayKey, forKey: skippedKey)
        NotificationCenter.default.post(name: .noopLastNightClosed, object: nil)
    }

    enum Feel: String, CaseIterable, Identifiable {
        case rough, okay, rested
        var id: String { rawValue }
        var label: String {
            switch self {
            case .rough: "Rough"
            case .okay: "Okay"
            case .rested: "Rested"
            }
        }
        /// Each feeling in its own colour (19 Nov 2026): warm, the night's indigo, green.
        var color: Color {
            switch self {
            case .rough: NoopHTMLColor.warm
            case .okay: Color(hex: 0x6F7FE8)
            case .rested: NoopHTMLColor.green
            }
        }
        /// The mouth's bend: down, flat, up.
        var smile: CGFloat {
            switch self {
            case .rough: -1
            case .okay: 0
            case .rested: 1
            }
        }
    }

    let night: NoopRestRecord.Night
    let onClose: () -> Void
    /// "Fill in yesterday": the sheet has closed itself, and this opens the Journal on that day.
    let onFillYesterday: (String) -> Void

    @Environment(Repository.self) private var repo
    @AppStorage(NoopJournalPrefs.enabledKey) private var enabledRaw = ""
    @AppStorage(NoopJournalPrefs.nightCustomsKey) private var nightCustomsRaw = ""
    @State private var customs = JournalCatalogStore()
    @State private var order = NoopJournalPrefs.Order()

    @State private var feel: Feel?
    /// What each row says now, and what was already saved for the night.
    @State private var answers: [String: NoopJournalAnswer] = [:]
    @State private var stored: [String: NoopJournalAnswer] = [:]
    /// The night before, for "Same as last time".
    @State private var before: [String: NoopJournalAnswer] = [:]
    /// Rows the food log answered.
    @State private var fromLog: Set<String> = []
    @State private var customizing = false
    @State private var saving = false
    /// Yesterday's "logged everything I ate" mark, as shown and as saved; asked only when yesterday has food.
    @State private var fullDay: Bool?
    @State private var fullDayStored: Bool?
    @State private var ateYesterday = false
    /// The one thing asked beyond the questions above: a rough night or an empty yesterday, never both.
    @State private var asked: MorningQuestion?
    @State private var yesterdayEmpty = false
    /// The wearer's usual sleep score, for telling a rough night.
    @State private var usualScore: PersonalNormal?
    @State private var loaded = false
    /// What happened in the night, opened or closed by hand; nil follows the question.
    @State private var eventsOpen: Bool?
    @State private var putOff = false

    /// Yesterdays up to this day are not asked about.
    private static let quietKey = "noop.lastNight.yesterdayQuietThrough"
    private static let book = UserDefaults.bookkeeping(moving: [])

    /// The moon and the sun of the night header, as on Edit sleep times.
    private let moon = Color(hex: 0x6F7FE8)
    private let sun = NoopHTMLColor.warm
    /// The sheet's colour: the chosen feeling's, the night's before one is chosen.
    private var mood: Color { feel?.color ?? moon }
    private let calendar = Calendar.current

    /// Night entries are filed on the evening they began (the Journal's "Last night").
    private var nightDay: String {
        Repository.localDayKey(calendar.date(byAdding: .day, value: -1, to: night.endDate) ?? night.endDate)
    }

    private var dayBefore: String {
        Repository.localDayKey(calendar.date(byAdding: .day, value: -2, to: night.endDate) ?? night.endDate)
    }

    /// The night questions the wearer tracks, in their order. Mood stays in the Journal: the faces ask it here.
    private var items: [LogItem] {
        let nightCustoms = Set(nightCustomsRaw.split(separator: "\n").map(String.init))
        return order.ids(enabledRaw)
            .compactMap { NoopJournalPrefs.item(id: $0, nightCustoms: nightCustoms, customs: customs.items) }
            .filter { $0.when == .night && $0.kind != .scale && !LogCatalog.automatic.contains($0.id)
                && !LogBook.ownedElsewhere.contains($0.id) }
    }

    /// What can happen in the night, offered every morning so good nights have their notes too. One the wearer
    /// tracks is a row of its own already.
    private var events: [LogItem] {
        let rows = Set(items.map(\.id))
        return LogCatalog.items.filter { $0.group == .nightEvents && !rows.contains($0.id) }
    }

    /// Unanswered rows the night before answered.
    private var sameAsBefore: [(LogItem, NoopJournalAnswer)] {
        items.compactMap { item in
            guard item.group != .nightEvents, (answers[item.id] ?? .none) == .none, let a = before[item.id], a != .none else { return nil }
            return (item, a)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                header
                nightCard
                faces
                if !events.isEmpty { eventsCard }
                if asked == .yesterday, !putOff { yesterdayCard }
                if items.isEmpty { emptyCard } else { questions }
                if ateYesterday { fullDayRow }
                editRow
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.l)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) { footer }
        .onAppear { order = NoopJournalPrefs.order() }
        .task { await load() }
        .onChange(of: feel) { _, _ in decide() }
        .sheet(isPresented: $customizing, onDismiss: { order = NoopJournalPrefs.order() }) {
            NoopJournalCustomizeSheet(enabledRaw: $enabledRaw, nightCustomsRaw: $nightCustomsRaw, customs: customs)
                .noopSheet()
        }
    }

    // MARK: Parts

    private var header: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: NoopSpace.xxs) {
                Text("Last night")
                    .font(NoopHTMLFont.sans(NoopType.title2, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, NoopSpace.xxl)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Button("Skip") {
                NoopHaptics.play(.cancel)
                onClose()
            }
            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
            .foregroundStyle(NoopHTMLColor.inkSoft)
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
    }

    /// The night as one span: the moon when you fell asleep, the sun when you woke, time asleep between.
    private var nightCard: some View {
        let end = night.endDate
        let start = night.bed?.fellAsleep ?? night.span?.lowerBound ?? end.addingTimeInterval(-night.asleepMin * 60)
        let clock = AppClock.hourMinuteFormatter()
        return VStack(spacing: NoopSpace.s) {
            HStack {
                Label(clock.string(from: start), systemImage: "moon.fill")
                    .foregroundStyle(moon)
                Spacer()
                Text(NoopRestRecord.duration(night.asleepMin))
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                Label(clock.string(from: end), systemImage: "sun.max.fill")
                    .labelStyle(TrailingIconLabelStyle())
                    .foregroundStyle(sun)
            }
            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).monospacedDigit()
            Capsule()
                .fill(LinearGradient(colors: [moon, Color(hex: 0x9A7FD8), sun], startPoint: .leading, endPoint: .trailing))
                .frame(height: 6)
        }
        .padding(NoopSpace.m)
        .background(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
            .fill(LinearGradient(colors: [moon.opacity(0.16), NoopHTMLColor.card, sun.opacity(0.10)],
                                 startPoint: .leading, endPoint: .trailing)))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(moon.opacity(0.22), lineWidth: 0.5))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "Asleep \(NoopRestRecord.duration(night.asleepMin)), \(night.asleepWindow)"))
    }

    private var faces: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Text("How did you sleep?")
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
            HStack(spacing: NoopSpace.xs) {
                ForEach(Feel.allCases) { option in
                    let on = feel == option
                    Button {
                        noopWithAnimation(NoopMotion.swap) { feel = on ? nil : option }
                    } label: {
                        VStack(spacing: 6) {
                            NoopFace(smile: option.smile, filled: on, tint: on ? option.color : option.color.opacity(0.7))
                                .frame(width: 34, height: 34)
                            Text(option.label.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                                .foregroundStyle(on ? NoopHTMLColor.ink : NoopHTMLColor.inkSoft)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, NoopSpace.s)
                        .background(RoundedRectangle(cornerRadius: NoopRadius.panel - 6, style: .continuous)
                            .fill(on ? AnyShapeStyle(LinearGradient(colors: [option.color.opacity(0.30), option.color.opacity(0.12)],
                                                                    startPoint: .top, endPoint: .bottom))
                                     : AnyShapeStyle(option.color.opacity(0.06))))
                        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel - 6, style: .continuous)
                            .strokeBorder(on ? option.color.opacity(0.5) : .clear, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .sensoryFeedback(.selection, trigger: on)
                    .accessibilityLabel(option.label.noopLocalized)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .padding(NoopSpace.s)
        .background(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
            .fill(NoopThemeFade([mood.opacity(0.10)], from: .top, to: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(mood.opacity(0.2), lineWidth: 0.5))
    }

    /// What happened in the night: one tap each, opened by itself after a rough night. Only what is chosen is kept.
    private var eventsCard: some View {
        let list = events
        let open = eventsOpen ?? (asked == .night || list.contains { answers[$0.id] == .yes })
        return VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Button {
                noopWithAnimation(NoopMotion.swap) { eventsOpen = !open }
            } label: {
                HStack {
                    Text("What happened in the night?")
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Spacer(minLength: NoopSpace.xs)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(NoopQuietInk())
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityValue(open ? Text(String(localized: "state.open", defaultValue: "Open", comment: "A section is expanded")) : Text("Closed"))
            if open {
                NoopFlowLayout(spacing: NoopSpace.xs) {
                    ForEach(list) { item in
                        let on = answers[item.id] == .yes
                        NoopChip(title: item.name, systemImage: item.symbol, isOn: on) { set(item, on ? .none : .yes) }
                            .sensoryFeedback(.selection, trigger: on)
                    }
                }
                .padding(.bottom, NoopSpace.xs)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, NoopSpace.s)
        .padding(.vertical, NoopSpace.xxs)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    /// Yesterday has no notes. Said once, with a way in and a way past.
    private var yesterdayCard: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text("Yesterday has no notes yet. Add something if you like.")
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: NoopSpace.xs) {
                NoopActionButton(title: "Later", variant: .secondary, size: .small, fullWidth: true, enabled: !saving) {
                    noopWithAnimation(NoopMotion.swap) { putOff = true }
                }
                NoopActionButton(title: "Fill in yesterday", variant: .secondary, size: .small, fullWidth: true, enabled: !saving) {
                    Task {
                        guard await save(copied: []) else { return }
                        Self.book.setIfChanged(MorningQuestion.quiet(after: nightDay, filled: true), forKey: Self.quietKey)
                        onFillYesterday(nightDay)
                    }
                }
            }
        }
        .padding(NoopSpace.s)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .transition(.opacity)
    }

    private var questions: some View {
        VStack(spacing: NoopSpace.xs) {
            ForEach(items) { row($0) }
        }
    }

    /// One card per question: its icon on a disc of its colour, its name, and the answer on the right.
    private func row(_ item: LogItem) -> some View {
        let a = answers[item.id] ?? .none
        return HStack(spacing: NoopSpace.s) {
            NoopLogIcon(item: item, size: 17)
                .frame(width: 34, height: 34)
                .background(item.tint.opacity(0.18), in: Circle())
            Text(item.name.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
            Spacer(minLength: NoopSpace.xxs)
            if fromLog.contains(item.id) {
                Image(systemName: "sparkles")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(item.tint)
                    .accessibilityLabel("From your food log".noopLocalized)
                    .transition(.opacity)
            }
            if item.kind == .count, case .count(let n) = a, n > 0 {
                counter(item, n)
            } else {
                choice(item, a)
            }
        }
        .padding(.horizontal, NoopSpace.s)
        .frame(minHeight: 62)
        .background(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
            .fill(NoopThemeFade([item.tint.opacity(a == .none ? 0.07 : 0.14)], from: .leading, to: .trailing)))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
            .strokeBorder(a == .none ? NoopHTMLColor.border : item.tint.opacity(0.3), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
    }

    private enum Choice: Hashable { case no, open, yes }

    /// No, not answered, yes. Tapping the chosen side again clears it.
    private func choice(_ item: LogItem, _ a: NoopJournalAnswer) -> some View {
        let current: Choice = a == .no ? .no : (a == .yes ? .yes : .open)
        return NoopTabs(options: [("No", Choice.no), ("Not answered", .open), ("Yes", .yes)],
                        selection: Binding(get: { current }, set: { next in
                            switch next {
                            case .no: set(item, current == .no ? .none : .no)
                            case .open: set(item, .none)
                            case .yes: set(item, item.kind == .count ? .count(1) : (current == .yes ? .none : .yes))
                            }
                        }),
                        symbols: [.no: "xmark", .open: "minus", .yes: "checkmark"],
                        tints: [.no: NoopHTMLColor.inkSoft, .open: NoopHTMLColor.faint, .yes: item.tint])
            .frame(width: 132)
    }

    private func counter(_ item: LogItem, _ n: Int) -> some View {
        HStack(spacing: NoopSpace.xs) {
            NoopIconButton(systemImage: "minus", size: .small, label: "Fewer") {
                set(item, n > 1 ? .count(n - 1) : .none)
            }
            Text("\(n)")
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(n)))
                .foregroundStyle(item.tint)
                .frame(minWidth: 22)
                .accessibilityHidden(true)
            NoopIconButton(systemImage: "plus", size: .small, label: "More") {
                set(item, .count(min(30, n + 1)))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityValue("\(n)")
    }

    /// Yesterday's food, logged in full or not: the mark Maintenance trusts. Already confirmed, it shows chosen.
    private var fullDayRow: some View {
        let tint = NoopIntakeTone.food
        let current: Choice = fullDay == true ? .yes : fullDay == false ? .no : .open
        return HStack(spacing: NoopSpace.s) {
            Image(systemName: "fork.knife")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.18), in: Circle())
            Text("Logged everything you ate yesterday?")
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
            Spacer(minLength: NoopSpace.xxs)
            NoopTabs(options: [("No", Choice.no), ("Not answered", .open), ("Yes", .yes)],
                     selection: Binding(get: { current }, set: { next in
                         noopWithAnimation(NoopMotion.swap) {
                             switch next {
                             case .no: fullDay = current == .no ? nil : false
                             case .open: fullDay = nil
                             case .yes: fullDay = current == .yes ? nil : true
                             }
                         }
                     }),
                     symbols: [.no: "xmark", .open: "minus", .yes: "checkmark"],
                     tints: [.no: NoopHTMLColor.inkSoft, .open: NoopHTMLColor.faint, .yes: tint])
                .frame(width: 132)
        }
        .padding(.horizontal, NoopSpace.s)
        .frame(minHeight: 62)
        .background(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
            .fill(NoopThemeFade([tint.opacity(fullDay == nil ? 0.07 : 0.14)], from: .leading, to: .trailing)))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
            .strokeBorder(fullDay == nil ? NoopHTMLColor.border : tint.opacity(0.3), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
    }

    private var emptyCard: some View {
        Text("Nothing to ask about your nights yet. Choose what you want to note, like alcohol, a late meal or a shared bed.")
            .font(NoopHTMLFont.sans(NoopType.footnote))
            .foregroundStyle(NoopHTMLColor.inkSoft)
            .fixedSize(horizontal: false, vertical: true)
            .padding(NoopSpace.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private var editRow: some View {
        Button { customizing = true } label: {
            Label("Choose questions", systemImage: "slider.horizontal.3")
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private var footer: some View {
        let fill = sameAsBefore
        return VStack(spacing: NoopSpace.xs) {
            if !fill.isEmpty {
                NoopActionButton(title: "Same as last time", systemImage: "doc.on.doc", variant: .secondary,
                                 enabled: !saving) {
                    for (item, a) in fill { answers[item.id] = a }
                    Task { await save(copied: Set(fill.map(\.0.id))) }
                }
                .transition(.opacity)
            }
            NoopActionButton(title: "Save", enabled: !saving) { Task { await save(copied: []) } }
                .environment(\.noopAccent, NoopAccent(fill: mood))
                .noopAnimation(NoopMotion.swap, value: feel)
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.top, NoopSpace.s)
        .padding(.bottom, NoopSpace.s)
        .background(NoopHTMLColor.canvas.opacity(0.94))
        .noopAnimation(NoopMotion.swap, value: fill.isEmpty)
    }

    // MARK: Data

    private func set(_ item: LogItem, _ next: NoopJournalAnswer) {
        noopWithAnimation(NoopMotion.swap) {
            answers[item.id] = next
            fromLog.remove(item.id)
        }
    }

    /// Settles the morning's one question, and remembers it was asked.
    private func decide() {
        guard loaded, asked == nil else { return }
        let next = MorningQuestion.pick(
            feel: feel?.rawValue,
            rough: MorningQuestion.isRough(feel: feel?.rawValue, score: night.score, normal: usualScore),
            yesterdayEmpty: yesterdayEmpty, asked: asked)
        guard let next else { return }
        if next == .yesterday {
            Self.book.setIfChanged(MorningQuestion.quiet(after: nightDay, filled: false), forKey: Self.quietKey)
        }
        noopWithAnimation(NoopMotion.swap) { asked = next }
    }

    /// Yesterday holds nothing the wearer logged by hand, though they do keep a journal.
    private func readYesterday() async -> Bool {
        let quiet = Self.book.string(forKey: Self.quietKey)
        guard let end = Repository.dayKeyDate(nightDay), quiet.map({ nightDay > $0 }) ?? true else { return false }
        let from = Repository.localDayKey(calendar.date(byAdding: .day, value: -14, to: end) ?? end)
        let own = await repo.logEntries(from: from, to: nightDay).filter {
            !LogBook.isFilled($0) && ![LogBook.Source.health.rawValue, LogBook.Source.auto.rawValue].contains($0.source)
                && !LogCatalog.nightEvents.contains($0.item)
        }
        let nightCustoms = Set(nightCustomsRaw.split(separator: "\n").map(String.init))
        return MorningQuestion.asksAboutYesterday(
            nightDay, empty: !own.contains { $0.day == nightDay },
            keepsJournal: own.contains { LogCatalog.item(id: $0.item)?.when != .night && !nightCustoms.contains($0.item) },
            quietThrough: quiet)
    }

    private func load() async {
        let rows = await repo.logEntries(from: dayBefore, to: nightDay)
        var now: [String: NoopJournalAnswer] = [:], prior: [String: NoopJournalAnswer] = [:]
        for item in items + events {
            now[item.id] = NoopJournalPrefs.answer(item, in: rows.filter { $0.day == nightDay && $0.item == item.id })
            prior[item.id] = NoopJournalPrefs.answer(item, in: rows.filter { $0.day == dayBefore && $0.item == item.id })
        }
        stored = now
        before = prior

        // The food log's word, only where the row is still open.
        let sleep = Int((night.bed?.fellAsleep ?? night.span?.lowerBound
                         ?? night.endDate.addingTimeInterval(-night.asleepMin * 60)).timeIntervalSince1970)
        let days = await repo.foodDays(from: nightDay, to: night.dayKey)
        ateYesterday = !(days[nightDay]?.foods.isEmpty ?? true)
        fullDayStored = (try? await repo.storeHandle()?.foodDayMarks(deviceId: LogBook.deviceId, from: nightDay, to: nightDay))?[nightDay]
        fullDay = fullDayStored
        let foods = days.values.flatMap(\.foods).compactMap { entry, food -> LastNightPrefill.Food? in
            guard let start = entry.start else { return nil }
            return .init(start: start, kcal: food.nutrients.kcal, alcoholG: food.nutrients[.alcohol] ?? 0)
        }
        var logged: Set<String> = []
        if (now["alcohol"] ?? .none) == .none, items.contains(where: { $0.id == "alcohol" }),
           let drinks = LastNightPrefill.drinks(foods, sleep: sleep) {
            now["alcohol"] = .count(drinks)
            logged.insert("alcohol")
        }
        if (now["lateMeal"] ?? .none) == .none, items.contains(where: { $0.id == "lateMeal" }),
           LastNightPrefill.lateMeal(foods, sleep: sleep) {
            now["lateMeal"] = .yes
            logged.insert("lateMeal")
        }
        answers = now
        fromLog = logged

        yesterdayEmpty = await readYesterday()
        if night.score != nil {
            let scores = await repo.exploreSeries(key: "sleep_performance", source: "my-whoop", days: PersonalNormal.days)
            usualScore = PersonalNormal(scores.filter { $0.day < night.dayKey }.map(\.value))
        }
        loaded = true
        decide()
    }

    /// False when something could not be saved and the sheet stays open.
    @discardableResult
    private func save(copied: Set<String>) async -> Bool {
        guard !saving else { return false }
        saving = true
        if let feel { MorningCheckIns.set(feel.rawValue, day: night.dayKey, asleepMin: Int(night.asleepMin.rounded())) }
        // An event tapped off again: its note goes, and no "no" is written.
        for item in events where stored[item.id] == .yes && answers[item.id] != .yes {
            for q in item.questions { await repo.clearJournalAnswer(day: nightDay, question: q) }
        }
        for item in items + events {
            let a = answers[item.id] ?? .none
            guard a != .none, a != (stored[item.id] ?? .none) else { continue }
            await LogBook.$source.withValue(copied.contains(item.id) ? .copy : .journal) {
                switch a {
                case .yes:
                    await repo.saveJournalAnswer(day: nightDay, question: item.question, answeredYes: true)
                case .no:
                    await repo.saveJournalAnswer(day: nightDay, question: item.question, answeredYes: false)
                case .count(let n):
                    await repo.saveJournalNumeric(day: nightDay, question: item.question, value: Double(n))
                case .none, .score:
                    break
                }
            }
        }
        if fullDay != fullDayStored {
            do { try await repo.storeHandle()?.setFoodDayComplete(deviceId: LogBook.deviceId, day: nightDay, complete: fullDay) } catch {
                // The sheet stays open; the answers above are upserts, so saving again only repeats them.
                saving = false
                NoopToastCenter.shared.show(String(localized: "Your food answer could not be saved. Try again."),
                                            symbol: "exclamationmark.triangle")
                return false
            }
            NoopMaintenance.forget()
        }
        NoopHaptics.play(.save)
        onClose()
        return true
    }
}

/// Text first, icon after: the wake time reads "7:02 ☀".
private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) { configuration.title; configuration.icon }
    }
}

/// A plain drawn face: a ring, two eyes and a mouth that bends with `smile` (-1 down, 0 flat, 1 up).
private struct NoopFace: View {
    let smile: CGFloat
    let filled: Bool
    let tint: Color

    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2 - 1
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let ring = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            if filled { ctx.fill(ring, with: .color(tint)) }
            ctx.stroke(ring, with: .color(tint), lineWidth: 1.6)
            let ink: Color = filled ? NoopHTMLColor.canvas : tint
            for dx in [-0.34, 0.34] {
                let e = CGPoint(x: c.x + r * dx, y: c.y - r * 0.22)
                ctx.fill(Path(ellipseIn: CGRect(x: e.x - 1.8, y: e.y - 1.8, width: 3.6, height: 3.6)), with: .color(ink))
            }
            var mouth = Path()
            let y = c.y + r * 0.34 - smile * r * 0.06
            mouth.move(to: CGPoint(x: c.x - r * 0.38, y: y))
            mouth.addQuadCurve(to: CGPoint(x: c.x + r * 0.38, y: y), control: CGPoint(x: c.x, y: y + smile * r * 0.36))
            ctx.stroke(mouth, with: .color(ink), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}
#endif
