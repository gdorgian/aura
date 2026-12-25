import Foundation
import StrandDesign
import StrandAnalytics
import SwiftUI

// MARK: - Act 4 · The bigger picture

struct NoopAct4Screens: View {
    var navigation: NoopNavigation
    private let ageTone = NoopAgeTone.shared
    /// The production shell's measured weekly lines. Nil only in the seeded Debug shell.
    let trends: NoopTrendsRecord
    var battery: Int? = nil
    /// Production body age for the hero door (same engine as `ages`).
    let ages: NoopAgesRecord
    @AppStorage(NoopTrendWindow.storageKey) private var windowRaw = NoopTrendWindow.sixMonths.rawValue

    private var window: NoopTrendWindow {
        NoopTrendWindow(rawValue: windowRaw) ?? .sixMonths
    }

    /// Set when this draws the Rhythm sheet rather than the page under the shell.
    var sheetRoute: NoopRoute? = nil
    /// The route this draws, from the shell. Read from `navigation` instead, a tab's page was redrawn whenever
    /// the path changed, the page of a hidden tab too (phone log, 8 Dec 2026). Nil outside the shell.
    var shownRoute: NoopRoute? = nil

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        switch sheetRoute ?? shownRoute ?? navigation.route {
        case .rhythm:
            NoopRhythmScreen(navigation: navigation, window: window, live: trends)
        default:
            NoopTrendsScreen(navigation: navigation, live: trends, battery: battery, ages: ages)
        }
    }
}

private enum NoopTrendWindow: String, CaseIterable {
    /// The chosen window, kept for the Trends page and Rhythm.
    static let storageKey = "noop.act4.window"
    case sixWeeks = "6 weeks"
    case sixMonths = "6 months"
    case year = "Year"

    var count: Int {
        switch self {
        case .sixWeeks: 6
        case .sixMonths: 26
        case .year: 52
        }
    }

    var span: String {
        switch self {
        case .sixWeeks: "Last six weeks"
        case .sixMonths: "Last six months"
        case .year: "Last twelve months"
        }
    }

    /// Four labels across the window's own weeks: "6w ago … now" on six weeks, month names otherwise.
    @MainActor func axis(weekStarts: [Date]) -> [String] {
        let starts = Array(weekStarts.suffix(count))
        guard self != .sixWeeks, starts.count >= 4 else { return axis }
        let f = NoopDateFormatters.template("MMM")
        return [0, 1, 2, 3].map { f.string(from: starts[min(starts.count - 1, $0 * (starts.count - 1) / 3)]) }
    }

    var axis: [String] {
        switch self {
        case .sixWeeks: ["6w ago", "4w", "2w", "now"]
        case .sixMonths: ["Mar", "Apr", "Jun", "Aug"]
        case .year: ["Sep", "Dec", "Mar", "Aug"]
        }
    }

    var from: String {
        switch self {
        case .sixWeeks: "six weeks ago"
        case .sixMonths: "March"
        case .year: "last September"
        }
    }
}

@MainActor
private enum NoopA4 {
    /// The page accent, which follows `NoopAgeTone`: green under the calendar age, amber over it.
    static var green: Color { NoopAgeTone.shared.accent }
    static var greenLight: Color { NoopAgeTone.shared.accentLight }
    /// Green that means "better" whatever the page tone, for up/down chips and verdicts.
    static let good = Color(hex: 0x2ECC80)
    static let goodLight = Color(hex: 0x8FEFC0)
    static let lavender = Color(hex: 0x8B99D6)
    static let warm = Color(hex: 0xF2B45C)

    static func series(base: Double, drift: Double, amplitude: Double) -> [Double] {
        (0..<52).map { index in
            let i = Double(index)
            let wobble = amplitude * (sin(i * 1.71) * 0.6 + sin(i * 0.63) * 0.4)
            let raw = max(0, min(1, ((i / 51) - 0.35) / 0.65))
            let ramp = raw * raw * (3 - 2 * raw)
            return base + drift * ramp + wobble
        }
    }

    static let resting = series(base: 62.6, drift: -5.1, amplitude: 0.8)
    static let variability = series(base: 42.6, drift: 13.6, amplitude: 2.2)
    static let sleep = series(base: 6.85, drift: 0.51, amplitude: 0.28)
    static let capacity = series(base: 40.4, drift: 3.97, amplitude: 0.35)
    static let drift = series(base: 54, drift: -38, amplitude: 8).map { max(6, $0) }

    static func tail(_ values: [Double], for window: NoopTrendWindow) -> [Double] {
        Array(values.suffix(window.count))
    }
}

/// Trends' catalog for the new-look choice; the screen itself is private to this file.
enum NoopTrendsCatalog {
    static var sections: [NoopPageSection] { NoopTrendsScreen.trendsSections }
}

/// Runs `close` when the page goes out of sight. The flag is read here, so the page does not redraw with it.
struct NoopClosesWhenHidden: ViewModifier {
    let close: () -> Void
    @Environment(\.noopPageHidden) private var pageHidden

    func body(content: Content) -> some View {
        content.onChange(of: pageHidden) { _, hidden in if hidden { close() } }
    }
}

private struct NoopTrendsScreen: View {
    var navigation: NoopNavigation
    private let ageTone = NoopAgeTone.shared
    @Environment(Repository.self) private var repo
    @Environment(\.noopWindow) private var noopWindow
    @State private var labBook = NoopLabBook()
    @State private var trendsLayout = NoopPageLayout(page: "trends", catalog: NoopTrendsScreen.trendsSections)
    @State private var trendsEditing = NoopPageEditing()
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    /// Read here, not handed down: any binding from the parent counts as new on each of its redraws, so the
    /// whole page redrew with it (2.6 times a second on the phone, 5 Dec 2026).
    @AppStorage(NoopTrendWindow.storageKey) private var windowRaw = NoopTrendWindow.sixMonths.rawValue
    private var window: NoopTrendWindow {
        get { NoopTrendWindow(rawValue: windowRaw) ?? .sixMonths }
        nonmutating set { windowRaw = newValue.rawValue }
    }
    let live: NoopTrendsRecord
    var battery: Int? = nil
    let ages: NoopAgesRecord

    /// Your ages, open as a sheet over Trends, with its own navigation for its inner pages.
    @State private var agesNavigation: NoopNavigation?

    /// Each factor's signed years this week, for the markers that feed body age.
    private var bodyAgeYears: [String: Double] {
        Dictionary(ages.drivers.map { ($0.key, $0.years) }, uniquingKeysWith: { a, _ in a })
    }

    /// What body age rests on: measures read of all it can read, and how old the
    /// blood test is (it counts fully for 3 months, then less each quarter, and not after a year).
    static func freshness(_ r: NoopAgesRecord) -> String? {
        guard r.bodyAge != nil else { return nil }
        let sure = r.confidence.map { String(localized: "Confidence \(Int(($0 * 100).rounded()))%") }
            ?? String(localized: "\(r.inputsRead) of \(NoopAgesRecord.allInputs) measures")
        // Weekly: say when it next changes.
        let next = String(localized: "updates \(NoopAgesRecord.nextUpdate(Date()).formatted(.dateTime.weekday(.wide)))")
        guard let tested = r.bloodTestDate else { return [sure, String(localized: "no blood test"), next].joined(separator: " · ") }
        let months = Calendar.current.dateComponents([.month], from: tested, to: Date()).month ?? 0
        let blood = months < 1 ? String(localized: "blood this month")
            : months >= 12 ? String(localized: "blood test over a year old")
            : String(localized: "blood \(months) months old")
        return [sure, blood, next].joined(separator: " · ")
    }

    /// Body age now against the week before, only when both weeks have a result (a gap is not a week).
    static func weekChange(_ history: [NoopAgesRecord.AgeWeek]) -> Double? {
        guard history.count >= 2 else { return nil }
        let now = history[history.count - 1], before = history[history.count - 2]
        guard now.end.timeIntervalSince(before.end) < 8 * 86_400 else { return nil }
        return now.age - before.age
    }

    private func takeAgesLink() {
        guard NoopAgesLink.shared.pending else { return }
        NoopAgesLink.shared.pending = false
        openAges()
    }

    /// `inputs`: straight to the list of what body age read, over Your ages. On a split window (the iPhone Duo
    /// open) Your ages is a page spread over both sides.
    private func openAges(inputs: Bool = false) {
        NoopHaptics.play(.tick)
        if noopWindow.splits {
            navigation.push(.ages)
            if inputs { navigation.push(.method) }
            return
        }
        let nav = NoopNavigation()
        nav.reset(to: .ages)
        if inputs { nav.push(.method) }
        agesNavigation = nav
    }

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        content
            .onAppear(perform: takeAgesLink)
            .onChange(of: NoopAgesLink.shared.requests) { takeAgesLink() }
            // A link to another page leaves Trends kept out of sight; Your ages closes with it, or its sheet
            // stays over the page the link opened.
            .modifier(NoopClosesWhenHidden { if agesNavigation != nil { agesNavigation = nil } })
    }

    private var content: some View {
        NoopScreen(topInset: 58, columns: true) {
            VStack(alignment: .leading, spacing: 0) {
                // No window under the title: the range tabs belong to the verdict card alone (19 Nov 2026).
                NoopA4Header(title: "Trends", eyebrow: "") { EmptyView() }

                // Bloodwork waits until there is a lab result to show (26 Oct 2026); adding one stays
                // on You and in Goals.
                // Split, body age stays in view before the fold while the rest scrolls after it.
                NoopEditableSections(layout: trendsLayout, editing: $trendsEditing, spacing: 0,
                                     isEmpty: { $0 == "bloodwork" && labBook.markers.isEmpty },
                                     leads: trendsLayout.order.first?.hasPrefix("hero") == true) { id in
                    // The tree rings and the field are the wearer's own headers and keep their look; the orb is the theme's.
                    trendsSection(id).noopOwnLook(id == "hero" ? "" : id).noopThemeCards(theme, .trends(id), neon: .trends(id)).environment(\.noopOutlineFigures, true)
                }
            }
            .noopGlowPage(theme, .neutral)
        }
        .noopEditBar($trendsEditing, layout: trendsLayout) { navigation.push(.settingsScores) }
        .sheet(isPresented: Binding(get: { agesNavigation != nil }, set: { if !$0 { agesNavigation = nil } })) {
            if let agesNavigation {
                NoopAgesSheet(navigation: agesNavigation, measured: ages, close: { self.agesNavigation = nil },
                              openBody: {
                                  self.agesNavigation = nil
                                  navigation.push(.fitnessBody)
                              })
                    .noopSheet()
            }
        }
        .task(id: repo.deviceId) {
            await labBook.load(store: await repo.storeHandle(), deviceId: repo.deviceId)
        }
    }

    /// Trends' sections in their default order; each carries the space above it, so the page reads
    /// as it did before it was editable.
    static let trendsSections: [NoopPageSection] = [
        NoopPageSection(id: "hero", title: "Body age", detail: "The orb, your body age and pace of aging", topic: .headers),
        NoopPageSection(id: "hero-rings", title: "Body age · Tree rings", detail: "One ring per year, amber past your real age", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-field", title: "Body age · Field", detail: "A breathing field in the orb's colours", topic: .headers, onByDefault: false),
        NoopPageSection(id: "markers", title: "Markers", detail: "The measures you pinned", topic: .markers, look: "markers"),
        NoopPageSection(id: "markers-tiles", title: "Markers · Tiles", detail: "Your pinned measures as a grid of tiles", topic: .markers, onByDefault: false, look: "markers"),
        NoopPageSection(id: "changes", title: "What changed", detail: "The window's verdict, six weeks to a year", topic: .trends),
        NoopPageSection(id: "then-now", title: "You, a year ago", detail: "Now against the same weeks of an earlier year", topic: .trends),
        NoopPageSection(id: "bloodwork", title: "Bloodwork", detail: "Your lab results", topic: .markers),
        NoopPageSection(id: "experiments", title: String(localized: "Experiments"), detail: String(localized: "Test one thing on your sleep and see if it works for you"), topic: .more),
        NoopPageSection(id: "explore", title: "Explore", detail: "Compare signals and relationships", topic: .more),
        NoopPageSection(id: "summaries", title: "Your week", detail: "This week against last, your plan and your nights", topic: .trends),
        NoopPageSection(id: "history", title: "Recording history", detail: "Which days were recorded; add it with Edit", topic: .trends, onByDefault: false)
    ]

    @NoopSectionBuilder
    private func trendsSection(_ id: String) -> AnyView {
        switch id {
        case "hero", "hero-rings", "hero-field":
            NoopTrendsHero(
                style: id == "hero-rings" ? 1 : id == "hero-field" ? 2 : 0,
                bodyAge: ages.bodyAge,
                provisionalAge: ages.provisionalAge,
                chronoAge: ages.exactChronoAge,
                pace: ages.pace,
                paceWeeks: ages.paceWeeks ?? 0,
                weekChange: Self.weekChange(ages.history),
                waitingReason: ages.buildReason ?? "Checking recorded signals",
                freshness: Self.freshness(ages),
                openInputs: { openAges(inputs: true) }
            ) { openAges() }
        case "markers":
            NoopTrendsMarkersSection(navigation: navigation, bodyAgeYears: bodyAgeYears)
                .noopSectionGap()
        case "markers-tiles":
            NoopTrendsMarkersSection(navigation: navigation, tiles: true, bodyAgeYears: bodyAgeYears)
                .noopSectionGap()
        case "changes":
            VStack(alignment: .leading, spacing: 0) {
                if live.readFailed {
                    Text("Some history could not be refreshed. Available readings are shown; try refreshing again.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopA4.warm)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, NoopSpace.rowGap)
                }
                verdictCard
            }
            .noopSectionGap()
        case "then-now":
            NoopThenNowCard().noopCardGap()
        case "experiments":
            NoopExperimentsSection()
        case "bloodwork":
            NoopLabeledSection(title: "Bloodwork", color: NoopHTMLColor.warm) {
                bloodworkCard
            }
        case "explore":
            NoopLabeledSection(title: "Explore") {
                if theme == .neon {
                    neonLink(NoopRoute.instrumentCompare.screenTitle, detail: "what moves your numbers, and any two signals side by side", topic: .trends(id), route: .instrumentCompare)
                } else {
                    NoopHTMLCard(radius: 22, padding: 0) {
                        VStack(spacing: 0) {
                            trendLink(NoopRoute.instrumentCompare.screenTitle, detail: "what moves your numbers, and any two signals side by side", symbol: "chart", route: .instrumentCompare)
                        }
                        .padding(.horizontal, NoopSpace.cardPadding)
                        .padding(.vertical, 6)
                    }
                }
            }
        case "summaries":
            NoopLabeledSection(title: "Your summaries") {
                if theme == .neon {
                    neonLink("Your week", detail: "body age, this week against last, your plan and your nights", topic: .trends(id), route: .digest)
                } else {
                    NoopHTMLCard(radius: 22, padding: 0) {
                        VStack(spacing: 0) {
                            trendLink("Your week", detail: "body age, this week against last, your plan and your nights", symbol: "digest", route: .digest)
                        }
                        .padding(.horizontal, NoopSpace.cardPadding)
                        .padding(.vertical, 6)
                    }
                }
            }
        case "history":
            // A card like the others once it is on the page (Edit adds it); no fold to open first.
            NoopLabeledSection(title: "Recording history") {
                NoopAttendanceCard(live: live.attendance)
            }
        default:
            EmptyView()
        }
    }

    /// "Is it working?" for the chosen window. Live text comes from TrendVerdict: each signal's
    /// first half of the window against its second, called only when it clears its own noise.
    private var verdictCard: some View {
        let kicker = window == .sixWeeks ? "Six weeks in" : window == .sixMonths ? "Six months in" : "Twelve months in"
        let (headline, body, tone) = liveVerdict
        let neon = theme == .neon, spaced = theme.recipe?.spaced == true
        let tint = tone == 0 ? NoopA4.lavender : tone == 1 ? NoopA4.green : NoopA4.warm

        return VStack(alignment: .leading, spacing: 9) {
            if spaced {
                NoopKitWords(text: kicker.noopLocalized)
            } else {
                Text(kicker.noopLocalized.noopCaps)
                    .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold))
                    .noopCapsTracking(1.4)
                    .foregroundStyle(neon ? NoopHTMLColor.inkSoft : tone == 0 ? Color(hex: 0xC9D0EE) : tint)
            }
            Text(headline.noopLocalized)
                .noopCardFont(.title(NoopType.title1, weight: .light))
                .tracking(-1.024)
                .foregroundStyle(NoopHTMLColor.ink)
                .frame(minHeight: 34.56, alignment: .top)
            Text(body.noopLocalized)
                .noopCardFont(.sans(NoopType.footnote))
                .foregroundStyle(Color(hex: 0xB4C9BE))
                .noopA4LineBox(fontSize: 13.5, ratio: 1.6)
            Text("Each signal's first half of the window against its second. A change is called only when it clears that signal's own week-to-week swing.")
                .noopCardFont(.sans(NoopType.eyebrow))
                .foregroundStyle(.noopCardFaint)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            // The tabs sit inside the card they change, at its foot, in thumb reach after the verdict is read.
            windowControl(tint: neon ? .white : tone == 0 ? NoopA4.green : tint)
                .padding(.top, 8)
        }
        // A short sentence left the card hugging its text, narrower than the cards under it.
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 17)
        .noopCardGround(NoopCSSLinearGradient(colors: [tint.opacity(tone == 0 ? 0.14 : 0.16), tint.opacity(0.03)])
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)), inset: 18)
        .noopCardRim(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(tint.opacity(0.3), lineWidth: 0.5))
    }

    private var liveVerdict: (String, String, Int) {
        let n = window.count
        let signals = [
            TrendVerdict.Signal(key: "rhr", weekly: Array(live.restingPulse.suffix(n)), higherIsBetter: false, minimumChange: 1),
            TrendVerdict.Signal(key: "hrv", weekly: Array(live.variability.suffix(n)), higherIsBetter: true, minimumChange: 2),
            TrendVerdict.Signal(key: "sleep", weekly: Array(live.sleep.suffix(n)), higherIsBetter: true, minimumChange: 0.15),
            TrendVerdict.Signal(key: "cap", weekly: Array(live.capacity.suffix(n)), higherIsBetter: true, minimumChange: 0.5),
        ]
        let result = TrendVerdict.evaluate(signals, windowWeeks: n)
        let names = ["rhr": String(localized: "resting pulse"), "hrv": String(localized: "variability"),
                     "sleep": String(localized: "sleep"), "cap": String(localized: "cardio fitness")]
        func phrase(_ r: TrendVerdict.Reading) -> String {
            let d = r.change ?? 0, up = d > 0, a = abs(d)
            switch r.key {
            case "rhr": return up ? String(localized: "resting pulse up \(Int(a.rounded())) beats") : String(localized: "resting pulse down \(Int(a.rounded())) beats")
            case "hrv": return up ? String(localized: "variability up \(Int(a.rounded())) milliseconds") : String(localized: "variability down \(Int(a.rounded())) milliseconds")
            case "sleep": return up ? String(localized: "sleep up \(Int((a * 60).rounded())) minutes a night") : String(localized: "sleep down \(Int((a * 60).rounded())) minutes a night")
            default: return up ? String(localized: "capacity up \(a.formatted(.number.precision(.fractionLength(1)))) points") : String(localized: "capacity down \(a.formatted(.number.precision(.fractionLength(1)))) points")
            }
        }
        func list(_ items: [String]) -> String {
            items.formatted(.list(type: .and).locale(AppLanguage.activeLocale))
        }
        func sentence(_ text: String) -> String { text.noopCapitalizedFirst }
        let moved = result.readings.filter { $0.call == .improved || $0.call == .worse }.map(phrase)
        let steady = result.readings.filter { $0.call == .steady }.compactMap { names[$0.key] }
        let unknown = result.readings.filter { $0.call == .unknown }.compactMap { names[$0.key] }
        var parts: [String] = []
        if !moved.isEmpty { parts.append(sentence(moved.joined(separator: ", ")) + ".") }
        if !steady.isEmpty { parts.append(sentence(String(localized: "\(list(steady)) held steady."))) }
        if !unknown.isEmpty, result.headline != .tooEarly {
            parts.append(sentence(unknown.count == 1 ? String(localized: "\(list(unknown)) has too few recorded weeks to call.")
                                                     : String(localized: "\(list(unknown)) have too few recorded weeks to call.")))
        }
        switch result.headline {
        case .tooEarly:
            return ("Too early to say.", n < TrendVerdict.minWindowWeeks
                ? "Six weeks can't separate a real change from an ordinary swing, and capacity barely moves in that time. Switch to six months for a verdict."
                : "This window doesn't have enough recorded weeks in both halves to compare them yet.", 0)
        case .working: return ("Yes, it's working.", parts.joined(separator: " "), 1)
        case .slowly: return ("Yes — slowly.", parts.joined(separator: " "), 1)
        case .steady: return ("Holding steady.", parts.joined(separator: " "), 0)
        case .mixed: return ("Some yes, some no.", parts.joined(separator: " "), 2)
        case .slipping: return ("Slipping a little.", parts.joined(separator: " "), 2)
        }
    }

    private var bloodworkSummary: String {
        guard labBook.hasLoaded else { return "Opening your recorded results…" }
        guard !labBook.unavailable else { return "Results could not be refreshed. Open the Lab Book to check." }
        guard labBook.recordedCount > 0 else { return "No results recorded yet. Add a report or enter results by hand." }
        return String(localized: "\(labBook.recordedCount) markers recorded") + (labBook.latestDateLabel.map { " · \($0)" } ?? "")
    }

    private var bloodworkCard: some View {
        Button { navigation.push(.labs) } label: {
            NoopHTMLCard(radius: 22, padding: 16) {
                HStack(alignment: .top, spacing: 13) {
                    NoopCanonicalGlyph(name: .drop, size: 20, color: theme == .neon ? .white : NoopHTMLColor.warm)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Biomarkers").noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                        Text(bloodworkSummary.noopLocalized).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        Text("Lab results keep their own dates, independent of the chart period.")
                            .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Centred on the card like every other row's arrow; the icon stays with the title.
                    NoopA4CSSChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                        .frame(maxHeight: .infinity)
                }
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    @ViewBuilder private func windowControl(tint: Color) -> some View {
        if theme.recipe?.filled == true {
            NoopTabs(options: NoopTrendWindow.allCases.map { ($0.rawValue.noopLocalized, $0) }, selection: Binding(get: { window }, set: { window = $0 }))
        } else {
            windowButtons(tint: tint)
        }
    }

    private func windowButtons(tint: Color) -> some View {
        HStack(spacing: 4) {
            ForEach(NoopTrendWindow.allCases, id: \.rawValue) { item in
                Button { withAnimation(NoopMotion.quick) { window = item } } label: {
                    Text(item.rawValue.noopLocalized)
                        .noopCardFont(.sans(NoopType.caption, weight: item == window ? .semibold : .regular))
                        .foregroundStyle(item == window ? theme == .neon ? Color.white : Color(hex: 0x9FE2FB) : NoopHTMLColor.copy)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 36)
                        .background(item == window ? tint.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).stroke(item == window ? tint.opacity(0.4) : .clear, lineWidth: 0.5))
                }
                .buttonStyle(NoopPlainHitStyle())
                .accessibilityAddTraits(item == window ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous).stroke(Color.white.opacity(0.07), lineWidth: 0.5))
    }

    private var trendRows: [NoopTrendSignal] {
        liveRows(live)
    }

    // MARK: Measured rows

    /// Production rows describe only the weekly values actually present in the selected window.
    /// Missing weeks are not counted, and no cause, duration of a plateau, or clinical significance
    /// is inferred from the first and last recorded values.
    private func liveRows(_ live: NoopTrendsRecord) -> [NoopTrendSignal] {
        let n = window.count
        func row(_ key: String, _ name: String, _ series: [Double?], unit: String, digits: Int) -> NoopTrendSignal {
            let chart = DatedChartSeries(dates: Array(live.weekStarts.suffix(n)), values: Array(series.suffix(n)))
            let shown = chart.values
            let current = shown.last
            let value = current.map { $0.formatted(.number.precision(.fractionLength(digits))) } ?? "\u{2014}"
            guard let first = shown.first, let last = current, shown.count >= 2 else {
                let read = shown.isEmpty ? "No recorded weeks in this window." : "One recorded week in this window."
                return NoopTrendSignal(key: key, name: name, value: value, unit: unit, delta: "", read: read, chart: chart,
                                       color: Color(hex: 0x7F8A85), flat: true, improved: false)
            }
            let scale = pow(10.0, Double(digits))
            let displayedChange = (last * scale).rounded() / scale - (first * scale).rounded() / scale
            let amount = abs(displayedChange).formatted(.number.precision(.fractionLength(digits))) + " " + unit
            let firstText = first.formatted(.number.precision(.fractionLength(digits)))
            let lastText = last.formatted(.number.precision(.fractionLength(digits)))
            let read = String(localized: "Recorded weekly average: \(firstText) to \(lastText) \(unit.noopLocalized) across \(shown.count) weeks with data.")
            return NoopTrendSignal(
                key: key, name: name, value: value, unit: unit,
                delta: displayedChange == 0 ? String(localized: "unchanged") : (displayedChange > 0 ? "+" : "\u{2212}") + amount,
                read: read, chart: chart,
                color: Color(hex: 0x7F8A85),
                flat: true, improved: false)
        }
        return [
            row("rhr", "Resting pulse", live.restingPulse, unit: "bpm", digits: 0),
            row("hrv", "HRV", live.variability, unit: "ms", digits: 0),
            row("sleep", "Sleep", live.sleep, unit: "h", digits: 1),
            row("cap", "Cardio fitness", live.capacity, unit: "ml/kg/min", digits: 1)
        ]
    }

    private func trendLink(_ title: String, detail: String?, symbol: String, route: NoopRoute) -> some View {
        let tint = symbol == "biomarkers" ? NoopHTMLColor.warm : symbol == "ask" ? NoopA4.lavender : NoopA4.green
        return NoopOriginCard(navigation: navigation) { open in
            Button { open(route) } label: {
                HStack(spacing: 13) {
                    NoopCanonicalGlyph(name: glyph(for: symbol), size: 20, color: tint)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                        if let detail {
                            Text(detail.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(Color(hex: 0x7F8A85))
                        }
                    }
                    Spacer()
                    NoopA4CSSChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                }
                .frame(minHeight: 60)
            }
            .buttonStyle(NoopHTMLPressStyle())
        }
    }

    private func neonLink(_ title: String, detail: String, topic: NeonTopic, route: NoopRoute) -> some View {
        NoopOriginCard(navigation: navigation) { open in
            Button { open(route) } label: {
                NoopNeonRow(title: title.noopLocalized, topic: topic, word: detail.noopLocalized.noopCapitalizedFirst, lines: 4)
            }
            .buttonStyle(NoopHTMLPressStyle())
        }
    }

    private func glyph(for symbol: String) -> NoopCanonicalGlyphName {
        switch symbol {
        case "lungs": .lungs
        case "moon": .moon
        case "digest": .file
        case "biomarkers": .drop
        default: .trends
        }
    }
}

private struct NoopA4Header<Trailing: View>: View {
    let title: String
    let eyebrow: String
    @ViewBuilder var trailing: Trailing
    @Environment(\.noopPageFamily) private var family
    @Environment(\.noopRecipe) private var recipe

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            // The name first, in the same weight and size as Today's title; the window under it.
            VStack(alignment: .leading, spacing: 2) {
                if family == .glow { NoopGlowPageTitle(text: title.noopLocalized) } else {
                    Text(title.noopLocalized)
                        .font(recipe?.pageTitle ?? NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
                        .tracking(recipe?.pageTitle == nil ? -0.4 : 0)
                        .foregroundStyle(recipe?.letters ?? NoopHTMLColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !eyebrow.isEmpty {
                    Text(eyebrow.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: 46.95, alignment: .top)
        .padding(.bottom, 4)
    }
}

struct NoopA4BlobRadii {
    var tlx: CGFloat; var tly: CGFloat
    var trx: CGFloat; var try_: CGFloat
    var brx: CGFloat; var bry: CGFloat
    var blx: CGFloat; var bly: CGFloat

    static func mix(_ a: Self, _ b: Self, _ t: CGFloat) -> Self {
        func m(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * t }
        return .init(
            tlx: m(a.tlx, b.tlx), tly: m(a.tly, b.tly),
            trx: m(a.trx, b.trx), try_: m(a.try_, b.try_),
            brx: m(a.brx, b.brx), bry: m(a.bry, b.bry),
            blx: m(a.blx, b.blx), bly: m(a.bly, b.bly)
        )
    }
}

struct NoopA4BlobShape: Shape {
    let radii: NoopA4BlobRadii

    func path(in rect: CGRect) -> Path {
        let k: CGFloat = 0.5522847498
        let tl = CGSize(width: rect.width * radii.tlx, height: rect.height * radii.tly)
        let tr = CGSize(width: rect.width * radii.trx, height: rect.height * radii.try_)
        let br = CGSize(width: rect.width * radii.brx, height: rect.height * radii.bry)
        let bl = CGSize(width: rect.width * radii.blx, height: rect.height * radii.bly)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + tl.width, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - tr.width, y: rect.minY))
        p.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + tr.height),
            control1: CGPoint(x: rect.maxX - tr.width + tr.width * k, y: rect.minY),
            control2: CGPoint(x: rect.maxX, y: rect.minY + tr.height - tr.height * k)
        )
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br.height))
        p.addCurve(
            to: CGPoint(x: rect.maxX - br.width, y: rect.maxY),
            control1: CGPoint(x: rect.maxX, y: rect.maxY - br.height + br.height * k),
            control2: CGPoint(x: rect.maxX - br.width + br.width * k, y: rect.maxY)
        )
        p.addLine(to: CGPoint(x: rect.minX + bl.width, y: rect.maxY))
        p.addCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - bl.height),
            control1: CGPoint(x: rect.minX + bl.width - bl.width * k, y: rect.maxY),
            control2: CGPoint(x: rect.minX, y: rect.maxY - bl.height + bl.height * k)
        )
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl.height))
        p.addCurve(
            to: CGPoint(x: rect.minX + tl.width, y: rect.minY),
            control1: CGPoint(x: rect.minX, y: rect.minY + tl.height - tl.height * k),
            control2: CGPoint(x: rect.minX + tl.width - tl.width * k, y: rect.minY)
        )
        p.closeSubpath()
        return p
    }
}

enum NoopA4Animation {
    struct Morph {
        let radii: NoopA4BlobRadii
        let rotation: Double
        let scale: CGFloat
    }

    static func morph(seconds: Double, duration: Double, reversed: Bool) -> Morph {
        var p = seconds.truncatingRemainder(dividingBy: duration) / duration
        if reversed { p = 1 - p }
        let states: [Morph] = [
            .init(radii: .init(tlx: 0.63, tly: 0.52, trx: 0.37, try_: 0.61, brx: 0.45, bry: 0.39, blx: 0.55, bly: 0.48), rotation: 0, scale: 1),
            .init(radii: .init(tlx: 0.40, tly: 0.58, trx: 0.60, try_: 0.42, brx: 0.62, bry: 0.58, blx: 0.38, bly: 0.42), rotation: 6, scale: 1.03),
            .init(radii: .init(tlx: 0.55, tly: 0.41, trx: 0.45, try_: 0.60, brx: 0.38, bry: 0.40, blx: 0.62, bly: 0.59), rotation: -5, scale: 0.98),
            .init(radii: .init(tlx: 0.63, tly: 0.52, trx: 0.37, try_: 0.61, brx: 0.45, bry: 0.39, blx: 0.55, bly: 0.48), rotation: 0, scale: 1)
        ]
        let cuts = [0.0, 0.33, 0.66, 1.0]
        let segment = p < cuts[1] ? 0 : p < cuts[2] ? 1 : 2
        let local = easeInOut((p - cuts[segment]) / (cuts[segment + 1] - cuts[segment]))
        let a = states[segment], b = states[segment + 1]
        return .init(
            radii: .mix(a.radii, b.radii, CGFloat(local)),
            rotation: a.rotation + (b.rotation - a.rotation) * local,
            scale: a.scale + (b.scale - a.scale) * CGFloat(local)
        )
    }

    private static func easeInOut(_ value: Double) -> Double {
        let target = max(0, min(1, value))
        var u = target
        for _ in 0..<8 {
            let omt = 1 - u
            let x = 3 * omt * omt * u * 0.42 + 3 * omt * u * u * 0.58 + u * u * u
            let dx = 3 * omt * omt * 0.42 + 6 * omt * u * (0.58 - 0.42) + 3 * u * u * (1 - 0.58)
            if abs(dx) > 0.0001 { u -= (x - target) / dx }
            u = max(0, min(1, u))
        }
        return 3 * (1 - u) * u * u + u * u * u
    }
}

private struct NoopTrendSignal: Identifiable {
    var id: String { key }
    let key: String
    let name: String
    let value: String
    let unit: String
    let delta: String
    let read: String
    let chart: DatedChartSeries
    let color: Color
    let flat: Bool
    let improved: Bool
}

private struct NoopAttendanceCard: View {
    /// The last 84 days (0 nothing · 1 slept, worn · 2 moved as well). Nil draws the prototype grid.
    var live: [Int]? = nil

    @Environment(\.noopNeon) private var neon
    /// In Neon the days are white, more of it for more recorded.
    private var moved: Color { neon == nil ? NoopA4.green : .white.opacity(0.92) }
    private var slept: Color { neon == nil ? NoopA4.green.opacity(0.28) : .white.opacity(0.38) }
    private var none: Color { .white.opacity(neon == nil ? 0.06 : 0.10) }

    private var recordedDays: Int { live?.filter { $0 > 0 }.count ?? 79 }

    var body: some View {
        NoopHTMLCard(radius: 22, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    NoopSectionLabel("Recorded days")
                    Spacer()
                    Text("12 weeks \u{00B7} \(recordedDays) of 84 days")
                        .noopCardFont(.sans(NoopType.eyebrow))
                        .foregroundStyle(.noopCardFaint)
                }
                HStack(spacing: 4) {
                    ForEach(0..<12, id: \.self) { column in
                        VStack(spacing: 4) {
                            ForEach(0..<7, id: \.self) { row in
                                let index = column * 7 + row
                                let state = live.map { $0.indices.contains(index) ? $0[index] : 0 }
                                let gap = state.map { $0 == 0 } ?? (index % 23 == 4 || (index > 30 && index < 34))
                                let active = state.map { $0 == 2 } ?? (!gap && (index % 3 == 0 || index % 7 == 5))
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(gap ? none : active ? moved : slept)
                                    .frame(height: 9)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                NoopFlowLayout(spacing: 12) {
                    key("Sleep recorded", color: slept)
                    key("Activity recorded", color: moved)
                    key("No record", color: none)
                }
                Text("A fixed twelve-week view of the available record. Gaps mean no data was recorded.")
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .noopA4LineBox(fontSize: 11.5, ratio: 1.55)
            }
        }
    }

    private func key(_ title: String, color: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color).frame(width: 9, height: 9)
            Text(title.noopLocalized).noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
        }
    }
}

private struct NoopRhythmScreen: View {
    var navigation: NoopNavigation
    let window: NoopTrendWindow
    let live: NoopTrendsRecord
    @AppStorage("noop.schedule.kind") private var scheduleKind = "mostly-nights"
    @Environment(\.noopPageInSheet) private var inSheet

    /// The weeks shown: the window, cut to start at the first recorded week, so a short record fills the
    /// charts instead of their right edge.
    private var weeks: Int {
        let firstSleep = live.sleep.firstIndex { ($0 ?? 0) > 0 }
        let firstDrift = live.drift.firstIndex { $0 != nil }
        guard let first = [firstSleep, firstDrift].compactMap({ $0 }).min() else { return window.count }
        return min(window.count, max(2, live.weekStarts.count - first))
    }

    private var sleepChart: DatedChartSeries {
        return DatedChartSeries(dates: Array(live.weekStarts.suffix(weeks)),
                                values: Array(live.sleep.suffix(weeks)))
    }
    private var sleep: [Double] { sleepChart.values }
    /// Weekly drift; a week with no night stays an empty slot on the bars.
    private var driftSlots: [Double?] {
        return Array(live.drift.suffix(weeks))
    }
    private var drift: [Double] { driftSlots.compactMap { $0 } }
    /// The demo's 7h 12m, or the app's sleep planning target for a real record.
    private var needHours: Double { live.needMin / 60 }
    private var needText: String { NoopRestRecord.duration(live.needMin) }
    /// Four dates across the weeks shown.
    private var axisLabels: [String] {
        let starts = Array(live.weekStarts.suffix(weeks))
        guard starts.count >= 4 else { return window.axis(weekStarts: live.weekStarts) }
        let f = NoopDateFormatters.template(weeks > 10 ? "MMM" : "d MMM")
        return [0, 1, 2, 3].map { f.string(from: starts[$0 * (starts.count - 1) / 3]) }
    }
    private var isNightWorker: Bool { NoopScheduleInference.isNightWorker(kind: scheduleKind) }

    var body: some View {
        let empty = live.loaded && live.nights.isEmpty && drift.isEmpty
        // A split window (the iPhone Duo open): the line and the sleep chart before the fold, the drift and the
        // rows after it.
        return NoopScreen(bottomInset: inSheet ? 32 : 116, topInset: 56, columns: true) {
            VStack(alignment: .leading, spacing: 0) {
                if !inSheet {
                    NoopA4BackHeader(label: navigation.previousScreenTitle ?? "Trends", action: navigation.back)
                }
                NoopSpreadStack(spacing: NoopSpace.l) {
                if empty {
                    // No nights yet: one line and the way to get them, not two empty charts and rows of dashes.
                    VStack(alignment: .leading, spacing: NoopSpace.s) {
                        Text("Your rhythm shows here once Aura has a few nights. Wear your device to bed, or choose where Aura reads sleep from.")
                            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                        if !inSheet {
                            NoopActionButton(title: "Sleep sources", variant: .secondary, size: .small, fullWidth: false) {
                                navigation.push(.sources)
                            }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(sleep.isEmpty ? "" : "You sleep \(formattedSleep) a night on average. The dashed line is your target.")
                            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                            .noopA4LineBox(fontSize: 13.5, ratio: 1.6)
                    }

                    VStack(alignment: .leading, spacing: NoopSpace.s) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(isNightWorker ? String(localized: "Main sleep against target") : String(localized: "Sleep against target"))
                                .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            Spacer()
                            Text("target \(needText)")
                                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                        }
                        NoopA4SleepChart(chart: sleepChart, need: needHours)
                            .frame(height: 200)
                        axis
                    }
                    .modifier(NoopMetricSection(flat: true))
                }
                } content: {
                if !empty {
                    VStack(alignment: .leading, spacing: NoopSpace.s) {
                        VStack(alignment: .leading, spacing: NoopSpace.s) {
                            Text(isNightWorker ? String(localized: "How far your anchor drifted") : String(localized: "How far sleep onset drifted"))
                                .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            HStack(alignment: .bottom, spacing: 3) {
                                ForEach(Array(driftSlots.enumerated()), id: \.offset) { _, slot in
                                    let value = slot ?? 0
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .fill(slot == nil ? Color.clear : value > 40 ? NoopA4.warm : value > 26 ? NoopA4.lavender.opacity(0.75) : NoopA4.green)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: max(4, 132 * value / max(1, drift.max() ?? 1)))
                                }
                            }
                            .frame(height: 136, alignment: .bottom)
                            axis
                            Text("Each bar is how far that week's bedtimes moved from your usual one.")
                                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        }
                    }
                    .modifier(NoopMetricSection(flat: true))

                    VStack(alignment: .leading, spacing: 0) {
                        VStack(spacing: 0) {
                            rhythmRow("Nights at or above target",
                                      detail: "in this window", value: nightsOverNeed.map { "\($0)%" } ?? "\u{2014}")
                            Divider().overlay(NoopHTMLColor.border).frame(height: 0.5)
                            rhythmRow(isNightWorker ? "Anchor drift, latest recorded week" : "Sleep onset drift, latest recorded week", detail: "weekly average", value: drift.last.map { String(localized: "\(Int($0.rounded())) min") } ?? "\u{2014}")
                            Divider().overlay(NoopHTMLColor.border).frame(height: 0.5)
                            rhythmRow(isNightWorker ? "Anchor drift, first recorded week" : "Sleep onset drift, first recorded week", detail: "same window", value: drift.first.map { String(localized: "\(Int($0.rounded())) min") } ?? "\u{2014}", warm: true)
                            Divider().overlay(NoopHTMLColor.border).frame(height: 0.5)
                            rhythmRow("Longest steady stretch", detail: "under 30 minutes of drift", value: longestStretch)
                        }
                    }
                    .modifier(NoopMetricSection(flat: true))
                }

                }
                .padding(.top, 8)
            }
        }
    }

    private var axis: some View {
        HStack { ForEach(Array(axisLabels.enumerated()), id: \.offset) { i, label in Text(label.noopLocalized); if i < axisLabels.count - 1 { Spacer() } } }
            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
    }

    /// Consecutive weeks under thirty minutes of drift; the example's "11 weeks" in the demo.
    private var longestStretch: String {
        guard driftSlots.contains(where: { $0 != nil }) else { return "\u{2014}" }
        var best = 0, run = 0
        for slot in driftSlots {
            if let v = slot, v < 30 { run += 1; best = max(best, run) } else { run = 0 }
        }
        return best == 1 ? String(localized: "1 week") : String(localized: "\(best) weeks")
    }

    private var formattedSleep: String {
        let hours = sleep.reduce(0, +) / Double(max(1, sleep.count))
        let minutes = Int((hours * 60).rounded())
        return NoopDurationText.short(minutes: minutes, padMinutes: true, showZeroHours: true)
    }

    private var nightsOverNeed: Int? {
        let from = live.weekStarts.suffix(weeks).first ?? .distantPast
        let nights = live.nights.filter { $0.day >= from }
        guard !nights.isEmpty else { return nil }
        return Int((Double(nights.filter { $0.minutes >= live.needMin }.count) / Double(nights.count) * 100).rounded())
    }

    private func rhythmRow(_ title: String, detail: String, value: String, warm: Bool = false) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote))
                Text(detail.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            Spacer()
            Text(value.noopLocalized)
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
                .foregroundStyle(warm ? Color(hex: 0xF3C888) : NoopHTMLColor.ink)
                .monospacedDigit()
        }
        .frame(minHeight: 56)
    }
}

private struct NoopA4BackHeader: View {
    let label: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            NoopBackButton(action: action)
            NoopBackTitle(label)
            Spacer(minLength: 0)
        }
        .frame(minHeight: NoopCloseButton.side)
        .padding(.horizontal, -2)
        .padding(.bottom, 8)
    }
}

struct NoopA4CSSChevron: View {
    enum Direction: Equatable { case left, right }
    let direction: Direction
    let color: Color

    var body: some View {
        Canvas { context, _ in
            var path = Path()
            if direction == .left {
                path.move(to: CGPoint(x: 8.2, y: 0.8))
                path.addLine(to: CGPoint(x: 0.8, y: 8.2))
                path.addLine(to: CGPoint(x: 8.2, y: 15.6))
            } else {
                path.move(to: CGPoint(x: 0.8, y: 0.8))
                path.addLine(to: CGPoint(x: 7.2, y: 7.2))
                path.addLine(to: CGPoint(x: 0.8, y: 13.6))
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineCap: .butt, lineJoin: .miter))
        }
        .frame(width: direction == .left ? 9 : 8, height: direction == .left ? 16.4 : 14.4)
    }
}

private struct NoopA4SleepChart: View {
    let chart: DatedChartSeries
    let need: Double
    // The plot zooms by itself.
    var body: some View {
        NoopHistoryPlot(presentation: .init(series: chart, showVariability: false, references: [need]), tint: NoopA4.lavender,
                        referenceValue: need, spokenTitle: String(localized: "Hours slept"), valueLabel: { $0.formatted(.number.precision(.fractionLength(1))) })
    }
}

private struct NoopA4LineBoxModifier: ViewModifier {
    let fontSize: CGFloat
    let ratio: CGFloat

    func body(content: Content) -> some View {
        // Instrument Sans' bundled face has a 1.22 em native line box. CSS supplies
        // explicit leading around that box, including half-leading above and below.
        let native = fontSize * 1.22
        let target = fontSize * ratio
        let leading = max(0, target - native)
        content
            .lineSpacing(leading)
            .padding(.vertical, leading / 2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private extension View {
    func noopA4LineBox(fontSize: CGFloat, ratio: CGFloat) -> some View {
        modifier(NoopA4LineBoxModifier(fontSize: fontSize, ratio: ratio))
    }
}
