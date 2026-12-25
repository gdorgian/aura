import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import StrandImport
import StrandDesign
import WhoopStore

// MARK: - Biomarkers

struct NoopLabsHome: View {
    var navigation: NoopNavigation
    let draft: NoopLabReviewDraft
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @State private var book = NoopLabBook()
    @State private var bloodSheetOpen = false
    @State private var retestOpen = false
    @State private var reports: [NoopLabReports.Report] = []
    @State private var openReport: NoopLabReports.Report?
    @State private var openWord: NoopLabWordReading?
    /// Bumped when a report is re-dated or deleted. Those change lab rows but no daily data, so
    /// `repo.refreshSeq` stays put and the list would keep showing the old results.
    @State private var labRevision = 0
    /// A new Blood age sends one sweep of light along the helix.
    @State private var burstStart: Date?
    private static let seenBloodAgeKey = "labs.bloodAge.seen"
    private var allMarkers: [NoopLabMarker] { NoopLabMarker.all(attaching: book) }
    /// Only markers with a result, once there is one; before that, the nine to start with.
    private var markers: [NoopLabMarker] {
        let recorded = allMarkers.filter(\.isRecorded)
        return recorded.isEmpty ? allMarkers : recorded
    }
    /// The recorded markers in a report's groups and order.
    private var panels: [(panel: NoopLabPanel, markers: [NoopLabMarker])] {
        let recorded = allMarkers.filter(\.isRecorded)
        return NoopLabPanel.allCases.compactMap { panel in
            let inPanel = recorded.filter { NoopLabPanel.of($0.storeKey) == panel }
                .sorted { NoopLabPanel.order($0.storeKey) < NoopLabPanel.order($1.storeKey) }
            return inPanel.isEmpty ? nil : (panel, inPanel)
        }
    }
    /// Seeded, the hero counts band membership, because the fixture carries the design's bands.
    /// In Release there are no bands to count, so it reports what is actually recorded rather than
    /// asserting nine markers sit inside ranges nobody supplied.
    private var heroCount: Int { recordedCount}
    private var labStates: [String: NoopLabMarkerState] {
        Dictionary(book.markers.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    }
    private var bloodResult: NoopBloodAge.Result { NoopBloodAge.compute(states: labStates, dateOfBirth: profile.dateOfBirth) }
    private var bloodTests: [NoopBloodAge.Test] { NoopBloodAge.history(states: labStates, dateOfBirth: profile.dateOfBirth) }
    /// Blood age, once all nine of its markers are in: the hero's number.
    private var bloodReady: (years: Double, realAge: Double)? {
        if case let .ready(years, realAge, _) = bloodResult { return (years, realAge) }
        return nil
    }
    private var heroValueText: String {
        return book.hasLoaded && !book.unavailable ? "\(heroCount)" : "—"
    }
    private var heroCaption: String {
        return recordedCount > 0 ? String(localized: "markers recorded") : String(localized: "of \(markers.count) recorded")
    }
    private var outsideCount: Int { 0 }
    private var recordedCount: Int { markers.filter(\.isRecorded).count }
    private var outOfBandLine: String {
        guard book.hasLoaded else {
            return "opening the Lab Book"
        }
        if book.unavailable {
            return recordedCount > 0 ? "the Lab Book could not be refreshed" : "the Lab Book could not be opened"
        }
        guard recordedCount > 0 else {
            return "nothing recorded yet"
        }
        // No shipped reference ranges, so nothing here may be described as inside or outside
        // one. The line names the sources instead, which is a recorded fact.
        let sources = book.sources
        if sources == ["manual"] { return String(localized: "entered by hand") }
        if sources.isEmpty { return "recorded on this phone" }
        return sources.count == 1 ? String(localized: "from 1 source, kept on this phone") : String(localized: "from \(sources.count) sources, kept on this phone")
    }
    private var latestDrawLabel: String? {
        // The most recent day a reading is dated to. No clinic: the store records a source, not a
        // laboratory, and naming one would be inventing provenance.
        return book.latestDateLabel
    }
    /// Blood age at the heart of the page: the ring around the number, then one line that compares it
    /// with the test before, or says where the readings come from.
    @ViewBuilder private var bloodHero: some View {
        if let recipe = NoopHeroFamily.current.recipe, recipe.sand != nil { wovenHero(recipe) } else { helixHero }
    }

    /// The same reading in a ring woven of the results.
    private func wovenHero(_ recipe: NoopThemeRecipe) -> some View {
        let ready = bloodReady
        let needsProfile: Bool = { if case .noProfile = bloodResult { return true }; return false }()
        let count = bloodResult.counted
        let strands = markers.filter(\.isRecorded).map { marker -> NoopKitColor in
            let status = Self.status(marker)
            // Without a printed range a result is neither good nor bad.
            return status.label == marker.bandTag ? recipe.tones.neutral : NoopKitMarker.step(status.color, recipe, short: true) ?? recipe.tones.neutral
        }
        return VStack(spacing: NoopSpace.xs) {
            NoopKitWeave(recipe: recipe, strands: strands, figure: ready.map { $0.years.formatted(.number.precision(.fractionLength(1))) } ?? (needsProfile ? "—" : "\(count)"),
                         caption: ready == nil ? String(localized: "of 9 markers") : String(localized: "blood age"))
                .contentShape(Circle())
                .noopPressableCard { bloodSheetOpen = true }
                .disabled(bloodTests.isEmpty)
            if let ready { gapPill(ready) }
            subline(ready, needsProfile: needsProfile)
            wovenCounts(recipe)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    /// How many results lie in, under and over the range their report printed; nothing without one.
    @ViewBuilder private func wovenCounts(_ recipe: NoopThemeRecipe) -> some View {
        let labels = markers.filter(\.isRecorded).map { Self.status($0).label }
        let counts = [(String(localized: "In range"), NoopHTMLColor.green), (String(localized: "Low"), NoopHTMLColor.warm), (String(localized: "High"), NoopHTMLColor.red)]
            .map { name, color in (name: name, count: labels.filter { $0 == name }.count, color: NoopKitMarker.step(color, recipe, short: true) ?? recipe.tones.neutral) }
        if counts.contains(where: { $0.count > 0 }) {
            HStack {
                ForEach(counts, id: \.name) { item in
                    VStack(spacing: 2) {
                        NoopOutlineFigure(text: "\(item.count)", size: 24).foregroundStyle(Color(hex: item.color))
                        Text(verbatim: item.name).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(recipe.quiet).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, NoopSpace.s)
        }
    }

    private var helixHero: some View {
        let ready = bloodReady
        let needsProfile: Bool = { if case .noProfile = bloodResult { return true }; return false }()
        let result = bloodResult
        let missing = Set(result.gaps.map(\.key))
        return VStack(alignment: .leading, spacing: 4) {
            // The helix whole: nine rungs, Blood age's nine markers, lit as each counts.
            NoopHelixHero(markers: NoopBloodAge.keys.map { NoopHelixMarker(id: $0, outOfBand: false, missing: missing.contains($0)) },
                          burstStart: burstStart)
                .contentShape(Rectangle())
                .noopPressableCard { bloodSheetOpen = true }
                .disabled(bloodTests.isEmpty)
                .accessibilityLabel("Blood age")
                .accessibilityHidden(bloodTests.isEmpty)

            // The reading: the number and its gap on one line, what moved under it.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(ready.map { $0.years.formatted(.number.precision(.fractionLength(1))) } ?? (needsProfile ? "—" : "\(result.counted)"))
                    .font(NoopHTMLFont.outfit200(46)).tracking(-2).monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.ink)
                    .contentTransition(.numericText())
                Text(ready == nil ? String(localized: "of 9 markers") : String(localized: "blood age"))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                Spacer(minLength: 8)
                if let ready { gapPill(ready) }
            }
            subline(ready, needsProfile: needsProfile)
        }
        .padding(.top, 4)
    }

    /// The gap to your real age as a pill, the way Trends marks a marker's years: green under, warm over.
    private func gapPill(_ ready: (years: Double, realAge: Double)) -> some View {
        let gap = ready.realAge - ready.years
        let years = abs(gap).formatted(.number.precision(.fractionLength(1)))
        let tint = gap >= -0.5 ? NoopHTMLColor.green : NoopHTMLColor.warm
        let label = abs(gap) < 0.5 ? String(localized: "your age")
            : gap > 0 ? String(localized: "\(years) yr younger") : String(localized: "\(years) yr older")
        return Text(label)
            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
            .foregroundStyle(tint)
            .padding(.horizontal, 11).frame(height: 28)
            .background(tint.opacity(0.14), in: Capsule())
            .overlay(Capsule().stroke(tint.opacity(0.28), lineWidth: 0.5))
    }

    /// Under the number: the move since the last test, as Body age shows its week, then the real age.
    @ViewBuilder private func subline(_ ready: (years: Double, realAge: Double)?, needsProfile: Bool) -> some View {
        if let ready {
            HStack(spacing: 6) {
                if bloodTests.count >= 2, let latest = bloodTests.last {
                    let previous = bloodTests[bloodTests.count - 2]
                    let change = latest.years - previous.years
                    let tint = change <= 0 ? NoopHTMLColor.green : NoopHTMLColor.warm
                    Text("\(change <= 0 ? "↓" : "↑") \(abs(change).formatted(.number.precision(.fractionLength(1)))) since \(previous.date.formatted(.dateTime.month(.abbreviated).year()))")
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).foregroundStyle(tint)
                    Text("·").foregroundStyle(NoopQuietInk())
                }
                Text("real age \(ready.realAge.formatted(.number.precision(.fractionLength(1))))")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow))
        } else {
            Text(needsProfile ? String(localized: "Confirm your birth date for your blood age")
                 : bloodResult.hasUnusable ? String(localized: "Some results do not count yet, see below")
                 : String(localized: "A chemistry panel completes your blood age"))
                .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
        }
    }

    private var bloodLine: String {
        if bloodTests.count >= 2, let latest = bloodTests.last {
            let previous = bloodTests[bloodTests.count - 2]
            let change = latest.years - previous.years
            let when = previous.date.formatted(.dateTime.month(.wide).year())
            if abs(change) < 0.05 { return String(localized: "the same as in \(when)") }
            return String(localized: "\(abs(change).formatted(.number.precision(.fractionLength(1)))) \(change < 0 ? String(localized: "younger") : String(localized: "older")) than in \(when)")
        }
        let sources = outOfBandLine
        return String(localized: "\(recordedCount) markers recorded · \(sources)")
    }

    /// Where the latest result sits in the range its lab printed: "In range", "High", "Low", in the
    /// zone's colour. With no printed range, the plain recorded tag.
    static func status(_ marker: NoopLabMarker) -> (label: String, color: Color) {
        guard let value = marker.value, let text = marker.live?.referenceText, let band = NoopLabBand(text),
              let zone = band.zones.first(where: { $0.range.contains(value) }) else {
            return (marker.bandTag, marker.color)
        }
        return (zone.label, zone.color)
    }

    @ViewBuilder private func markerCard(_ rows: [NoopLabMarker], open: @escaping (NoopLabMarker) -> Void) -> some View {
        if let recipe = NoopHeroFamily.current.recipe, recipe.sand != nil { markerLines(rows, recipe, open: open) } else { markerRows(rows, open: open) }
    }

    /// The results as a list on the open page, each on the range its report printed.
    private func markerLines(_ rows: [NoopLabMarker], _ recipe: NoopThemeRecipe, open: @escaping (NoopLabMarker) -> Void) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { marker in
                let status = Self.status(marker), zones = marker.live?.referenceText.flatMap { NoopLabBand($0)?.zones } ?? []
                Button { open(marker) } label: {
                    NoopKitMarker(recipe: recipe, name: marker.name.noopLocalized, word: marker.live?.referenceText.map { status.label.noopLocalized + " · " + NoopLabBand.short($0) } ?? marker.listDetail.noopLocalized, tint: status.label == marker.bandTag || status.label == String(localized: "In range") ? nil : status.color,
                                  zones: zones, value: marker.value, figure: marker.valueText, unit: NoopLabUnit.pretty(marker.shownUnit).noopLocalized)
                }
                .buttonStyle(NoopPlainHitStyle())
            }
        }
    }

    private func markerRows(_ rows: [NoopLabMarker], open: @escaping (NoopLabMarker) -> Void) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, marker in
                Button { open(marker) } label: {
                    HStack(spacing: 12) {
                        let status = Self.status(marker)
                        Circle().fill(status.color).shadow(color: status.color, radius: 5).frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(marker.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption))
                            Text(marker.listDetail.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.eyebrow))
                                .foregroundStyle(NoopQuietInk())
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(marker.valueText.noopLocalized).font(NoopHTMLFont.outfit(NoopType.body, weight: .light))
                                Text(NoopLabUnit.pretty(marker.shownUnit).noopLocalized).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                            }
                            Text(status.label.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                                .foregroundStyle(status.label == marker.bandTag ? NoopHTMLColor.copy : status.color)
                        }
                        NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                    }
                    .frame(minHeight: 62)
                    .padding(.vertical, 13)
                }
                .buttonStyle(NoopPlainHitStyle())
                if index < rows.count - 1 { Divider().overlay(NoopHTMLColor.border) }
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.vertical, 6)
        .noopPageCard(24)
    }

    /// The latest word result of each test (urine "Negative"), newest first.
    private var latestWords: [NoopLabWordReading] {
        var seen = Set<String>()
        return book.wordResults.reversed().filter { seen.insert($0.key).inserted }
    }

    private func wordCard(_ words: [NoopLabWordReading]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(words.enumerated()), id: \.element.id) { index, word in
                if index > 0 { Divider().overlay(NoopHTMLColor.border) }
                Button { openWord = word } label: {
                    HStack(spacing: NoopSpace.s) {
                        NoopLabWordRow(word: word, showsDate: true)
                        NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .noopPageCard(24)
    }

    /// Each kept report: the first page as a thumbnail, its date, and how many pages and results it holds.
    private var reportList: some View {
        VStack(spacing: 0) {
            ForEach(Array(reports.enumerated()), id: \.element.id) { index, report in
                if index > 0 { Divider().overlay(NoopHTMLColor.border).padding(.leading, 64) }
                Button { openReport = report } label: {
                    HStack(spacing: NoopSpace.s) {
                        NoopLabPageThumb(url: report.pages.first, stacked: report.pages.count > 1)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(NoopLabReports.displayTitle(report))
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Text(report.info == nil ? reportCaption(report)
                                 : "\(NoopLabReports.title(report.day)) · \(reportCaption(report))")
                                .font(NoopHTMLFont.sans(NoopType.eyebrow))
                                .foregroundStyle(NoopHTMLColor.copy)
                                .monospacedDigit()
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.chevronDim)
                    }
                    .padding(.vertical, NoopSpace.s)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel(Text("\(NoopLabReports.title(report.day)), \(reportCaption(report))"))
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .noopPageCard(24)
    }

    private func reportCaption(_ report: NoopLabReports.Report) -> String {
        let readings = book.markers.reduce(0) { sum, marker in
            sum + marker.history.filter { $0.day == report.day }.count
        } + Set(book.wordResults.filter { $0.day == report.day }.map(\.key)).count
        let pages = report.pages.isEmpty ? String(localized: "Typed in")
            : report.pages.count == 1 ? String(localized: "1 page") : String(localized: "\(report.pages.count) pages")
        let results = readings == 1 ? String(localized: "1 result") : String(localized: "\(readings) results")
        return readings == 0 ? pages : "\(pages) · \(results)"
    }

    var body: some View {
        // A split window (the iPhone Duo open): the header and the helix before the fold, kept in view, the
        // markers after it; a marker's sheet then takes the side before the fold.
        NoopScreen(bottomInset: 118, topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 2) {
                HStack(spacing: 12) {
                    // Bloodwork is entered from Trends; search and deep links retain their origin.
                    NoopBackButton { navigation.back(or: .trends) }
                    NoopBackTitle(navigation.previousScreenTitle ?? "Trends")
                    Spacer()
                    // Add results enters the picker. It must not raise a photo-source dialogue:
                    // the picker is where the privacy sentence lives, and where the by-hand route
                    // is offered alongside the camera.
                    NoopActionButton(title: "Add results", size: .small, fullWidth: false) { navigation.enterLabPicker() }
                }
                .padding(.horizontal, -2)
                // A report being read, or read and waiting: at the top, so it is the first thing seen.
                if draft.origin == .photo, draft.state != .empty {
                    NoopLabReadingCard(draft: draft) { navigation.push(.review) }
                        .padding(.top, 10)
                        .transition(.opacity.combined(with: .offset(y: -6)))
                }
                // Markers due for a new test.
                let due = NoopLabRetest.due(book.markers)
                if !due.isEmpty {
                    NoopLabRetestRow(due: due) { retestOpen = true }
                        .padding(.top, 10)
                }
                HStack {
                    NoopSectionLabel("Biomarkers")
                    Spacer()
                    if let latestDrawLabel {
                        Text(latestDrawLabel.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.eyebrow))
                            .foregroundStyle(NoopQuietInk())
                    }
                }
                .padding(.top, 8)
                if recordedCount > 0 {
                    bloodHero
                } else {
                NoopHelixHero(markers: markers.map { NoopHelixMarker(id: $0.id, outOfBand: false) })
                    .padding(.top, 6)

                // The helix has no centre to hold the count, so the reading sits under it: the
                // numeral on the left, the caption naming what a rung is on the right.
                HStack(alignment: .bottom, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(heroValueText.noopLocalized)
                                .font(NoopHTMLFont.outfit200(38))
                                .tracking(-1.71)
                                .monospacedDigit()
                            Text(heroCaption.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.eyebrow))
                                .foregroundStyle(NoopQuietInk())
                                .fixedSize()
                        }
                        Text(outOfBandLine.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.eyebrow))
                            .foregroundStyle(NoopQuietInk())
                            .fixedSize()
                    }
                    Spacer(minLength: 0)
                    Text("each rung is one marker")
                        .font(NoopHTMLFont.sans(NoopType.eyebrow))
                        .foregroundStyle(NoopQuietInk())
                        .multilineTextAlignment(.trailing)
                        .lineSpacing(3)
                }

                }
            } content: {
                // The ring carries Blood age; the card only lists what is still needed.
                if !panels.isEmpty, case .missing = bloodResult {
                    NoopBloodAgeCard(result: bloodResult, tests: bloodTests, addResults: { navigation.enterLabPicker() })
                        .padding(.top, 14)
                }
                if panels.isEmpty {
                    markerCard(markers) { _ in navigation.enterLabPicker() }
                        .padding(.top, 10)
                } else {
                    ForEach(panels, id: \.panel) { group in
                        NoopSectionLabel(group.panel.title)
                            .padding(.top, 18)
                        markerCard(group.markers) { marker in
                            // The marker opens in the sheet every metric uses, its panel's markers as chips.
                            navigation.metricSheet = .init(metricID: NoopMetric.labID(marker.storeKey), group: "lab",
                                                           peers: group.markers.map(\.storeKey))
                        }
                        .padding(.top, 8)
                    }
                }

                if !latestWords.isEmpty {
                    NoopSectionLabel("Results in words")
                        .padding(.top, 18)
                    wordCard(latestWords)
                        .padding(.top, 8)
                }

                if !reports.isEmpty {
                    NoopSectionLabel("Reports")
                        .padding(.top, 18)
                    reportList
                        .padding(.top, 8)
                }

                NoopHTMLCard(radius: 24, padding: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        NoopSectionLabel("Not measured here")
                        Text("Nothing on this screen came from your wearable. These are numbers you or your clinic entered, kept beside its data so they can be read together — and dated, because a ferritin from March is not a fact about today.")
                            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy).lineSpacing(4)
                    }
                }
                .padding(.top, 10)
                Text("Reference bands are the laboratory's, not a target. Out of range is a reason to look closer, not a verdict: a marker outside its range shows what usually moves it, and when to see a doctor.")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk()).lineSpacing(3)
                    .padding(.horizontal, 2)
                    .padding(.top, 6)
            }
        }
        // Keyed on the refresh count too: Labs stays mounted under Review, so returning from a save
        // does not re-run a task keyed on the strap alone, and the list showed nothing new.
        .sheet(item: $openWord) { word in
            NoopLabWordHistory(name: word.name, readings: book.wordResults.filter { $0.key == word.key }.reversed())
                .noopSheet([.medium, .large])
        }
        .sheet(item: $openReport) { report in
            let owners = NoopLabSheetData.shared.owners
            NoopLabReportSummary(report: report, owners: owners, states: book.markers,
                                 words: book.wordResults.filter { owners.report(id: $0.id, day: $0.day)?.id == report.id },
                                 changed: { reports = NoopLabReports.all(); labRevision += 1 })
                .environment(repo)
                .noopSheet()
        }
        .sheet(isPresented: $retestOpen) {
            NoopLabRetestSheet(due: NoopLabRetest.due(book.markers)) { navigation.enterLabPicker() }
                .noopSheet()
        }
        .sheet(isPresented: $bloodSheetOpen) {
            if let metric = NoopMetric.bloodAge(bloodTests) {
                NoopMetricSheet(metrics: [metric], selectedID: metric.id)
                    .environment(repo)
                    .noopSheet()
            }
        }
        // A lab save changes no strap data, so `refreshSeq` can stay put; the save says so itself.
        .onReceive(NotificationCenter.default.publisher(for: .noopLabsChanged)) { _ in labRevision += 1 }
        .task(id: "\(repo.deviceId)-\(repo.refreshSeq)-\(labRevision)") {
            // Read once on arrival, and again if the active strap changes. Save calls
            // `repo.refresh()` and resets to `labs`, so returning from `review` re-runs this and
            // the list shows what was actually written rather than what was typed.
            await book.load(store: await repo.storeHandle(), deviceId: repo.deviceId)
            await NoopLabReports.ready()
            reports = NoopLabReports.all()
            NoopLabSheetData.shared.owners = .init(reports)
            NoopLabSheetData.shared.states = Dictionary(book.markers.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            if let latest = bloodTests.last {
                let seen = UserDefaults.standard.double(forKey: Self.seenBloodAgeKey)
                if latest.date.timeIntervalSince1970 > seen {
                    UserDefaults.standard.set(latest.date.timeIntervalSince1970, forKey: Self.seenBloodAgeKey)
                    try? await Task.sleep(for: .milliseconds(500))
                    burstStart = Date()
                }
            }
        }
    }
}


/// One report at a glance: what came back outside its range first, then every other result of that day,
/// and the pages one tap away.
/// The report in flight: Reading with a shimmer and how long ago it was
/// added, then Ready for review with how many results it found. Tapping opens the review.
struct NoopLabReadingCard: View {
    let draft: NoopLabReviewDraft
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var title: String {
        switch draft.state {
        case .reading: String(localized: "Reading your report")
        case .askingConsent: String(localized: "Needs your OK to read")
        case .read: String(localized: "Ready for review")
        case .nothingLegible: String(localized: "Couldn't read it")
        case .empty: ""
        }
    }

    private var detail: String {
        switch draft.state {
        case .reading:
            let ago = draft.startedAt.map { RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date()) }
            return [draft.filename, ago.map { String(localized: "added \($0)") }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        case .askingConsent: return String(localized: "Choose where it is read")
        case .read:
            let n = draft.candidates.count
            return [n == 1 ? String(localized: "1 result") : String(localized: "\(n) results"), draft.captionDate].compactMap { $0 }.joined(separator: " · ")
        case .nothingLegible: return String(localized: "Try a clearer photo, or enter results by hand")
        case .empty: return ""
        }
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                Group {
                    if let image = draft.image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Color.white.opacity(0.06)
                    }
                }
                .frame(width: 44, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(draft.state == .read ? NoopHTMLColor.green : NoopHTMLColor.ink)
                    Text(detail).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineLimit(1)
                }
                Spacer(minLength: 8)
                if draft.state == .reading {
                    ProgressView().controlSize(.small).tint(NoopHTMLColor.copy)
                } else {
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(NoopHTMLColor.chevronDim)
                }
            }
            .padding(14)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(draft.state == .read ? NoopHTMLColor.green.opacity(0.5) : NoopHTMLColor.border, lineWidth: draft.state == .read ? 1 : 0.5))
            .overlay {
                // A soft sweep while it reads, so the card is plainly working.
                if draft.state == .reading && !reduceMotion {
                    NoopAnimatedTimeline() { ctx in
                        let p = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                        GeometryReader { geo in
                            LinearGradient(colors: [.clear, .white.opacity(0.07), .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: geo.size.width * 0.5)
                                .offset(x: -geo.size.width * 0.5 + geo.size.width * 1.5 * p)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .contextMenu {
            Button("Discard", systemImage: "trash", role: .destructive) { draft.scrub() }
        }
        .accessibilityElement(children: .combine)
        .animation(.smooth(duration: 0.3), value: draft.state)
    }
}

/// When a recorded marker is due for a new test. The nine Blood age
/// markers every 6 months (body age counts a test fully for 3 months, then less each quarter); markers that
/// change in weeks sooner; everything else once a year.
enum NoopLabRetest {
    struct Item: Identifiable {
        let state: NoopLabMarkerState
        let last: Date
        let due: Date
        var id: String { state.key }
        var overdue: Bool { due < Date() }
    }

    static func months(_ key: String) -> Int {
        switch key {
        case "hba1c", "ldl", "hdl", "non_hdl", "total_cholesterol", "triglycerides", "custom_apob",
             "vitamin_d", "ferritin", "iron", "transferrin_saturation", "vitamin_b12", "folate", "tsh", "free_t4": 3
        default: NoopBloodAge.keys.contains(key) ? 6 : 12
        }
    }

    /// Recorded markers due within 30 days or past due, most overdue first.
    static func due(_ markers: [NoopLabMarkerState], now: Date = Date()) -> [Item] {
        markers.compactMap { m -> Item? in
            guard let last = m.latest?.chartDate,
                  let due = Calendar.current.date(byAdding: .month, value: months(m.key), to: last),
                  due < now.addingTimeInterval(30 * 86_400) else { return nil }
            return Item(state: m, last: last, due: due)
        }
        .sorted { $0.due < $1.due }
    }

    /// "2 years overdue", "3 months overdue", "due in 2 weeks".
    static func when(_ item: Item, now: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: min(item.due, now), to: max(item.due, now))
        let span: String = (c.year ?? 0) > 0 ? String(localized: "\(c.year!) years")
            : (c.month ?? 0) > 0 ? String(localized: "\(c.month!) months")
            : String(localized: "\(max(1, (c.day ?? 0) / 7)) weeks")
        return item.overdue ? String(localized: "\(span) overdue") : String(localized: "due in \(span)")
    }
}

/// One line on Labs: how many markers are due, opening the list.
struct NoopLabRetestRow: View {
    let due: [NoopLabRetest.Item]
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: "calendar.badge.clock").font(.system(size: 16, weight: .semibold)).foregroundStyle(NoopHTMLColor.warm)
                    .frame(width: 36, height: 36).background(NoopHTMLColor.warm.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(due.count == 1 ? String(localized: "1 marker to retest") : String(localized: "\(due.count) markers to retest"))
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Text(due.prefix(3).map { $0.state.displayName }.joined(separator: ", ") + (due.count > 3 ? "…" : ""))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(NoopHTMLColor.chevronDim)
            }
            .padding(14)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
    }
}

/// The list: each marker's last test, when it was due, and how overdue it is, then a way to add results.
struct NoopLabRetestSheet: View {
    let due: [NoopLabRetest.Item]
    let add: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("A recent test keeps your body age sure: blood counts fully for 3 months, then less each quarter.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 6)
                ForEach(due) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(item.state.displayName.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        HStack(alignment: .top) {
                            column(item.last.formatted(.dateTime.day().month(.abbreviated).year()), String(localized: "last tested"))
                            column(item.due.formatted(.dateTime.day().month(.abbreviated).year()), String(localized: "due"))
                            Spacer(minLength: 0)
                            Text(NoopLabRetest.when(item)).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                                .foregroundStyle(item.overdue ? NoopHTMLColor.warm : NoopHTMLColor.copy)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.bottom, 100)
        }
        .noopSheetHeader { NoopSheetHeader(title: "To retest") { dismiss() } }
        .safeAreaInset(edge: .bottom) {
            NoopActionButton(title: "Add results") { dismiss(); add() }
                .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.s)
        }
        .background(NoopCanvasFill())
    }

    private func column(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
            Text(label).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
        }
        .frame(width: 110, alignment: .leading)
    }
}

/// Every numeric result of one report with its value and the lab's range as fields: a misread value or range is fixed
/// in one place. Saving rewrites the same readings.
struct NoopLabEditResults: View {
    let report: NoopLabReports.Report
    let saved: () -> Void
    @Environment(Repository.self) private var repo
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [LabMarkerRow] = []
    @State private var values: [String: String] = [:]
    @State private var lows: [String: String] = [:]
    @State private var highs: [String: String] = [:]
    @State private var saving = false

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(rows, id: \.id) { row in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(NoopLabBook.name(for: NoopLabBook.canonicalKey(row.markerKey)).noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        HStack(spacing: 10) {
                            field(String(localized: "Value"), $values[row.id], unit: NoopLabUnit.pretty(row.unit))
                        }
                        HStack(spacing: 10) {
                            field(String(localized: "Range low"), $lows[row.id], unit: nil)
                            Text("–").foregroundStyle(NoopQuietInk())
                            field(String(localized: "Range high"), $highs[row.id], unit: nil)
                        }
                    }
                    .padding(16)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.bottom, 100)
        }
        .scrollDismissesKeyboard(.interactively)
        .noopSheetHeader { NoopSheetHeader(title: "Edit results") { dismiss() } }
        .safeAreaInset(edge: .bottom) {
            NoopActionButton(title: "Save", enabled: !saving && !rows.isEmpty) { Task { await save() } }
                .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.s)
        }
        .background(NoopCanvasFill())
        .task { await load() }
    }

    private func field(_ label: String, _ text: Binding<String?>, unit: String?) -> some View {
        HStack(spacing: 6) {
            TextField(label, text: Binding(get: { text.wrappedValue ?? "" }, set: { text.wrappedValue = $0 }))
                .keyboardType(.decimalPad)
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink)
            if let unit, !unit.isEmpty {
                Text(unit).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .padding(.horizontal, 12).frame(height: 44)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityLabel(Text(label))
    }

    private static func number(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...3)).grouping(.never)) }
    private static func parse(_ s: String?) -> Double? {
        s.flatMap { Double($0.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) }
    }

    private func load() async {
        guard let store = await repo.storeHandle() else { return }
        rows = WhoopStore.eachReadingOnce((try? await NoopLabReports.rows(of: report, store: store)) ?? [], usable: BloodAgePanel.usable).filter { $0.value != nil }
        for row in rows {
            values[row.id] = row.value.map(Self.number)
            // The lab's printed range as two numbers: "13.5 - 17.5", "< 5", "> 40".
            let numbers = (row.referenceText ?? "").replacingOccurrences(of: ",", with: ".")
                .split(whereSeparator: { !"0123456789.".contains($0) }).compactMap { Double($0) }
            let text = row.referenceText ?? ""
            if numbers.count >= 2 { lows[row.id] = Self.number(numbers[0]); highs[row.id] = Self.number(numbers[1]) }
            else if let n = numbers.first { if text.contains(">") { lows[row.id] = Self.number(n) } else { highs[row.id] = Self.number(n) } }
        }
    }

    private func save() async {
        guard let store = await repo.storeHandle() else { return }
        saving = true
        let changed = rows.map { row -> LabMarkerRow in
            var r = row
            if let v = Self.parse(values[row.id]) { r.value = v }
            let low = Self.parse(lows[row.id]), high = Self.parse(highs[row.id])
            switch (low, high) {
            case let (l?, h?): r.referenceText = "\(Self.number(l)) - \(Self.number(h))"
            case let (l?, nil): r.referenceText = "> \(Self.number(l))"
            case let (nil, h?): r.referenceText = "< \(Self.number(h))"
            case (nil, nil): r.referenceText = nil
            }
            return r
        }
        .filter { new in rows.first { $0.id == new.id }.map { $0.value != new.value || $0.referenceText != new.referenceText } ?? false }
        if !changed.isEmpty {
            do { _ = try await store.upsertLabMarkers(changed, everyDevice: true) } catch {
                saving = false
                NoopToastCenter.shared.show(String(localized: "The results could not be saved. Try again."),
                                            symbol: "exclamationmark.triangle")
                return
            }
        }
        saved()
        await repo.refresh()
        dismiss()
    }
}

struct NoopLabReportSummary: View {
    let report: NoopLabReports.Report
    let owners: NoopLabReports.Owners
    let states: [NoopLabMarkerState]
    let words: [NoopLabWordReading]
    let changed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(Repository.self) private var repo
    @State private var openPage: Int?
    @State private var changingDate = false
    @State private var newDate = Date()
    @State private var confirmDelete = false
    @State private var working = false
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var editingResults = false

    struct Line: Identifiable {
        let id: String
        let name: String
        let value: String
        let unit: String
        let range: String?
        let status: (label: String, color: Color)?
        var flagged: Bool { status.map { $0.color != NoopHTMLColor.green } ?? false }
    }

    private var lines: [Line] {
        let all: [Line] = states.compactMap { state in
            guard let reading = state.history.last(where: { owners.report(id: $0.id, day: $0.day)?.id == report.id }) else { return nil }
            let zone = reading.referenceText.flatMap(NoopLabBand.init)?.zones.first { $0.range.contains(reading.value) }
            return Line(id: state.key, name: state.displayName,
                        value: reading.displayValue,
                        unit: reading.unit, range: reading.referenceText.map(NoopLabBand.short), status: zone.map { ($0.label, $0.color) })
        }
        let worded: [Line] = lastOfEachWord.map { word in
            Line(id: word.id, name: word.name, value: word.word, unit: "",
                 range: word.referenceText.map { String(localized: "expected \($0)") },
                 status: word.referenceText == nil ? nil
                    : word.isExpected ? (String(localized: "In range"), NoopHTMLColor.green)
                    : (String(localized: "Not expected"), NoopHTMLColor.warm))
        }
        return (all + worded).filter(\.flagged) + (all + worded).filter { !$0.flagged }
    }

    var body: some View {
        let lines = lines
        let flagged = lines.filter(\.flagged).count
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(NoopLabReports.displayTitle(report))
                        .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light))
                        .tracking(-0.6)
                    if let info = report.info, lines.isEmpty {
                        Text("\(info.kind.noopLocalized) · \(NoopLabReports.title(report.day))")
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.copy)
                    } else {
                        Text(headline(results: lines.count, flagged: flagged))
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(flagged > 0 ? NoopHTMLColor.warm : NoopHTMLColor.green)
                    }
                    if let note = report.info?.note, !note.isEmpty {
                        Text(note)
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .lineSpacing(3)
                            .padding(.top, 4)
                    }
                }
                if !report.pages.isEmpty { pagesStrip }
                if !lines.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                            if index > 0 { Divider().overlay(NoopHTMLColor.border) }
                            row(line)
                        }
                    }
                    .padding(.horizontal, NoopSpace.cardPadding)
                    .noopPageCard(NoopRadius.card)
                }
            }
            .padding(.horizontal, NoopSpace.gutter)
            .padding(.top, 64)
            .padding(.bottom, NoopSpace.xxl)
        }
        .overlay(alignment: .top) {
            HStack {
                Menu {
                    Button { newTitle = NoopLabReports.displayTitle(report); renaming = true } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    if !lines.isEmpty {
                        Button { editingResults = true } label: {
                            Label("Edit results", systemImage: "slider.horizontal.3")
                        }
                    }
                    Button { newDate = Self.date(report.day); changingDate = true } label: {
                        Label("Change date", systemImage: "calendar")
                    }
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("Delete report", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: NoopHeaderButton<EmptyView>.icon, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .frame(width: NoopCloseButton.side, height: NoopCloseButton.side)
                        .modifier(NoopHeaderGlass(shape: Circle()))
                        .noopHitTarget()
                }
                .accessibilityLabel("More")
                .disabled(working)
                Spacer()
                NoopCloseButton { dismiss() }
            }
            .padding(NoopSpace.m)
        }
        .alert("Rename report", isPresented: $renaming) {
            TextField("Name", text: $newTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                NoopLabReports.setTitle(newTitle, report: report)
                changed()
            }
        }
        .sheet(isPresented: $editingResults) {
            NoopLabEditResults(report: report) { changed() }
                .noopSheet()
        }
        .confirmationDialog("Delete this report?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete report", role: .destructive) { Task { await deleteReport() } }
        } message: {
            Text("Its results and pages are removed from this phone. This cannot be undone.")
        }
        .sheet(isPresented: $changingDate) {
            NavigationStack {
                DatePicker("Report date", selection: $newDate, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .tint(NoopHTMLColor.warm)
                    .padding(NoopSpace.gutter)
                    .navigationTitle("Change date")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { changingDate = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") { Task { await moveReport() } }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
            .preferredColorScheme(.dark)
            .noopSheetPane()
        }
        .fullScreenCover(item: Binding(get: { openPage.map { PageTarget(index: $0) } }, set: { openPage = $0?.index })) { target in
            NoopLabReportPages(report: report, start: target.index, changed: changed) { openPage = nil }
        }
    }

    private var lastOfEachWord: [NoopLabWordReading] {
        var seen = Set<String>()
        return Array(words.reversed().filter { seen.insert($0.key).inserted }.reversed())
    }

    private static let dayKey: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func date(_ day: String) -> Date { dayKey.date(from: day) ?? Date() }

    private func deleteReport() async {
        guard let store = await repo.storeHandle() else { return }
        working = true
        do { try await NoopLabReports.delete(report, store: store) } catch {
            working = false
            NoopToastCenter.shared.show(String(localized: "The report could not be deleted. Try again."),
                                        symbol: "exclamationmark.triangle")
            return
        }
        changed()
        await repo.refresh()
        dismiss()
    }

    private func moveReport() async {
        guard let store = await repo.storeHandle() else { return }
        working = true
        changingDate = false
        do { try await NoopLabReports.move(report, to: Self.dayKey.string(from: newDate), store: store) } catch {
            working = false
            NoopToastCenter.shared.show(String(localized: "The date could not be changed. Try again."),
                                        symbol: "exclamationmark.triangle")
            return
        }
        changed()
        await repo.refresh()
        dismiss()
    }

    private struct PageTarget: Identifiable { let index: Int; var id: Int { index } }

    private func headline(results: Int, flagged: Int) -> String {
        if results == 0 { return String(localized: "No results saved for this date") }
        if flagged == 0 { return results == 1 ? String(localized: "In range") : String(localized: "All \(results) results in range") }
        return flagged == 1 ? String(localized: "1 of \(results) results out of range")
            : String(localized: "\(flagged) of \(results) results out of range")
    }

    private var pagesStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: NoopSpace.s) {
                ForEach(Array(report.pages.enumerated()), id: \.element) { index, url in
                    Button { openPage = index } label: {
                        NoopLabPageThumb(url: url, size: CGSize(width: 72, height: 94))
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityLabel(Text("Page \(index + 1)"))
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func row(_ line: Line) -> some View {
        HStack(spacing: NoopSpace.s) {
            Circle().fill(line.status?.color ?? NoopHTMLColor.faint).frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 2) {
                Text(line.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption))
                if let range = line.range {
                    Text(line.unit.isEmpty && line.value.first?.isNumber != true ? range : String(localized: "range \(range)"))
                        .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                }
            }
            Spacer(minLength: NoopSpace.xs)
            VStack(alignment: .trailing, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(line.value)
                        .font(line.value.first?.isNumber == true ? NoopHTMLFont.outfit(NoopType.body, weight: .light) : NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                        .monospacedDigit()
                    Text(NoopLabUnit.pretty(line.unit)).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                }
                if let status = line.status {
                    Text(status.label)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                        .foregroundStyle(status.color)
                }
            }
        }
        .padding(.vertical, NoopSpace.s)
        .accessibilityElement(children: .combine)
    }
}

/// A result printed as a word: its name, the word, and the lab's expected word when it printed one.
struct NoopLabWordRow: View {
    let word: NoopLabWordReading
    let showsDate: Bool

    var body: some View {
        HStack(spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(word.name).font(NoopHTMLFont.sans(NoopType.caption))
                let detail = [word.referenceText.map { String(localized: "expected \($0)") },
                              showsDate ? NoopLabReports.title(word.day) : nil].compactMap { $0 }
                if !detail.isEmpty {
                    Text(detail.joined(separator: " · "))
                        .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                }
            }
            Spacer(minLength: NoopSpace.xs)
            Text(word.word)
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                .foregroundStyle(word.isExpected ? NoopHTMLColor.ink : NoopHTMLColor.warm)
        }
        .padding(.vertical, NoopSpace.s)
        .accessibilityElement(children: .combine)
    }
}

/// Every result of one word-result test, newest first.
struct NoopLabWordHistory: View {
    let name: String
    let readings: [NoopLabWordReading]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(name).font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).tracking(-0.6)
                    Text(readings.count == 1 ? String(localized: "1 result") : String(localized: "\(readings.count) results"))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
                VStack(spacing: 0) {
                    ForEach(Array(readings.enumerated()), id: \.element.id) { index, reading in
                        if index > 0 { Divider().overlay(NoopHTMLColor.border) }
                        HStack(spacing: NoopSpace.s) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(NoopLabReports.title(reading.day)).font(NoopHTMLFont.sans(NoopType.caption))
                                if let expected = reading.referenceText {
                                    Text(String(localized: "expected \(expected)"))
                                        .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                                }
                            }
                            Spacer(minLength: NoopSpace.xs)
                            Text(reading.word)
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                                .foregroundStyle(reading.isExpected ? NoopHTMLColor.ink : NoopHTMLColor.warm)
                        }
                        .padding(.vertical, NoopSpace.s)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.horizontal, NoopSpace.cardPadding)
                .noopPageCard(NoopRadius.card)
            }
            .padding(.horizontal, NoopSpace.gutter)
            .padding(.top, 64)
            .padding(.bottom, NoopSpace.xxl)
        }
        .overlay(alignment: .topTrailing) {
            NoopCloseButton { dismiss() }.padding(NoopSpace.m)
        }
    }
}

/// In a marker's sheet: the report its latest result came from, opening on the first page.
struct NoopLabReportLink: View {
    let report: NoopLabReports.Report
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: NoopSpace.s) {
                NoopLabPageThumb(url: report.pages.first, stacked: report.pages.count > 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text("See it on the report")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(NoopLabReports.title(report.day))
                        .font(NoopHTMLFont.sans(NoopType.eyebrow))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                Spacer(minLength: 0)
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            }
            .padding(NoopSpace.cardPadding)
            .noopPageCard(NoopRadius.card)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .fullScreenCover(isPresented: $open) {
            NoopLabReportPages(report: report, changed: {}) { open = false }
        }
    }
}

/// A report page in miniature: the paper itself, with a second sheet peeking behind when the report has more.
struct NoopLabPageThumb: View {
    /// Nil for a typed-in report, which shows the document placeholder.
    let url: URL?
    var stacked = false
    var size = CGSize(width: 40, height: 52)
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if stacked {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: size.width, height: size.height)
                    .rotationEffect(.degrees(4))
                    .offset(x: 3, y: -1)
            }
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Color.white.opacity(0.06)
                        .overlay(Image(systemName: "doc.text").font(.system(size: 15)).foregroundStyle(NoopQuietInk()))
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
        }
        .frame(width: size.width + 6, height: size.height + 4)
        .noopAnimation(.easeOut(duration: 0.2), value: image == nil)
        .task(id: url) {
            guard let path = url?.path(percentEncoded: false) else { image = nil; return }
            let thumb = await Task.detached(priority: .utility) {
                UIImage(contentsOfFile: path)?.preparingThumbnail(of: CGSize(width: 216, height: 282))
            }.value
            image = thumb
        }
        .accessibilityHidden(true)
    }
}

/// A kept report's pages, one per swipe, zoomable like the review's page viewer, under a header that says
/// which report and which page, with Share and Delete.
struct NoopLabReportPages: View {
    let report: NoopLabReports.Report
    var start = 0
    let changed: () -> Void
    let close: () -> Void
    @State private var pages: [URL] = []
    @State private var current: URL?
    @State private var confirmDelete = false

    private var index: Int { current.flatMap { pages.firstIndex(of: $0) } ?? 0 }

    var body: some View {
        ZStack(alignment: .top) {
            Color(hex: 0x050706).ignoresSafeArea()
            TabView(selection: $current) {
                ForEach(pages, id: \.self) { url in
                    NoopLabReportPage(url: url, close: close).tag(Optional(url))
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()

            header
        }
        .preferredColorScheme(.dark)
        .onAppear {
            pages = report.pages
            current = report.pages.indices.contains(start) ? report.pages[start] : report.pages.first
        }
        .confirmationDialog(pages.count == 1 ? "Delete this report's page?" : "Delete this page?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete page", role: .destructive, action: deleteCurrent)
        } message: {
            Text("The photo is removed from this phone. Your results stay in Biomarkers.")
        }
        .sensoryFeedback(.selection, trigger: current)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: NoopSpace.s) {
            NoopCloseButton(action: close)
            Spacer(minLength: 0)
            VStack(spacing: 2) {
                // The report's date is what you look for here (it read too small).
                Text(NoopLabReports.title(report.day))
                    .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text(pages.count == 1 ? String(localized: "1 page") : String(localized: "Page \(index + 1) of \(pages.count)"))
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(index)))
                    .noopAnimation(NoopMotion.swap, value: index)
            }
            Spacer(minLength: 0)
            Menu {
                if let current {
                    ShareLink(item: current, preview: SharePreview(NoopLabReports.title(report.day))) {
                        Label("Share page", systemImage: "square.and.arrow.up")
                    }
                }
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("Delete page", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: NoopHeaderButton<EmptyView>.icon, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .frame(width: NoopCloseButton.side, height: NoopCloseButton.side)
                    .modifier(NoopHeaderGlass(shape: Circle()))
                    .noopHitTarget()
            }
            .accessibilityLabel("More")
        }
        .padding(.horizontal, NoopSpace.gutter)
        .padding(.top, NoopSpace.xs)
    }

    private func deleteCurrent() {
        guard let current else { return }
        NoopLabReports.deletePage(current)
        changed()
        let i = index
        pages.removeAll { $0 == current }
        if pages.isEmpty { close(); return }
        self.current = pages[min(i, pages.count - 1)]
    }
}

/// One page, loaded when its turn comes.
private struct NoopLabReportPage: View {
    let url: URL
    let close: () -> Void
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                NoopLabImageViewer(image: image, focusRect: nil, showsClose: false, close: close)
            } else {
                Color.clear
            }
        }
        .task(id: url) {
            let path = url.path(percentEncoded: false)
            image = await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: path) }.value
        }
    }
}
