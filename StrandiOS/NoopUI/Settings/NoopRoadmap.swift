#if os(iOS)
import Biscuit
import StrandDesign
import SwiftUI

/// Aura's Roadmap: what shipped, what is ready for the next update, what is being built, what
/// is planned and what is still being decided, as one road you walk down. Each public release is one stop with its
/// features, so the history shows. Replaces On the way.
struct NoopRoadmapItem: Identifiable, Hashable {
    enum Stage: Int, CaseIterable, Identifiable, Comparable {
        case done, next, working, planned, deciding
        var id: Int { rawValue }
        static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }

        var title: String {
            switch self {
            case .done: "Done"
            case .next: "Next update"
            case .working: "Working on"
            case .planned: "Planned"
            case .deciding: "Deciding"
            }
        }

        var line: String {
            switch self {
            case .done: "Shipped, and in your hands"
            case .next: "Built, and on its way to you"
            case .working: "Being built right now"
            case .planned: "Coming, one at a time"
            case .deciding: "Still open: tell us what you think"
            }
        }

        var tint: Color {
            switch self {
            case .done: Color(hex: 0xF2B84B)
            case .next: Color(hex: 0x64D2FF)
            case .working: NoopHTMLColor.green
            case .planned: NoopHTMLColor.blue
            case .deciding: Color(hex: 0xBF5AF2)
            }
        }

        /// Shipped or under way: the node is filled and the road is solid.
        var lit: Bool { self <= .working }
    }

    let id: String
    let stage: Stage
    let title: String
    let line: String
    let symbol: String
    /// Why it is not in Aura yet, for the options the classic app had.
    var why: String? = nil
    /// The release a stop shipped in, or comes in.
    var version: String? = nil
    /// What a stop brings, as short chips.
    var features: [String] = []

    var isStop: Bool { !features.isEmpty }

    /// The list itself. Public wording only: what it does for you, never where an idea came from, never a date.
    /// In stage order, so the road runs from one stage straight into the next (an item listed out of its stage
    /// joined the road to the wrong neighbours and broke it).
    static let all: [NoopRoadmapItem] = (shipped + released + building + planned + undecided
        + NoopPendingOption.all.map { option in
            NoopRoadmapItem(id: option.id, stage: option.status == .deciding ? .deciding : .planned,
                            title: option.title, line: option.does, symbol: option.symbol, why: option.why)
        })
        .enumerated().sorted { ($0.element.stage, $0.offset) < ($1.element.stage, $1.offset) }.map(\.element)

    /// One stop per public release, oldest first, in the words of its release notes.
    private static let shipped: [NoopRoadmapItem] = [
        .init(id: "done-12.1.0", stage: .done, title: "Spooky Aura", line: "A calmer Today, a Fitness tab, and logging you can type the way you talk.", symbol: "sparkles", version: "Aura 12.1.0",
              features: ["A calmer Today", "Fitness tab", "Log anything", "Bring your history", "38 smart scales", "Strava and Hevy", "Better sleep and strain", "Shortcuts and Control Center", "Widgets", "Updates in the app", "Biscuit", "Goals and Streaks"]),
        .init(id: "done-12.1.1", stage: .done, title: "Backups that survive a reinstall", line: "Aura says where your backups are, and moves them to iCloud Drive.", symbol: "externaldrive.badge.icloud", version: "Aura 12.1.1",
              features: ["Move backups to iCloud Drive", "A clearer backup reminder"]),
        .init(id: "done-12.1.2", stage: .done, title: "Apple Health for every install", line: "Apple Health and widgets work for everyone who installs Aura themselves.", symbol: "heart.fill", version: "Aura 12.1.2",
              features: ["Apple Health and widgets", "Save a copy to iCloud Drive", "Scale keys in backups"]),
        .init(id: "done-12.1.3", stage: .done, title: "Activities to review", line: "Aura asks before it keeps an activity it spotted.", symbol: "figure.run", version: "Aura 12.1.3",
              features: ["How do your muscles feel?", "Apple Health feedback", "Updates on Today", "A cleaner heart chart"]),
        .init(id: "done-12.1.4", stage: .done, title: "A new sleep reading", line: "When you lay down, fell asleep, woke and got up, from every signal the strap gives.", symbol: "bed.double.fill", version: "Aura 12.1.4",
              features: ["Rest in bed counts", "Send a sleep report", "Simpler backup", "Charging stays lit", "Deleted sleep fixed", "Off-wrist reminder"]),
        .init(id: "done-12.1.5", stage: .done, title: "Faster and cooler", line: "Opens quicker, eases off when the phone is warm, and sends your sessions anywhere.", symbol: "thermometer.medium", version: "Aura 12.1.5",
              features: ["Faster open, cooler phone", "FIT, TCX and GPX", "Power and cadence", "Intervals.icu", "How did you sleep?", "A timeline you can tap", "New bottom bar", "Week in review", "Shake to report a bug"]),
        .init(id: "done-12.1.6", stage: .done, title: "Your day ends when you sleep", line: "Not at midnight. Plus routes you plan and follow by voice.", symbol: "moon.stars.fill", version: "Aura 12.1.6",
              features: ["Plan a route", "Follow it by voice", "Personal segments", "Dusk and Volt icons", "Make Biscuit yours", "Apple's own switches"]),
        .init(id: "done-12.1.7", stage: .done, title: "An alarm that rings", line: "Your phone joins the strap's buzz, and your day can be planned ahead.", symbol: "alarm.fill", version: "Aura 12.1.7",
              features: ["Phone rings after the buzz", "Alarm schedules", "Alarm widget and button", "Plan your day", "Entries that last", "Charging on your day", "Softer corners", "Stacking sheets"]),
        .init(id: "done-12.2.0", stage: .done, title: "Food, in its own tab", line: "Search it, scan it or show Svea a photo, with water and weight beside it.", symbol: "fork.knife", version: "Aura 12.2.0",
              features: ["Nutrition tab", "Barcode and label scan", "Meal photos", "Recipes", "The usual", "Water from your body and the weather", "A plan for your weight", "Live Activity", "Experiments", "Georgian, German and Russian", "Pages grow from your tap", "Mono icon"]),
        .init(id: "done-12.2.1", stage: .done, title: "Get younger, with a plan", line: "Easy, Steady or Hard, a step each week, and Today rebuilt around it.", symbol: "hourglass", version: "Aura 12.2.1",
              features: ["Get younger plan", "What-if slider", "Pace of aging", "Tally your reps", "Stress, rebuilt", "Your fourth tab", "Pull to sync", "Stacks shelf", "Timer dial", "Your week", "Colour everywhere"]),
        .init(id: "done-12.2.2", stage: .done, title: "A new Svea", line: "A chat that feels like texting, early Fitbit, and over 4,000 exercises.", symbol: "bubble.left.and.bubble.right.fill", version: "Aura 12.2.2",
              features: ["Svea, rebuilt", "Fitbit through Google", "Fitbit Air, early", "ECG on the MG", "4,000 exercises", "Blood age", "Labs from photos or a PDF", "What moves your numbers", "Import report and Undo"]),
    ]

    /// The last release the hand-written stops cover. Releases after it become stops on their own, from the app's own
    /// change log, so a release needs no edit here.
    static let lastWrittenStop = "12.2.2"

    /// Releases newer than the written stops, read from `AppChangelog`: its title after the colon, and the bold leads
    /// of its lines as chips.
    static var released: [NoopRoadmapItem] {
        AppChangelog.releases.filter { newer($0.version, than: lastWrittenStop) }.reversed().map { r in
            let name = (r.title.split(separator: ":", maxSplits: 1).last.map { String($0).trimmingCharacters(in: .whitespaces) } ?? r.title).noopLocalized
            let chips = r.items.compactMap { line -> String? in
                guard line.hasPrefix("**"), let close = line.dropFirst(2).range(of: "**") else { return nil }
                let lead = line[line.index(line.startIndex, offsetBy: 2)..<close.lowerBound]
                    .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
                return lead.isEmpty || lead.count > 36 ? nil : lead
            }
            return NoopRoadmapItem(id: "done-\(r.version)", stage: .done, title: name.noopCapitalizedFirst,
                                   line: name, symbol: "sparkles", version: "Aura \(r.version)",
                                   features: chips.isEmpty ? [name] : Array(chips.prefix(12)))
        }
    }

    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").compactMap { Int($0) }, y = b.split(separator: ".").compactMap { Int($0) }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    private static let building: [NoopRoadmapItem] = [
        .init(id: "work-sleep-times", stage: .working, title: "Sharper sleep times", line: "In bed, asleep, woke and out of bed, to within a few minutes.", symbol: "bed.double.fill"),
        .init(id: "work-languages", stage: .working, title: "Aura in more languages", line: "Greek, French, Italian, Portuguese, Polish and Chinese.", symbol: "globe"),
        .init(id: "work-android", stage: .working, title: "Android", line: "Aura on Android phones.", symbol: "iphone.gen3"),
    ]

    private static let planned: [NoopRoadmapItem] = [
        .init(id: "plan-mi-band", stage: .planned, title: "Mi Band, connected directly", line: "Your Mi Band talks to Aura with no other app in between.", symbol: "link"),
    ]

    /// Asked for, and not decided.
    private static let undecided: [NoopRoadmapItem] = [
        .init(id: "maybe-hue", stage: .deciding, title: "Sunrise lights", line: "Your Hue lights rise with the alarm and dim for wind-down.", symbol: "lightbulb.max.fill"),
        .init(id: "maybe-watch", stage: .deciding, title: "Apple Watch app", line: "Aura on your wrist, next to the strap.", symbol: "applewatch"),
    ]
}

/// The Roadmap page: one road from the first release to what is still being decided. Released stops run straight
/// down the left with their features beside them; from "You are here" the road winds through single steps. A glass
/// label per stage stays on top while its steps scroll, a + asks for something, and a coin tosses toward the work.
struct NoopRoadmapScreen: View {
    var navigation: NoopNavigation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopWindow) private var window
    @State private var open: NoopRoadmapItem?
    @State private var noMail = false
    @State private var coinTurns = 0.0
    @State private var paying: URL?
    /// The fixed top (back, title, counts) and the fixed idea card: the road scrolls between them.
    @State private var topHeight: CGFloat = 150
    @State private var bottomHeight: CGFloat = 150
    /// The stage being read: the last one whose start has scrolled up under the glass top.
    @State private var currentStage: NoopRoadmapItem.Stage = .working
    /// The page stands at "You are here". Until then the stages on screen are not the ones being read.
    @State private var opened = false

    /// From the stage starts on screen: the last above the line; with none above it, the stage before the first
    /// one below it; with none on screen at all (deep inside a long stage), the stage already shown.
    private static func stage(reading tops: [Int: CGFloat], line: CGFloat, keeping current: NoopRoadmapItem.Stage)
        -> NoopRoadmapItem.Stage {
        let stages = NoopRoadmapItem.Stage.allCases
        if let above = tops.filter({ $0.value < line }).keys.max(), let s = stages.first(where: { $0.rawValue == above }) {
            return s
        }
        if let below = tops.keys.min(), let i = stages.firstIndex(where: { $0.rawValue == below }) {
            return stages[..<i].last { !range(of: $0).isEmpty } ?? stages[i]
        }
        return current
    }

    private static let tipURL = NoopAuraLinks.drinks.first?.url
    private static let items = NoopRoadmapItem.all
    /// The height of a stage's bar, which the road runs on under.
    private static let barGap: CGFloat = 64
    /// Where the node's centre sits from the top of its row.
    private static let nodeY: CGFloat = 36
    /// Released stops keep the road on this line, so their chips get the width.
    private static let stopX: CGFloat = 30

    var body: some View {
        // The counts and the stage you are reading stay on screen the whole way, and so does the idea card. A split
        // window (the iPhone Duo open): both stand before the fold, the top one at the
        // top and the card at the foot, and the road runs after it, the whole height.
        let first = window.panes(margin: NoopSpace.gutter)?.first
        NoopScreen(bottomInset: first == nil ? 116 + bottomHeight : 116, topInset: first == nil ? topHeight : 56) {
            ScrollViewReader { proxy in
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(NoopRoadmapItem.Stage.allCases.filter { !Self.range(of: $0).isEmpty }) { stage in
                    let range = Self.range(of: stage)
                    Section {
                        // Where the stage starts, read as a yes or no against a fixed line about where the glass top
                        // ends (30% down the page in view), so scrolling only tells the page when the stage being
                        // read changes. Measured from that line.
                        GeometryReader { proxy in
                            let line = 0.3 * (proxy.bounds(of: .scrollView)?.height ?? 0)
                            Color.clear.preference(key: NoopRoadmapStageTops.self,
                                                   value: [stage.rawValue: proxy.frame(in: .scrollView).minY - line])
                        }
                        .frame(height: 1)
                        if stage == .working { nowMarker.id("roadmap-now") }
                        // The releases are laid out as one block, so the height above "You are here" is known when
                        // the page opens there. Every other row is made as it scrolls in.
                        if stage == .done {
                            VStack(alignment: .leading, spacing: 0) { rows(range, of: stage) }
                        } else {
                            rows(range, of: stage)
                        }
                    } header: {
                        banner(stage, count: Self.count(stage))
                    }
                }
            }
            .onPreferenceChange(NoopRoadmapStageTops.self) { tops in
                MainActor.assumeIsolated {
                    guard opened else { return }
                    let next = Self.stage(reading: tops, line: 0, keeping: currentStage)
                    if next != currentStage { withAnimation(NoopMotion.fade) { currentStage = next } }
                }
            }
            // Opens at "You are here", in the turn after the first layout. The heights above it are all real by then:
            // a jump through rows of unknown height kept the page measuring itself and drew nothing.
            .onAppear {
                guard !opened else { return }
                DispatchQueue.main.async {
                    // Just under the glass card, which already names the stage: the stage's own bar goes behind it.
                    proxy.scrollTo("roadmap-now", anchor: UnitPoint(x: 0.5, y: first == nil ? 0.27 : 0.3))
                    opened = true
                }
            }
            }
        }
        // The page always opens at "You are here", never where it was left.
        .environment(\.noopScrollMemory, nil)
        .overlay(alignment: .top) {
            // The counts and the stage being read, one glass card the road scrolls under.
            VStack(spacing: 0) {
                header
                VStack(spacing: 0) {
                    counts.padding(.vertical, 12)
                    Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5).padding(.horizontal, 16)
                    stageLine(currentStage)
                        .id(currentStage)
                        .transition(.opacity.combined(with: .offset(y: 6)))
                }
                .modifier(NoopRoadmapGlass())
                // Solid under the glass, as the coin card: the road's labels read through it and over the counts
                // (Duo review, 17 Dec 2026; design rule 7).
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(hex: 0x0E0E0E)))
                .padding(.bottom, 10)
            }
            .modifier(NoopRoadmapColumn(first: first))
            .padding(.top, NoopWindow.statusInset)
            .background {
                // Only the clock and the title get a shade; the card itself is glass.
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.75),
                                       .init(color: .black.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: NoopWindow.statusInset + 84)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .ignoresSafeArea(edges: .top)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topHeight = $0 - NoopWindow.statusInset + 4 }
        }
        .overlay(alignment: .bottom) {
            coinCard
                // Solid under its glow, so the road scrolling behind it does not show through.
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(hex: 0x0E0E0E)))
                .modifier(NoopRoadmapColumn(first: first))
                .padding(.bottom, 104)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomHeight = $0 - 104 + 12 }
        }
        .sheet(item: $open) { item in
            detail(item).noopFloatingSheet(height: sheetHeight(item))
        }
        .sheet(item: Binding(get: { paying.map(Page.init) }, set: { paying = $0?.url })) { page in
            NoopPaymentBrowser(url: page.url).ignoresSafeArea().noopSheetPane()
        }
        .alert("No mail app", isPresented: $noMail) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Our address, \(NoopReportMail.address), is copied. Paste it into any mail.")
        }
    }

    private func rows(_ range: [Int], of stage: NoopRoadmapItem.Stage) -> some View {
        ForEach(range, id: \.self) { index in
            let item = Self.items[index]
            Group {
                if item.isStop { stop(item) } else { step(item, index: index) }
            }
            .background(alignment: .top) {
                // The first row of a stage reaches up under the stage's bar, so the road runs on.
                road(index, lead: index == range.first && stage != .working && index > 0 ? Self.barGap : 0)
            }
        }
    }

    private struct Page: Identifiable { let url: URL; var id: URL { url } }

    private static func range(of stage: NoopRoadmapItem.Stage) -> [Int] {
        items.indices.filter { items[$0].stage == stage }
    }

    /// The road's x for a row: stops on their line, steps swaying left and right.
    private static func roadX(_ index: Int, width: CGFloat) -> CGFloat {
        items[index].isStop ? stopX : width * (0.5 + sin(Double(index) * 0.95) * 0.32)
    }

    /// Where the road crosses from a row to the next: halfway between two steps, but straight down under a stop,
    /// whose chips stand beside the road and would be crossed.
    private static func roadExit(_ index: Int, width: CGFloat) -> CGFloat {
        let x = roadX(index, width: width)
        return items[index].isStop || index + 1 >= items.count ? x : (x + roadX(index + 1, width: width)) / 2
    }

    private var header: some View {
        HStack(alignment: .center) {
            NoopBackHeader(label: "Settings", title: "Roadmap") { navigation.back(or: .settings) }
            NoopIconButton(systemImage: "plus", label: "Ask for a feature") { requestFeature() }
                .padding(.bottom, 14)
        }
        .padding(.horizontal, -2)
    }

    /// The whole road in numbers.
    private var counts: some View {
        let features = { (stage: NoopRoadmapItem.Stage) in
            Self.items.filter { $0.stage == stage }.reduce(0) { $0 + max(1, $1.features.count) }
        }
        let figures: [(Int, String, NoopRoadmapItem.Stage)] = [
            (features(.done), "Shipped", .done),
            (features(.working), "Building", .working), (features(.planned), "Planned", .planned),
            (features(.deciding), "Deciding", .deciding),
        ]
        return HStack(spacing: 0) {
            ForEach(figures, id: \.1) { figure in
                VStack(spacing: 2) {
                    Text("\(figure.0)")
                        .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(figure.2.tint)
                    // Two lines for a long translation, which ran to the card's edge ("Принятие решения").
                    Text(figure.1.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                        .foregroundStyle(NoopQuietInk())
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// How many a stage holds: a release counts each of its features.
    private static func count(_ stage: NoopRoadmapItem.Stage) -> Int {
        range(of: stage).reduce(0) { $0 + max(1, items[$1].features.count) }
    }

    /// The stage being read, inside the glass top.
    private func stageLine(_ stage: NoopRoadmapItem.Stage) -> some View {
        HStack(spacing: 10) {
            Circle().fill(stage.tint).frame(width: 9, height: 9)
                .shadow(color: stage.tint.opacity(0.8), radius: 5)
            Text("\(stage.title.noopLocalized) · \(Self.count(stage))")
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold))
                .noopCapsTracking(0.9)
                .textCase(String.noopHasCaps ? .uppercase : nil)
                .foregroundStyle(NoopHTMLColor.ink)
                .layoutPriority(1)
            Text(stage.line.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                .foregroundStyle(NoopHTMLColor.copy)
                .lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
        .accessibilityElement(children: .combine)
    }

    /// The stage's label: a lit dot, its name and count, and its line. It stays on top while its steps pass under it.
    private func banner(_ stage: NoopRoadmapItem.Stage, count: Int) -> some View {
        HStack(spacing: 10) {
            Circle().fill(stage.tint).frame(width: 9, height: 9)
                .shadow(color: stage.tint.opacity(0.8), radius: 5)
            Text("\(stage.title.noopLocalized) · \(count)")
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold))
                .noopCapsTracking(0.9)
                .textCase(String.noopHasCaps ? .uppercase : nil)
                .foregroundStyle(NoopHTMLColor.ink)
                .layoutPriority(1)
            // Two lines for a long translation, which one line cut ("Пока открыто: скажи, ч…").
            Text(stage.line.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                .foregroundStyle(NoopHTMLColor.copy)
                .lineLimit(2).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(stage.tint.opacity(0.25), lineWidth: 1))
        .padding(.vertical, 8)
        .zIndex(1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// The road through one row: in from halfway to the row above, through the node, out halfway to the row below.
    private func road(_ index: Int, lead: CGFloat = 0) -> some View {
        let stage = Self.items[index].stage
        return GeometryReader { proxy in
            let size = proxy.size
            let x = Self.roadX(index, width: size.width)
            let y = Self.nodeY + lead
            Path { path in
                if index > 0 {
                    let inX = Self.roadExit(index - 1, width: size.width)
                    path.move(to: CGPoint(x: inX, y: 0))
                    if lead > 0 { path.addLine(to: CGPoint(x: inX, y: lead)) }
                    path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: inX, y: lead + Self.nodeY * 0.6),
                                  control2: CGPoint(x: x, y: lead + Self.nodeY * 0.4))
                } else {
                    path.move(to: CGPoint(x: x, y: y))
                }
                if index < Self.items.count - 1 {
                    let outX = Self.roadExit(index, width: size.width)
                    let span = size.height - y
                    path.addCurve(to: CGPoint(x: outX, y: size.height),
                                  control1: CGPoint(x: x, y: y + span * 0.6), control2: CGPoint(x: outX, y: y + span * 0.4))
                }
            }
            .stroke(stage.tint.opacity(stage.lit ? 0.45 : 0.4),
                    style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: stage.lit ? [] : [1, 9]))
        }
        // Without it the round ends of two rows overlap and show as brighter dots.
        .clipped()
        .padding(.top, -lead)
        .accessibilityHidden(true)
    }

    /// Where the road stands today, between what is built and what is being built: Biscuit, or a lit dot.
    private var nowMarker: some View {
        let height: CGFloat = NoopAISwitches.biscuitOn ? 76 : 48
        let before = Self.range(of: .done).last
        return GeometryReader { proxy in
            let width = proxy.size.width
            let x = before.map { Self.roadExit($0, width: width) } ?? width / 2
            ZStack(alignment: .topLeading) {
                Path { path in
                    // Up under the stage's bar, so the road from the last release runs on unbroken.
                    path.move(to: CGPoint(x: x, y: -Self.barGap))
                    path.addLine(to: CGPoint(x: x, y: height))
                }
                .stroke(NoopHTMLColor.green.opacity(0.45), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                Group {
                    if NoopAISwitches.biscuitOn {
                        NoopRoadmapBiscuit().frame(width: 64, height: 64)
                    } else {
                        Circle().fill(NoopHTMLColor.green).frame(width: 16, height: 16)
                            .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 2))
                            .shadow(color: NoopHTMLColor.green.opacity(0.8), radius: 8)
                    }
                }
                .position(x: x, y: height / 2)
                Text("You are here")
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.green)
                    .fixedSize()
                    .position(x: x + (x < width / 2 ? 90 : -90), y: height / 2)
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("You are here")
    }

    /// A released stop: its node on the road, and beside it the version, its name and what it brought.
    private func stop(_ item: NoopRoadmapItem) -> some View {
        let shown = item.features.prefix(6)
        let more = item.features.count - shown.count
        return Button { NoopHaptics.play(.tick); open = item } label: {
            HStack(alignment: .top, spacing: 14) {
                node(item)
                VStack(alignment: .leading, spacing: 4) {
                    if let version = item.version {
                        Text(version)
                            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold))
                            .noopCapsTracking(0.9)
                            .textCase(String.noopHasCaps ? .uppercase : nil)
                            .foregroundStyle(item.stage.tint)
                    }
                    Text(item.title.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    NoopFlowLayout(spacing: 6) {
                        ForEach(Array(shown), id: \.self) { chip($0, tint: item.stage.tint) }
                        if more > 0 { chip(String(localized: "+\(more) more"), tint: item.stage.tint, faint: true) }
                    }
                    .padding(.top, 4)
                }
                .padding(.top, 6)
                Spacer(minLength: 0)
            }
            .padding(.leading, Self.stopX - 28)
            .padding(.top, Self.nodeY - 28)
            .padding(.bottom, 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel("\(item.version ?? ""), \(item.title.noopLocalized), \(item.features.count) features")
        .accessibilityHint("Lists everything in it")
    }

    private func chip(_ text: String, tint: Color, faint: Bool = false) -> some View {
        // Two lines for a feature longer than the row.
        Text(text.noopLocalized)
            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
            .foregroundStyle(faint ? NoopHTMLColor.faint : NoopHTMLColor.ink.opacity(0.88))
            .lineLimit(2).minimumScaleFactor(0.85)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(tint.opacity(faint ? 0.06 : 0.13), in: Capsule())
    }

    /// One step on the road. Steps sway left and right; the title sits on the roomier side.
    private func step(_ item: NoopRoadmapItem, index: Int) -> some View {
        let sway = sin(Double(index) * 0.95) * 0.32
        let onLeft = sway > 0
        return GeometryReader { proxy in
            let x = Self.roadX(index, width: proxy.size.width)
            ZStack(alignment: .topLeading) {
                Button { NoopHaptics.play(.tick); open = item } label: { node(item) }
                    .buttonStyle(NoopHTMLPressStyle())
                    .position(x: x, y: Self.nodeY)
                    .accessibilityLabel("\(item.title.noopLocalized), \(item.stage.title.noopLocalized.lowercased())")
                    .accessibilityHint("Says what it is")
                Text(item.title.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(item.stage.lit ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                    .multilineTextAlignment(onLeft ? .trailing : .leading)
                    .lineLimit(2)
                    .frame(width: max(60, onLeft ? x - 46 : proxy.size.width - x - 46),
                           alignment: onLeft ? .trailing : .leading)
                    .position(x: onLeft ? (x - 46) / 2 : x + 46 + (proxy.size.width - x - 46) / 2, y: Self.nodeY)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: 78)
    }

    private func node(_ item: NoopRoadmapItem) -> some View {
        let tint = item.stage.tint
        let lit = item.stage.lit
        return ZStack {
            Circle()
                .fill(lit ? tint : Color.black)
            Circle()
                .fill(lit ? Color.clear : tint.opacity(0.12))
            Circle()
                .strokeBorder(lit ? .white.opacity(0.25) : tint.opacity(item.stage == .deciding ? 0.55 : 0.4),
                              style: StrokeStyle(lineWidth: 1.5, dash: item.stage == .deciding ? [4, 4] : []))
            Image(systemName: item.symbol)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(lit ? .black.opacity(0.7) : tint)
        }
        .frame(width: 56, height: 56)
        .shadow(color: lit ? tint.opacity(0.35) : .clear, radius: 10, y: 3)
        .overlay(alignment: .topTrailing) {
            if item.stage == .done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white, NoopHTMLColor.green)
                    .offset(x: 3, y: -3)
            }
        }
    }

    private func sheetHeight(_ item: NoopRoadmapItem) -> CGFloat {
        if item.isStop { return min(620, 280 + CGFloat((item.features.count + 1) / 2) * 34) }
        return item.why == nil ? 290 : 350
    }

    private func detail(_ item: NoopRoadmapItem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                node(item).scaleEffect(0.85)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.version ?? item.stage.title.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold))
                        .noopCapsTracking(0.9)
                        .textCase(String.noopHasCaps ? .uppercase : nil)
                        .foregroundStyle(item.stage.tint)
                    Text(item.title.noopLocalized)
                        .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(item.line.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            if item.isStop {
                ScrollView {
                    NoopFlowLayout(spacing: 8) {
                        ForEach(item.features, id: \.self) { chip($0, tint: item.stage.tint) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            if let why = item.why {
                Text(why.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            NoopActionButton(title: "Done", variant: .secondary) { open = nil }
        }
        .padding(NoopSpace.l)
    }

    /// Ask for something, and toss a coin toward the work.
    private var coinCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your idea, in Aura")
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular))
                .foregroundStyle(NoopHTMLColor.ink)
            Text("Email us what you would love to see, and it joins the road. Toss a coin, and it jumps the line.")
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                NoopCapsuleAction(title: "Send your idea", tint: NoopHTMLColor.green) { requestFeature() }
                Spacer(minLength: 0)
                if Self.tipURL != nil {
                    Button { toss() } label: {
                        HStack(spacing: 8) {
                            NoopRoadmapCoin().frame(width: 30, height: 30)
                                .rotation3DEffect(.degrees(coinTurns * 360), axis: (x: 0, y: 1, z: 0))
                            Text("Toss a coin")
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                                .foregroundStyle(Color(hex: 0xF2B84B))
                        }
                        .noopHitTarget()
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityLabel("Toss a coin")
                    .accessibilityHint("Opens a three dollar tip")
                }
            }
        }
        .modifier(NoopToneCard(tone: Color(hex: 0xF2B84B), strength: 0.14, radius: 24))
    }

    private func toss() {
        guard let url = Self.tipURL else { return }
        NoopHaptics.play(.tick)
        if reduceMotion { paying = url; return }
        withAnimation(.easeOut(duration: 0.8)) { coinTurns += 3 } completion: {
            NoopHaptics.play(.syncDone)
            paying = url
        }
    }

    private func requestFeature() {
        NoopHaptics.play(.tick)
        NoopReportMail.featureRequest {
            UIPasteboard.general.string = NoopReportMail.address
            noMail = true
        }
    }
}

/// Where each stage starts on screen, by the stage's raw value.
private struct NoopRoadmapStageTops: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

/// The Roadmap's top card: Liquid Glass the road scrolls under, darkened so its figures read; frosted before iOS 26.
/// The page's margins on a phone; on a split window the column before the fold (`NoopWindowMetrics.panes`).
private struct NoopRoadmapColumn: ViewModifier {
    let first: (x: CGFloat, width: CGFloat)?

    func body(content: Content) -> some View {
        if let first {
            content
                .frame(width: first.width)
                .padding(.leading, first.x)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            content.padding(.horizontal, NoopSpace.gutter)
        }
    }
}

private struct NoopRoadmapGlass: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(.black.opacity(0.35)), in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        }
    }
}

/// A gold coin with an A on it, drawn, so it can spin.
private struct NoopRoadmapCoin: View {
    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(hex: 0xFFD978), Color(hex: 0xD99A2B)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle().strokeBorder(Color(hex: 0xFFF1C2).opacity(0.7), lineWidth: 1.5).padding(3)
            Text("A").font(NoopHTMLFont.outfit(13, weight: .semibold)).foregroundStyle(Color(hex: 0x7A4E0B))
        }
        .accessibilityHidden(true)
    }
}

/// Biscuit standing at "You are here", happy to see you.
private struct NoopRoadmapBiscuit: View {
    @State private var biscuit = BiscuitController(mood: .happy)
    @Environment(\.noopPageHidden) private var pageHidden
    var body: some View {
        BiscuitView(controller: biscuit)
            .biscuitReactions(biscuit)
            .accessibilityHidden(true)
            // Its frames rest with the page; a pause resumes where it stopped.
            .onChange(of: pageHidden, initial: true) { _, hidden in biscuit.isPaused = hidden }
    }
}
#endif
