import SwiftUI

// MARK: - Plans on the Timeline
//
// A plan looks like what it will become, drawn in outline: a dashed edge, a quiet icon, and a ring to tick.
// Ticked, the ring fills; a plan that names something to log becomes that entry.

extension NoopPlan {
    /// The icon and colour it wears: the catalog item it names, or a task of its own.
    var display: LogItem {
        if let item, let known = LogCatalog.item(id: item) { return known }
        if let item, item.hasPrefix("q:") { return LogCatalog.custom(question: String(item.dropFirst(2))) }
        // A task of its own wears what its name suggests ("Shower", "Run"), else Aura's periwinkle.
        let suggested = LogCatalog.match(forName: title) != nil
        return LogItem(id: item ?? "plan", name: title, symbol: symbol ?? (suggested ? LogCatalog.symbol(forName: title) : "checklist"),
                       group: .custom, when: .day, kind: .yesNo, aliases: [], questions: [],
                       colorKey: suggested ? nil : "periwinkle")
    }

    /// Ticking it writes a log entry: catalog items and your own, never a sport (that is a session).
    var logs: Bool {
        guard let item else { return false }
        return LogCatalog.item(id: item) != nil || item.hasPrefix("q:")
    }
}

/// The ring a plan is ticked with: an outline, then a fill with a check.
struct NoopPlanCheck: View {
    let done: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(done ? tint : NoopHTMLColor.muted, lineWidth: 1.5)
                Circle().fill(tint).scaleEffect(done ? 1 : 0.2).opacity(done ? 1 : 0)
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(NoopHTMLColor.canvas)
                    .scaleEffect(done ? 1 : 0.4)
                    .opacity(done ? 1 : 0)
            }
            .frame(width: 26, height: 26)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .animation(.spring(duration: 0.32, bounce: 0.35), value: done)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .sensoryFeedback(.success, trigger: done) { _, now in now }
        .accessibilityLabel(done ? "Done" : "Mark done")
        .accessibilityAddTraits(done ? .isSelected : [])
    }
}

/// A planned slot on the rail: as tall as its time, its clock down the side, a ring to tick.
struct NoopPlanRow: View {
    let plan: NoopPlan
    let day: String
    let editing: Bool
    let toggle: () -> Void
    let open: () -> Void

    var body: some View {
        let item = plan.display
        let done = plan.isDone(on: day)
        let start = plan.start(on: day) ?? 0
        let end = plan.end(on: day) ?? start
        let height = end > start ? NoopLasting.height(seconds: end - start) : NoopSlotPill.height
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 5) {
                Text(NoopPlanRow.clock(start))
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                    .foregroundStyle(NoopQuietInk())
                    .padding(.top, 2)
                Rectangle().fill(Color.white.opacity(0.09)).frame(width: 1).frame(maxHeight: .infinity)
                if end > start {
                    Text(NoopPlanRow.clock(end))
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                        .foregroundStyle(NoopQuietInk())
                        .padding(.bottom, 10)
                }
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: 44, height: height + 8)
            HStack(alignment: end > start ? .top : .center, spacing: 12) {
                NoopTimelineIcon(kind: item.timelineIcon, side: 36, dimmed: !done)
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.title.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(done ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                        .strikethrough(done && !plan.logs, color: NoopHTMLColor.muted)
                    HStack(spacing: 5) {
                        Text(timeLine(start: start, end: end))
                            .monospacedDigit()
                        if plan.repeats != .once {
                            Image(systemName: "arrow.trianglehead.2.clockwise").font(.system(size: 10, weight: .semibold))
                        }
                        if !plan.alerts.isEmpty {
                            Image(systemName: "bell.fill").font(.system(size: 9, weight: .semibold))
                        }
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.top, end > start ? 2 : 0)
                Spacer(minLength: 0)
                NoopPlanCheck(done: done, tint: item.tint, action: toggle)
                    .padding(.top, end > start ? -4 : 0)
                    .padding(.trailing, -8)
            }
            .padding(.leading, 9).padding(.trailing, 14).padding(.vertical, end > start ? 12 : 4)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: end > start ? .topLeading : .leading)
            .background {
                RoundedRectangle(cornerRadius: NoopSlotPill.height / 2, style: .continuous)
                    .fill(Color.white.opacity(editing ? 0.08 : 0.025))
            }
            .overlay {
                RoundedRectangle(cornerRadius: NoopSlotPill.height / 2, style: .continuous)
                    .strokeBorder(done ? item.tint.opacity(0.35) : Color.white.opacity(0.16),
                                  style: StrokeStyle(lineWidth: 1, dash: done ? [] : [5, 4]))
            }
            .contentShape(RoundedRectangle(cornerRadius: NoopSlotPill.height / 2, style: .continuous))
            .noopPressableCard(open)
            .accessibilityLabel("Planned: \(plan.title), \(timeLine(start: start, end: end))")
            .accessibilityAction(named: done ? "Mark not done" : "Mark done", toggle)
            .padding(.bottom, 8)
        }
    }

    private func timeLine(start: Int, end: Int) -> String {
        guard end > start else { return NoopPlanRow.clock(start) }
        return "\(NoopPlanRow.clock(start)) – \(NoopPlanRow.clock(end)) · \(NoopLasting.label((end - start) / 60))"
    }

    static func clock(_ ts: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(ts)).formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute())
    }
}

/// A plan with no time, on the day's shelf: a chip with its ring.
struct NoopPlanChip: View {
    let plan: NoopPlan
    let day: String
    let toggle: () -> Void
    let open: () -> Void

    var body: some View {
        let item = plan.display
        let done = plan.isDone(on: day)
        HStack(spacing: 2) {
            Button(action: open) {
                HStack(spacing: 5) {
                    NoopLogIcon(item: item, lit: done, size: 12).frame(width: 16, height: 16)
                    Text(plan.title.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                        .foregroundStyle(done ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                        .strikethrough(done && !plan.logs, color: NoopHTMLColor.muted)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
                .padding(.leading, 11)
                .frame(height: 36)
            }
            .buttonStyle(NoopPlainHitStyle())
            NoopPlanCheck(done: done, tint: item.tint, action: toggle)
                .scaleEffect(0.8)
                .frame(width: 34, height: 36)
        }
        .padding(.trailing, 2)
        .overlay {
            Capsule().strokeBorder(done ? item.tint.opacity(0.35) : Color.white.opacity(0.16),
                                   style: StrokeStyle(lineWidth: 1, dash: done ? [] : [5, 4]))
        }
    }
}

/// The day something is on, with the system's compact calendar behind it.
struct NoopDateRow: View {
    let title: String
    @Binding var date: Date
    /// The last day offered; none for a plan.
    var last: Date? = nil

    var body: some View {
        HStack {
            Label(title.noopLocalized, systemImage: "calendar")
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
            Spacer()
            DatePicker(title.noopLocalized, selection: $date, in: ...(last ?? .distantFuture), displayedComponents: .date)
                .labelsHidden()
        }
        .frame(minHeight: 44)
    }
}

// MARK: - Editing a plan

/// Everything about a plan in one sheet: what, when and for how long, when to nudge, how often.
struct NoopPlanSheet: View {
    let original: NoopPlan
    let day: String
    let save: (NoopPlan) -> Void
    /// Save for this day of a repeat only.
    let saveDay: (NoopPlan) -> Void
    let skip: () -> Void
    let delete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var plan: NoopPlan
    @State private var start: Date
    @State private var length: Int?
    @State private var timed: Bool
    /// The day a one-off is on. A repeat keeps its days.
    @State private var date: Date
    /// A changed repeat, waiting to hear which days it is for.
    @State private var asking = false

    init(plan: NoopPlan, day: String, save: @escaping (NoopPlan) -> Void, saveDay: @escaping (NoopPlan) -> Void, skip: @escaping () -> Void, delete: @escaping () -> Void) {
        self.original = plan
        self.day = day
        self.save = save
        self.saveDay = saveDay
        self.skip = skip
        self.delete = delete
        _plan = State(initialValue: plan)
        let base = NoopPlan.date(day) ?? Calendar.current.startOfDay(for: Date())
        _start = State(initialValue: base.addingTimeInterval(TimeInterval((plan.minute ?? 9 * 60) * 60)))
        _length = State(initialValue: plan.length.map { $0 * 60 })
        _timed = State(initialValue: plan.minute != nil)
        _date = State(initialValue: base)
    }

    private var tint: Color { plan.display.tint }

    private static let alertChoices: [(minutes: Int, label: String)] = [
        (0, String(localized: "As it starts")), (5, "5m before"), (15, "15m before"), (30, "30m before"), (NoopPlan.atEnd, String(localized: "As it ends")),
    ]
    private static let repeatChoices: [(value: NoopPlan.Repeat, label: String)] = [
        (.once, "Once"), (.daily, "Every day"), (.weekdays, "Weekdays"), (.weekly, "Every week"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                HStack(spacing: 12) {
                    NoopLogTile(symbol: plan.display.symbol, tint: tint, side: 44, picture: plan.display.picture)
                    if plan.item == nil {
                        TextField("What's the plan?", text: $plan.title)
                            .font(NoopHTMLFont.outfit(NoopType.title3))
                            .foregroundStyle(NoopHTMLColor.ink)
                            .submitLabel(.done)
                    } else {
                        Text(plan.title.noopLocalized)
                            .font(NoopHTMLFont.outfit(NoopType.title3))
                            .foregroundStyle(NoopHTMLColor.ink)
                    }
                    Spacer(minLength: 0)
                }
                if timed {
                    NoopTimesEditor(start: $start, length: $length, tint: tint)
                        .padding(NoopSpace.s)
                        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                Toggle(isOn: Binding(get: { timed }, set: { on in noopWithAnimation(NoopMotion.settle) { timed = on } })) {
                    Text("At a set time")
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.ink)
                }
                .tint(tint)
                .padding(.horizontal, 4)
                if timed {
                    section("Remind me") {
                        ForEach(Self.alertChoices, id: \.minutes) { choice in
                            if choice.minutes != NoopPlan.atEnd || length != nil {
                                NoopChip(title: choice.label, systemImage: plan.alerts.contains(choice.minutes) ? "bell.fill" : nil,
                                         isOn: plan.alerts.contains(choice.minutes)) {
                                    if plan.alerts.contains(choice.minutes) { plan.alerts.removeAll { $0 == choice.minutes } }
                                    else { plan.alerts.append(choice.minutes) }
                                }
                            }
                        }
                    }
                }
                if plan.repeats == .once, !original.isDone(on: day) {
                    NoopDateRow(title: "Day", date: $date)
                        .padding(.horizontal, NoopSpace.s)
                        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                }
                section("Repeat") {
                    ForEach(Self.repeatChoices, id: \.value) { choice in
                        NoopChip(title: choice.label, isOn: plan.repeats == choice.value) { plan.repeats = choice.value }
                    }
                }
                VStack(spacing: 0) {
                    if original.repeats != .once {
                        footerButton("Skip this day", symbol: "forward", role: nil) { skip(); dismiss() }
                        Divider().overlay(Color.white.opacity(0.06))
                    }
                    footerButton(original.repeats == .once ? "Delete" : "Delete every day", symbol: "trash", role: .destructive) {
                        delete(); dismiss()
                    }
                }
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.bottom, NoopSpace.xl)
        }
        .scrollDismissesKeyboard(.interactively)
        .noopSheetHeader {
            NoopSheetHeader(title: day == NoopPlan.key(Date()) ? String(localized: "Plan for today")
                                : (NoopPlan.date(day)?.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()) ?? day),
                            closeLabel: "Cancel", close: { dismiss() }) {
                NoopSheetAction(title: "Save", enabled: true) {
                    // A new Repeat is for every day by itself; anything else could be for this day alone.
                    if original.repeats != .once, plan.repeats == original.repeats, edited != original {
                        asking = true
                    } else {
                        finish(save)
                    }
                }
                .confirmationDialog("Change which days?", isPresented: $asking, titleVisibility: .visible) {
                    Button("This day only") { finish(saveDay) }
                    Button("All days") { finish(save) }
                }
            }
        }
        .background(NoopCanvasFill())
        .environment(\.noopAccent, NoopAccent.of(tint))
        .sensoryFeedback(.selection, trigger: plan.alerts)
        .sensoryFeedback(.selection, trigger: plan.repeats)
    }

    /// The plan as the sheet has it now.
    private var edited: NoopPlan {
        var next = plan
        if next.repeats == .once { next.day = NoopPlan.key(date) }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: start)
        next.minute = timed ? (parts.hour ?? 0) * 60 + (parts.minute ?? 0) : nil
        next.length = timed ? length.map { $0 / 60 } : nil
        if !timed { next.alerts = [] }
        if next.title.trimmingCharacters(in: .whitespaces).isEmpty { next.title = original.title }
        return next
    }

    private func finish(_ save: (NoopPlan) -> Void) {
        let next = edited
        if !next.alerts.isEmpty { NoopPlanAlerts.askIfNeeded() }
        save(next)
        dismiss()
    }

    private func footerButton(_ title: String, symbol: String, role: ButtonRole?, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                Spacer()
            }
            .foregroundStyle(role == .destructive ? NoopHTMLColor.red : NoopHTMLColor.ink)
            .padding(.horizontal, NoopSpace.m)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopPlainHitStyle())
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.noopLocalized.uppercased())
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(NoopQuietInk())
                .padding(.leading, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: NoopSpace.xxs + 2) { content() }
            }
            .scrollClipDisabled()
        }
    }
}
