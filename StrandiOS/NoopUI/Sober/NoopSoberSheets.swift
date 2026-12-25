#if os(iOS)
import SwiftUI
import Contacts
import ContactsUI
import StrandAnalytics
import WhoopStore

// MARK: - Sober: the page's sheets (22 Dec 2026): a slip, what the wearer wrote, and everything since the quit

/// "It happens. You keep the 23 days." When it was, then two choices of one size. Shown in a sheet from the page, and as
/// the next step of the urge screen after "I had some".
struct NoopSoberSlip: View {
    let counter: DetoxLog.State
    let now: Int
    /// The earliest the slip can have been, when that is not the counter's start.
    var from: Int? = nil
    let save: (_ kept: Bool, _ at: Date, _ trigger: SoberUrge.Trigger?) -> Void
    @State private var at = Date()
    @State private var trigger: SoberUrge.Trigger?
    @State private var lift: NoopChipLift?

    var body: some View {
        // From the urge screen while Sober is locked: the same questions and choices, with nothing of the habit.
        let hides = SoberLock.shared.hides, days = counter.days(now: now), tint = hides ? NoopHTMLColor.blue : counter.target.tint
        let plan = SoberStore.shared.shown.plans[counter.id], pack = hides ? .general : SoberPack.of(counter.target, plan: plan)
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            Text(verbatim: days == 0 ? String(localized: "It happens.")
                 : days == 1 ? String(localized: "It happens. You keep the day.")
                 : String(localized: "It happens. You keep the \(NoopSoberText.free(seconds: days * SoberMath.day))."))
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular)).foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            if days > 0, !hides {
                // What stays, whatever is chosen below.
                NoopChipCase(counter: counter, plan: plan, now: now, latest: 3, ahead: false, out: lift) { lift = $0 }
                    .noopChipStage($lift)
            }
            if counter.longest >= SoberMath.day, !hides {
                Text(String(localized: "Your longest: \(NoopSoberText.free(seconds: counter.longest)). It stays."))
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
            DatePicker("When", selection: $at, in: Date(timeIntervalSince1970: TimeInterval(from ?? min(counter.started, now)))...max(Date(), Date(timeIntervalSince1970: TimeInterval(from ?? 0))),
                       displayedComponents: [.date, .hourAndMinute])
                .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                .tint(tint)
            NoopSoberTriggers(picked: $trigger, tint: tint)
            if let note = NoopSoberSafety.besideSlip(pack, drug: SoberDrug.of(counter.target, plan: plan), locked: hides) { NoopSoberSafetyNote(note: note) }
            Label { Text(verbatim: pack.slipLine).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "arrow.forward.circle.fill") }
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
            VStack(spacing: NoopSpace.s) {
                NoopActionButton(title: "Start again", variant: .secondary) { save(false, min(at, Date()), trigger) }
                NoopActionButton(title: "Note it, keep counting", variant: .secondary) { save(true, min(at, Date()), trigger) }
            }
            Link(destination: NoopSoberSupportLink.url(pack)) {
                Text("Talk to someone")
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                    .frame(maxWidth: .infinity)
                    .noopHitTarget()
            }
            .accessibilityHint("Opens a list of free, confidential helplines")
        }
    }
}

/// "What was going on?", optional: one of four, a second tap takes it back.
struct NoopSoberTriggers: View {
    @Binding var picked: SoberUrge.Trigger?
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Text("What was going on?")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            NoopFlowLayout(spacing: NoopSpace.s) {
                ForEach(SoberUrge.Trigger.allCases) { t in
                    NoopChip(title: t.title, isOn: picked == t, size: .medium) { picked = picked == t ? nil : t }
                }
            }
        }
        .environment(\.noopAccent, NoopAccent(fill: tint, ink: NoopHTMLColor.canvas))
        .sensoryFeedback(.selection, trigger: picked)
    }
}

/// "What helped?", optional, once an urge has passed.
struct NoopSoberHelped: View {
    @Binding var picked: SoberUrge.Help?
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Text("What helped?")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            NoopFlowLayout(spacing: NoopSpace.s) {
                ForEach(SoberUrge.Help.allCases) { h in
                    NoopChip(title: h.title, isOn: picked == h, size: .medium) { picked = picked == h ? nil : h }
                }
            }
        }
        .environment(\.noopAccent, NoopAccent(fill: tint, ink: NoopHTMLColor.canvas))
        .sensoryFeedback(.selection, trigger: picked)
    }
}

extension Repository {
    /// Saves a slip, says what it did, and keeps Undo in reach. What was going on goes on an urge row: the one the slip
    /// came from, else one of its own. The two share the end of their ids, so they are read as one event (`SoberMoment`).
    /// `ended` is the row of a counter this slip brings back: Undo ends it again.
    func saveSoberSlip(_ counter: DetoxLog.State, kept: Bool, at: Date, trigger: SoberUrge.Trigger?, urge: LogEntryRow? = nil,
                       ended: LogEntryRow? = nil) async {
        let day = NoopCycleDay.day(for: at)
        var felt = urge ?? (trigger == nil ? nil : SoberUrge.row(counter.target, at: at, day: day))
        let event = felt.map { String($0.id.dropFirst(DetoxLog.urgeItem.count + 1)) } ?? UUID().uuidString
        guard let slip = await logDetoxSlip(counter.target, kept: kept, day: day, at: at, event: event, gapFrom: ended?.end) else { return }
        NoopBiscuitStage.note(.gentle)
        felt?.answer = false
        let end = felt?.end ?? felt?.start
        felt?.end = end
        felt?.unit = trigger?.rawValue
        let noted = felt
        if let noted { await saveSoberUrge(noted) }
        NoopToastCenter.shared.show(kept ? String(localized: "Noted. Your count goes on.") : String(localized: "A fresh start. Your best is kept."),
                                    symbol: "arrow.counterclockwise", tint: counter.target.tint,
                                    actions: [.init(title: String(localized: "Undo")) {
            NoopHaptics.play(.cancel)
            Task {
                _ = await self.deleteLogEntry(slip)
                if let urge { await self.saveSoberUrge(urge) } else if let noted { _ = await self.deleteLogEntry(noted) }
                if let ended { await self.saveSoberRow(ended) }
            }
        }])
    }
}

/// One thing the wearer wrote for a counter: the reason, what to do instead, or who to reach. The hard hours and the treat
/// are parts of the same plan with sheets of their own (`NoopSoberHoursSheet`, `NoopSoberTreatSheet`).
struct NoopSoberPlanSheet: View {
    enum Part: String, CaseIterable, Identifiable {
        case reason, plan, person, hours, treat
        var id: String { rawValue }

        var title: String {
            switch self {
            case .reason: "Your reason"
            case .plan: "What you do instead"
            case .person: "Someone to reach"
            case .hours: "When it is hardest"
            case .treat: "Your treat"
            }
        }

        var detail: String {
            switch self {
            case .reason: "One line, in your words. It is for you."
            case .plan: "When an urge comes, this shows first."
            case .person: "Call or message them from the urge screen."
            case .hours: "Aura shows your plan before those hours."
            case .treat: "Something to buy with what you keep."
            }
        }

        var symbol: String {
            switch self {
            case .reason: "heart.fill"
            case .plan: "figure.walk"
            case .person: "person.fill"
            case .hours: "clock.fill"
            case .treat: "gift.fill"
            }
        }

        func filled(_ plan: SoberPlan) -> Bool {
            switch self {
            case .reason: plan.reason != nil
            case .plan: plan.plan != nil
            case .person: plan.person != nil
            case .hours: plan.hour != nil
            case .treat: plan.treat != nil
            }
        }
    }

    let part: Part
    let tint: Color
    let save: (SoberPlan) -> Void
    @State private var plan: SoberPlan
    @State private var text: String
    @State private var phone: String
    @State private var onChips: Bool
    @FocusState private var typing: Bool

    init(part: Part, plan: SoberPlan, tint: Color, save: @escaping (SoberPlan) -> Void) {
        self.part = part
        self.tint = tint
        self.save = save
        _plan = State(initialValue: plan)
        _text = State(initialValue: (part == .reason ? plan.reason : part == .plan ? plan.plan : plan.person?.name) ?? "")
        _phone = State(initialValue: plan.person?.phone ?? "")
        _onChips = State(initialValue: plan.reasonOnChips ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                Text(part.title.noopLocalized)
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular)).foregroundStyle(NoopHTMLColor.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(part.detail.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if part == .person {
                NoopActionButton(title: "Choose from contacts", systemImage: "person.crop.circle", variant: .secondary) {
                    NoopSoberContacts.choose { text = $0.name; phone = $0.phone }
                }
                TextField("", text: $text, prompt: prompt("Name"))
                    .textContentType(.name)
                    .modifier(NoopSoberField())
                    .accessibilityLabel("Name")
                TextField("", text: $phone, prompt: prompt("Phone number"))
                    .keyboardType(.phonePad).textContentType(.telephoneNumber)
                    .modifier(NoopSoberField())
                    .accessibilityLabel("Phone number")
            } else {
                TextField("", text: $text, prompt: prompt(part == .reason ? "I want to be there in the mornings." : "I put my shoes on and walk to the park."), axis: .vertical)
                    .lineLimit(3...6)
                    .focused($typing)
                    .modifier(NoopSoberField())
                    .accessibilityLabel(Text(verbatim: part.title.noopLocalized))
            }
            if part == .reason {
                HStack(spacing: NoopSpace.s) {
                    Text("Engrave it on the back of your chips")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: NoopSpace.xs)
                    NoopSwitch(isOn: onChips, label: "Engrave it on the back of your chips") { onChips.toggle() }
                }
            }
            NoopActionButton(title: "Save", enabled: part != .person || text.isEmpty == phone.isEmpty) {
                NoopHaptics.play(.save)
                save(written)
            }
            .environment(\.noopAccent, NoopAccent(fill: tint, ink: NoopHTMLColor.canvas))
        }
        .padding(NoopSpace.l)
        .onAppear { typing = part != .person }
    }

    private func prompt(_ key: String) -> Text { Text(key.noopLocalized).foregroundStyle(NoopHTMLColor.copy) }

    private var written: SoberPlan {
        func filled(_ s: String) -> String? {
            let s = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return s.isEmpty ? nil : s
        }
        var next = plan
        switch part {
        case .reason:
            next.reason = filled(text)
            next.reasonOnChips = onChips ? true : nil
        case .plan: next.plan = filled(text)
        case .person:
            next.person = filled(text).flatMap { name in filled(phone).map { SoberPlan.Person(name: name, phone: $0) } }
        case .hours, .treat: break
        }
        return next
    }
}

/// The phone's own contact picker, over the sheet that asks. It needs no permission: Aura gets the one number the wearer
/// taps. Presented by UIKit, since the picker closes itself and would take a SwiftUI sheet around it along.
@MainActor
private final class NoopSoberContacts: NSObject, @preconcurrency CNContactPickerDelegate {
    /// The picker holds its delegate weakly; this one lives until the next pick.
    private static var asking: NoopSoberContacts?
    private let pick: (SoberPlan.Person) -> Void

    private init(pick: @escaping (SoberPlan.Person) -> Void) { self.pick = pick }

    static func choose(_ pick: @escaping (SoberPlan.Person) -> Void) {
        guard var top = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first?
            .windows.first(where: \.isKeyWindow)?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let me = NoopSoberContacts(pick: pick)
        asking = me
        let picker = CNContactPickerViewController()
        picker.displayedPropertyKeys = [CNContactPhoneNumbersKey]
        picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        picker.delegate = me
        top.present(picker, animated: true)
    }

    func contactPicker(_ picker: CNContactPickerViewController, didSelect property: CNContactProperty) {
        guard let number = property.value as? CNPhoneNumber else { return }
        let name = CNContactFormatter.string(from: property.contact, style: .fullName) ?? number.stringValue
        pick(SoberPlan.Person(name: name, phone: number.stringValue))
    }
}

/// Everything since the quit: what was saved, what changed in the wearer's nights, and what the research says.
struct NoopSoberDetailsSheet: View {
    let counter: DetoxLog.State
    let comparison: DetoxLog.Comparison?
    let plan: SoberPlan?
    let now: Int

    var body: some View {
        let seconds = counter.seconds(now: now)
        ScrollView {
            VStack(spacing: NoopSpace.cardGap) {
                figures(seconds: seconds)
                treat(seconds: seconds)
                if let comparison { NoopSoberBodyCard(counter: counter, comparison: comparison) }
                NoopSoberFactsCard(counter: counter, pack: SoberPack.of(counter.target, plan: plan), now: now)
            }
            .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.xl)
        }
        .scrollIndicators(.hidden)
        .noopPageSheetHeader("Since you quit")
        .background(NoopCanvasFill())
    }

    /// Money, time and the best stretch, those there are.
    @ViewBuilder private func figures(seconds: Int) -> some View {
        let shown = tiles(seconds: seconds)
        if !shown.isEmpty {
            HStack(spacing: NoopSpace.s) {
                ForEach(shown, id: \.label) { tile in
                    VStack(spacing: 2) {
                        Text(verbatim: tile.value).font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
                            .foregroundStyle(NoopHTMLColor.ink).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        Text(verbatim: tile.label).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                            .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, NoopSpace.m).padding(.horizontal, NoopSpace.xs)
                    .modifier(NoopStackSurface(radius: NoopRadius.card))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// How far the money goes towards the treat.
    @ViewBuilder private func treat(seconds: Int) -> some View {
        if let text = NoopSoberText.treat(counter, plan, now: now), let price = plan?.treat?.price, let perDay = counter.setup.moneyPerDay {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                NoopSectionLabel("Your treat", color: NoopHTMLColor.copy)
                Text(verbatim: text).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                ProgressView(value: min(1, SoberMath.saved(perDay: perDay, seconds: seconds) / price)).tint(counter.target.tint)
                    .accessibilityHidden(true)
            }
            .noopSoberCard()
        }
    }

    private func tiles(seconds: Int) -> [(value: String, label: String)] {
        var tiles: [(value: String, label: String)] = []
        if let perDay = counter.setup.moneyPerDay {
            tiles.append((NoopSoberText.money(SoberMath.saved(perDay: perDay, seconds: seconds), currency: counter.setup.currency), String(localized: "saved")))
        }
        if let minutes = counter.setup.minutesPerDay {
            tiles.append((NoopSoberText.time(minutes: Int(SoberMath.saved(perDay: minutes, seconds: seconds))), String(localized: "of your time back")))
        }
        if counter.longest / SoberMath.day > counter.days(now: now) {
            tiles.append((NoopSoberText.free(seconds: counter.longest), String(localized: "your best stretch")))
        }
        return tiles
    }
}
#endif
