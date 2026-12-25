import Observation
import SwiftUI

/// The day the wearer trains for, as its card and its editor read it.
@MainActor
@Observable
final class NoopEventStore {
    static let shared = NoopEventStore()
    private(set) var event: EventCountdown?

    private init() { event = .load() }

    /// Nil deletes it.
    func set(_ new: EventCountdown?) {
        // The process that restored a backup still holds the old one.
        guard new != event, !LiveStoreReplacement.landed else { return }
        EventCountdown.save(new)
        event = new
    }

    /// Delete my account: it leaves memory with the settings that held it.
    func forget() { event = nil }
}

extension EventCountdown.Phase {
    var name: String {
        switch self {
        case .base: String(localized: "phase.base", defaultValue: "Base", comment: "First phase of training for a race: easy volume. Very short")
        case .build: String(localized: "phase.build", defaultValue: "Build", comment: "Second phase of training for a race: harder sessions. Very short")
        case .peak: String(localized: "phase.peak", defaultValue: "Peak", comment: "Third phase of training for a race: the hardest weeks. Very short")
        case .taper: String(localized: "phase.taper", defaultValue: "Taper", comment: "Last phase of training for a race: less training before the day. Very short")
        }
    }
}

/// The weeks up to a race or another day the wearer named: days to go, and the phase they are in.
struct NoopEventCard: View {
    static let section = NoopPageSection(id: "event-countdown", title: "Countdown to a day", detail: "The days to your race, and the phase you are in",
                                         topic: .load, theme: NoopThemeRecipe.clay.id)

    let event: EventCountdown?
    /// The day the page shows.
    let today: YearBarDay
    @Environment(\.noopKit) private var kit
    @State private var editing = false

    var body: some View {
        let look = kit ?? .aura, act = NoopAccent.page(NoopHTMLColor.blue), left = event?.left(on: today)
        Button { editing = true } label: {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                HStack(spacing: NoopSpace.s) {
                    Image(systemName: "flag.checkered").font(.system(size: 19, weight: .semibold)).foregroundStyle(act.fill)
                        .frame(width: 44, height: 44).background(Color(hex: look.card.raised), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        NoopKitTitle(recipe: look, text: event?.name ?? String(localized: "Training for a day?"), topic: .move, symbol: nil)
                        Text(verbatim: Self.line(event, today)).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if let left, left > 0 {
                        VStack(alignment: .trailing, spacing: 0) {
                            ForEach(Array(NoopDotFigure.parts(Self.days(left)).enumerated()), id: \.offset) { _, part in
                                switch part {
                                case .dots(let number): NoopOutlineFigure(text: number, size: 30).foregroundStyle(NoopHTMLColor.ink)
                                case .words(let word): Text(verbatim: word).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.inkSoft)
                                }
                            }
                        }
                        .fixedSize()
                    }
                }
                if (left ?? 1) > 0 { Canvas { draw($0, $1, look) }.frame(height: 30) }
                if (left ?? -1) < 0 {
                    HStack(spacing: NoopSpace.s) {
                        Text(event == nil ? "You can move every date." : "Name the next one when you know it.")
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Text("Add the day").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(act.ink)
                            .padding(.horizontal, NoopSpace.m).frame(minHeight: 38).background(act.fill, in: Capsule())
                    }
                }
            }
            .padding(NoopSpace.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .noopCardFill(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: event?.name ?? String(localized: "Training for a day?")))
        .accessibilityValue(Text(verbatim: [left.flatMap { $0 > 0 ? Self.days($0) : nil }, Self.line(event, today)].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityHint(Text((left ?? -1) < 0 ? "Add the day" : "Edit"))
        // A day that has passed makes room for the next one.
        .sheet(isPresented: $editing) { NoopEventEditor(event: (left ?? -1) < 0 ? nil : event, passed: (left ?? 0) < 0).noopSheet() }
    }

    /// "115 days", in the wearer's language: the word agrees with the number.
    private static func days(_ left: Int) -> String { String(localized: "countdown.days \(left)") }

    /// "Sun, 18 Apr · Base, week 4 of 8".
    static func line(_ event: EventCountdown?, _ today: YearBarDay) -> String {
        guard let event else { return String(localized: "Name it, and see the weeks before it") }
        let date = date(event.day).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(AppLanguage.activeLocale)), left = event.left(on: today)
        let rest: String
        if left == 0 {
            rest = String(localized: "today")
        } else if left < 0 {
            rest = String(localized: "the day has passed")
        } else if let now = event.running(on: today) {
            rest = String(localized: "\(now.phase.name), week \(now.week) of \(now.of)")
        } else {
            let first = Self.date(event.start(.base)).formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.activeLocale))
            rest = String(localized: "the plan begins \(first)")
        }
        return date + " \u{00B7} " + rest
    }

    static func date(_ day: YearBarDay) -> Date { Repository.dayKeyDate(day.key) ?? Date() }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ look: NoopThemeRecipe) {
        // Without a day, the usual plan in its own proportions.
        let plan = event ?? EventCountdown(name: "", day: YearBarDay(2027, 6, 1), today: YearBarDay(2027, 1, 1))
        let running = event?.running(on: today)?.phase, phases = EventCountdown.Phase.allCases.filter { plan.days($0) > 0 }
        let first = plan.start(.base).number, whole = CGFloat(max(1, plan.day.number - first))
        var words: [(text: GraphicsContext.ResolvedText, box: CGRect, on: Bool)] = []
        for (i, phase) in phases.enumerated() {
            let from = size.width * CGFloat(plan.start(phase).number - first) / whole + (i > 0 ? 2 : 0)
            let to = size.width * CGFloat(plan.end(phase).number - first) / whole - (i < phases.count - 1 ? 2 : 0), on = phase == running
            context.fill(Path(roundedRect: CGRect(x: from, y: 0, width: max(2, to - from), height: 8), cornerRadius: min(4, max(1, (to - from) / 2))),
                         with: .color(on ? look.tone(.move) : Color(hex: look.card.raised)))
            let text = context.resolve(Text(verbatim: phase.name).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: on ? .bold : .regular))
                .foregroundStyle(on ? NoopHTMLColor.ink : NoopHTMLColor.inkSoft)), fit = text.measure(in: size)
            words.append((text, CGRect(x: max(0, min(from, size.width - fit.width)), y: 13, width: fit.width, height: fit.height), on))
        }
        // The last name ends with the bar. A name too long for its phase moves left, under the one before it.
        for i in words.indices.reversed() {
            let end = i == words.count - 1 ? size.width : words[i + 1].box.minX - 6
            words[i].box.origin.x = max(0, min(words[i].box.minX, end - words[i].box.width))
        }
        // With no room even so, the running phase keeps its name and the one in its way goes without.
        var taken: [CGRect] = []
        for word in words.sorted(by: { $0.on && !$1.on }) where !taken.contains(where: { $0.insetBy(dx: -4, dy: 0).intersects(word.box) }) {
            context.draw(word.text, in: word.box)
            taken.append(word.box)
        }
    }
}

/// Names the day, moves it and its phases, or deletes it.
struct NoopEventEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: EventCountdown
    /// A new day's phases follow its date until the wearer moves one.
    @State private var moved = false
    @State private var asking = false
    private let isNew: Bool
    /// A day already stored has passed, and the new one takes its place.
    private let passed: Bool

    init(event: EventCountdown?, passed: Bool) {
        let today = YearBarDay(Date())
        isNew = event == nil
        self.passed = passed && event == nil
        _draft = State(initialValue: event ?? EventCountdown(name: "", day: today.adding(EventCountdown.length), today: today))
    }

    private var name: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                TextField("Name of the day", text: $draft.name)
                    .submitLabel(.done)
                    .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                    .padding(.horizontal, NoopSpace.m).frame(minHeight: 48)
                    .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                NoopDiscCard {
                    let today = YearBarDay(Date())
                    row(String(localized: "The day"), draft.day, in: min(today, draft.day)...today.adding(1_100)) { date in
                        if isNew, !moved { draft = EventCountdown(name: draft.name, day: date, today: today) } else { draft.move(to: date) }
                    }
                }
                VStack(alignment: .leading, spacing: NoopSpace.xs) {
                    NoopSectionLabel("Each phase starts on")
                    NoopDiscCard {
                        ForEach(EventCountdown.Phase.allCases, id: \.self) { phase in
                            if phase != .base { Divider().overlay(NoopHTMLColor.border) }
                            row(phase.name, draft.start(phase), in: draft.room(phase)) { draft.move(phase, to: $0); moved = true }
                        }
                    }
                }
                NoopActionButton(title: "Save", enabled: !name.isEmpty) {
                    draft.name = name
                    NoopEventStore.shared.set(draft)
                    NoopHaptics.play(.save)
                    dismiss()
                }
                if !isNew || passed { NoopActionButton(title: passed ? "Delete the day that has passed" : "Delete this day", variant: .destructive) { asking = true } }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .noopSheetHeader { NoopSheetHeader(title: isNew ? "Add the day" : "Your day to train for") { dismiss() } }
        .background(NoopCanvasFill())
        .confirmationDialog("Delete this day?", isPresented: $asking, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                NoopEventStore.shared.set(nil)
                NoopHaptics.play(.remove)
                dismiss()
            }
        } message: {
            Text("Its name and its dates are removed from this phone.")
        }
    }

    private func row(_ title: String, _ day: YearBarDay, in range: ClosedRange<YearBarDay>, _ set: @escaping (YearBarDay) -> Void) -> some View {
        DatePicker(selection: Binding(get: { NoopEventCard.date(day) }, set: { set(YearBarDay($0)) }),
                   in: NoopEventCard.date(range.lowerBound)...NoopEventCard.date(range.upperBound), displayedComponents: .date) {
            Text(verbatim: title).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
        }
        .tint(NoopAccent.page(NoopHTMLColor.blue).fill)
        .frame(minHeight: 52)
    }
}
