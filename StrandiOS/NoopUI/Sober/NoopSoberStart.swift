#if os(iOS)
import SwiftUI
import StrandAnalytics

// MARK: - Sober: the start (22 Dec 2026)
//
// One question, "What do you want to be free of?", then quit or cut down, since when, what to know before stopping, and
// Start. With no counter it is the page itself; "Add a counter" shows it in a sheet. The tap picks the pack.

/// What the wearer chose to start.
struct NoopSoberStarting {
    var target: DetoxLog.Target
    var quit: Date
    var setup = DetoxLog.Setup()
    var plan = SoberPlan()
    /// Set when it is a cut-down goal and not a counter.
    var goal: SoberGoal.Setup?
}

struct NoopSoberStart: View {
    let taken: [(target: DetoxLog.Target, pack: SoberPack)]
    /// What the wearer counted before, and what is on a break: picking one of them offers it back first.
    let before: [(target: DetoxLog.Target, pack: SoberPack)]
    let bringBack: (DetoxLog.Target) -> Void
    /// Scrolls to what a pick opened (`below`): the grid fills the screen, so it stands under the edge.
    let show: () -> Void
    let start: (NoopSoberStarting) -> Void
    static let below = "sober-start"
    @State private var pack: SoberPack?
    @State private var drug: SoberDrug?
    @State private var name = ""
    @State private var cuts: Bool
    @State private var goal: SoberGoal.Setup
    /// Whether the counter also counts its `optionalItem`; nil is the habit's own default.
    @State private var also: Bool?
    /// The time picked; nil is now, however long the page has been open.
    @State private var quit: Date?
    @FocusState private var typing: Bool

    init(taken: [(target: DetoxLog.Target, pack: SoberPack)], picked: SoberPack? = nil, cuts: Bool = false,
         before: [(target: DetoxLog.Target, pack: SoberPack)] = [],
         bringBack: @escaping (DetoxLog.Target) -> Void, show: @escaping () -> Void, start: @escaping (NoopSoberStarting) -> Void) {
        self.taken = taken
        self.before = before
        self.bringBack = bringBack
        self.show = show
        self.start = start
        _pack = State(initialValue: picked)
        _cuts = State(initialValue: cuts)
        _goal = State(initialValue: Self.first(picked ?? .general))
    }

    private var target: DetoxLog.Target? {
        switch pack {
        case .general?: DetoxLog.Target.named(name)
        case .drugs?: drug?.target
        default: pack?.target
        }
    }
    /// A habit typed under Something else is given its own pack's words and safety.
    private var real: SoberPack { target.map { SoberPack.of($0) } ?? pack ?? .general }
    private var tint: Color { target == nil ? pack?.tint ?? NoopIntakeTone.detox : real.tint }
    private var cutting: Bool { cuts && real.canCutDown }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.l) {
            Text("What do you want to be free of?")
                .font(NoopHTMLFont.outfit(NoopType.title2, weight: .light)).tracking(-0.6)
                .foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: NoopSpace.s), GridItem(.flexible())], spacing: NoopSpace.s) {
                ForEach(SoberPack.allCases.filter { p in p.target.map { p == .drugs || !SoberPack.isTaken($0, by: taken) } ?? true }) { choice in
                    tile(choice, on: pack == choice) {
                        pack = choice
                        also = nil
                        goal = Self.first(choice)
                        typing = choice == .general
                    }
                }
            }
            if pack != nil {
                VStack(alignment: .leading, spacing: NoopSpace.l) {
                    if pack == .general { nameField }
                    if pack == .drugs { drugs }
                    if let target { when(target) }
                }
                .id(NoopPageLayout.anchor(Self.below))
            }
        }
        .onChange(of: pack) { reveal() }
        .onChange(of: drug) { reveal() }
        .noopAnimation(NoopMotion.reveal, value: target)
        .noopAnimation(NoopMotion.reveal, value: pack)
        .sensoryFeedback(.selection, trigger: pack) { _, new in new != nil }
        .sensoryFeedback(.selection, trigger: drug)
    }

    /// Once what was picked has its place on the page.
    private func reveal() { DispatchQueue.main.async { show() } }

    private static func first(_ pack: SoberPack) -> SoberGoal.Setup {
        let unit = SoberGoal.Unit.usual(for: pack)
        return .init(limit: unit == .money ? 50 : unit == .cigarettes ? 20 : 5, unit: unit, currency: Locale.current.currency?.identifier)
    }

    private func tile(_ choice: SoberPack, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            // The one already picked: nothing changes, so it only comes into view again.
            if on { reveal() }
            noopWithAnimation(NoopMotion.toggle, action)
        } label: {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                Image(systemName: choice == .general ? "plus" : choice.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(on ? NoopHTMLColor.canvas : choice.tint)
                    .frame(width: 40, height: 40)
                    .background(on ? choice.tint : choice.tint.opacity(0.16), in: Circle())
                Text(choice.title.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    // Two lines of room on every tile, so a long name leaves its neighbour no shorter.
                    .lineLimit(2, reservesSpace: true).minimumScaleFactor(0.8)
                    .multilineTextAlignment(.leading)
            }
            .padding(NoopSpace.cardPadding)
            .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
            .modifier(NoopStackSurface(radius: NoopRadius.card))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(on ? choice.tint : .clear, lineWidth: 1.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var nameField: some View {
        TextField("", text: $name, prompt: Text("Late snacks, online shopping…").foregroundStyle(NoopHTMLColor.copy))
            .focused($typing)
            .submitLabel(.done)
            .onSubmit { reveal() }
            .modifier(NoopSoberField())
            .accessibilityLabel("What you want to be free of")
    }

    /// Which kind it is decides what to know before stopping.
    private var drugs: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text("Which kind? It decides what Aura tells you before you stop.")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            NoopSoberDrugs(picked: $drug)
        }
        .environment(\.noopAccent, NoopAccent(fill: tint, ink: NoopHTMLColor.canvas))
    }

    @ViewBuilder private func when(_ target: DetoxLog.Target) -> some View {
        let blocked = SoberPack.isTaken(target, by: taken)
        let earlier = before.first { SoberPack.isTaken(target, by: [$0]) }?.target
        if let earlier {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                Text("You have counted this before. Its days and chips are kept.")
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                NoopActionButton(title: "Bring it back", variant: .secondary) {
                    NoopHaptics.play(.tick)
                    bringBack(earlier)
                }
                if !blocked {
                    Text("Or start a new count below.")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
            .environment(\.noopAccent, NoopAccent(fill: tint, ink: NoopHTMLColor.canvas))
            .noopSoberCard()
        }
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            if real.canCutDown {
                NoopTabs(options: [(String(localized: "Quit fully"), false), (String(localized: "Cut down"), true)], selection: $cuts)
            }
            if cutting {
                NoopSoberGoalFields(setup: $goal, pack: real)
            } else {
                DatePicker("Since", selection: Binding(get: { quit ?? Date() }, set: { quit = $0 }), displayedComponents: [.date, .hourAndMinute])
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .tint(tint)
                if let title = target.alsoCounts {
                    NoopToggleRow(title: title, isOn: Binding(get: { counts(target) }, set: { also = $0 }))
                }
            }
            Text(verbatim: blocked ? String(localized: "You already count this one.") : note(target))
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            if !blocked, !cutting {
                Label { Text(verbatim: real.startLine).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "checklist").foregroundStyle(tint) }
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
            }
            let notes = NoopSoberSafety.notes(real, drug: SoberDrug.of(target, plan: plan(target)), own: target)
            ForEach(notes) { NoopSoberSafetyNote(note: $0) }
            if !notes.isEmpty { NoopSoberSupportLink(pack: real, tint: NoopHTMLColor.ink) }
        }
        .environment(\.noopAccent, NoopAccent(fill: tint, ink: NoopHTMLColor.canvas))
        .noopSoberCard()
        NoopActionButton(title: "Start", enabled: !blocked) {
            NoopHaptics.play(.save)
            start(.init(target: target, quit: cutting ? Date() : quit ?? Date(),
                        setup: .init(only: target.optionalItem == nil || counts(target) ? nil : 0),
                        plan: plan(target), goal: cutting ? goal : nil))
        }
        .environment(\.noopAccent, NoopAccent(fill: tint, ink: NoopHTMLColor.canvas))
    }

    /// Vaping counts for a new smoking counter unless it is turned off; cannabis for drugs only when it is turned on.
    private func counts(_ target: DetoxLog.Target) -> Bool { also ?? (target.optionalItem == "vape") }

    /// What the start already settled, so the page does not ask it again.
    private func plan(_ target: DetoxLog.Target) -> SoberPlan {
        var plan = SoberPlan()
        if target == .kind(.drugs) { plan.drug = drug?.rawValue }
        if target.optionalItem == "vape" { plan.vapeAsked = true }
        return plan
    }

    /// When it begins, then what Aura can see of it.
    private func note(_ target: DetoxLog.Target) -> String {
        if cutting {
            return SoberGoal.logItem(target, unit: goal.unit) == nil ? String(localized: "Aura can't see this one. You tell it.")
                : String(localized: "What you log counts by itself. This goal earns no chips: those count days free.")
        }
        let begins = (quit ?? .distantPast) > Date().addingTimeInterval(60) ? String(localized: "The count begins by itself at that time.") + " " : ""
        switch target {
        case .kind(let k): return begins + k.counts
        case .item(let id):
            return begins + String(localized: "\((LogCatalog.item(id: id)?.name ?? id).noopLocalized) in your log counts as a slip. So does tapping “I slipped”.")
        case .own:
            return begins + (target.isVaping ? String(localized: "\("Vape or pouch".noopLocalized) in your log counts as a slip. So does tapping “I slipped”.")
                             : String(localized: "Aura can't see this one. You tell it."))
        }
    }
}

/// Opioids, pills, stimulants, another, or unsaid: one tap.
struct NoopSoberDrugs: View {
    @Binding var picked: SoberDrug?

    var body: some View {
        NoopFlowLayout(spacing: NoopSpace.s) {
            ForEach(SoberDrug.allCases) { d in
                NoopChip(title: d.title, isOn: picked == d, size: .medium) { picked = d }
            }
        }
    }
}

/// A text field over the sky or a sheet.
struct NoopSoberField: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(NoopHTMLFont.sans(NoopType.body))
            .foregroundStyle(NoopHTMLColor.ink)
            .padding(.horizontal, NoopSpace.m).padding(.vertical, NoopSpace.s)
            .frame(minHeight: 52)
            .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
    }
}

// MARK: - What to know before stopping

/// A safety note with where it comes from.
struct NoopSoberSafety: Identifiable {
    let text: String
    let source: String
    let url: URL
    var id: String { source }

    static var opioids: NoopSoberSafety {
        .init(text: String(localized: "Opioids: after a few days without them your body takes less. A dose you were used to can kill you now."),
              source: "NHS Scotland", url: URL(string: "https://www.communitypharmacy.scot.nhs.uk/media/5735/naloxone-staff-pack-v2.pdf")!)
    }

    /// The same warning with no habit in it, for the urge screen while Sober is locked.
    static var dose: NoopSoberSafety {
        .init(text: String(localized: "After a break the body takes less of a drug or medicine than before. The old amount can kill. Do not be alone. In an emergency, call your local emergency number."),
              source: opioids.source, url: opioids.url)
    }

    private static var alcohol: NoopSoberSafety {
        .init(
        text: String(localized: "If you drink heavily, stopping suddenly can be very dangerous. If you shake, sweat or feel anxious before your first drink of the day, get medical help before you stop."),
        source: "NHS", url: URL(string: "https://www.nhs.uk/conditions/alcohol-misuse/treatment/")!)
    }

    private static var pills: NoopSoberSafety {
        .init(
        text: String(localized: "Calming or sleeping pills (benzodiazepines): stopping suddenly can cause seizures. A doctor lowers the dose step by step."),
        source: "FDA", url: URL(string: "https://www.fda.gov/drugs/drug-safety-and-availability/fda-requiring-boxed-warning-updated-improve-safe-use-benzodiazepine-drug-class")!)
    }

    private static var cannabis: NoopSoberSafety {
        .init(
        text: String(localized: "If you see or hear things others do not in the days after you stop, see a doctor. It is rare."),
        source: "PubMed Central", url: URL(string: "https://pmc.ncbi.nlm.nih.gov/articles/PMC7617269/")!)
    }

    private static var medicine: NoopSoberSafety {
        .init(
        text: String(localized: "If it is a medicine or a drug you take every day, ask a doctor before you stop."),
        source: "NHS", url: URL(string: "https://www.nhs.uk/medicines/diazepam/")!)
    }

    private static var gambling: NoopSoberSafety {
        .init(
        text: String(localized: "Gambling is linked with suicide. If you think about ending your life, talk to someone now."),
        source: "WHO", url: URL(string: "https://www.who.int/news-room/fact-sheets/detail/gambling")!)
    }

    /// What a wearer reads before stopping. A drugs counter whose kind is not known shows both notes. `own` is the wearer's
    /// own words with no pack: it can be a medicine.
    static func notes(_ pack: SoberPack, drug: SoberDrug?, own target: DetoxLog.Target) -> [NoopSoberSafety] {
        switch pack {
        case .alcohol: return [alcohol]
        case .cannabis: return [cannabis]
        case .gambling: return [gambling]
        case .drugs:
            switch drug {
            case .opioids?: return [opioids]
            case .pills?: return [pills]
            case .stimulants?, .other?: return [medicine]
            case .unsaid?, nil: return [pills, opioids]
            }
        case .general:
            if case .own = target { return [medicine] }
            return []
        case .smoking, .vaping, .porn, .phone, .sugar, .caffeine: return []
        }
    }

    /// The warning beside a slip and a start again: the body takes less by then. While Sober is locked it stands there for
    /// every habit, so nobody who needs it goes without and it tells nobody which habit it is.
    static func besideSlip(_ pack: SoberPack, drug: SoberDrug?, locked: Bool) -> NoopSoberSafety? {
        if locked { return dose }
        return pack == .drugs && (drug == nil || drug == .opioids || drug == .unsaid) ? opioids : nil
    }
}

struct NoopSoberSafetyNote: View {
    let note: NoopSoberSafety

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
            Image(systemName: "cross.case.fill")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(NoopHTMLColor.amber)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                Text(verbatim: note.text)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Link(note.source, destination: note.url)
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                    .noopHitTarget()
            }
        }
    }
}
#endif
