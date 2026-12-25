#if os(iOS)
import SwiftUI
import WhoopStore

/// Data › Doctor report: the last 30 or 90 days of what the wearable measured, as a plain PDF to take to an
/// appointment. The sheet answers "is there enough to show?" first (nights covered), then each measure with its
/// daily line, range and direction; measures with no readings fold into one line.
struct NoopDoctorReportSheet: View {
    let repo: Repository
    let close: () -> Void
    @Environment(ProfileStore.self) private var profile
    @State private var periodDays = 30
    @State private var report: DoctorReport?
    @State private var pdf: URL?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: NoopSpace.s) {
                    NoopTabs(options: [(String(localized: "30 days"), 30), (String(localized: "90 days"), 90)], selection: $periodDays)
                        .padding(.bottom, NoopSpace.xs)
                    if let report {
                        NoopDoctorReportCards(report: report)
                            .transition(.opacity)
                    } else {
                        NoopDoctorReportSkeleton()
                    }
                    Text("Measured by a consumer wearable, not a medical device. Show it as a starting point for a conversation, not a diagnosis.".noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                        .padding(.top, NoopSpace.xs)
                }
                .padding(NoopSpace.gutter)
                .animation(.smooth(duration: 0.35), value: report)
            }
            .noopSheetHeader {
                NoopSheetHeader(title: "Doctor report",
                                subtitle: "What your wearable measured, nothing estimated", close: close)
            }
            if let pdf, report?.isEmpty == false {
                ShareLink(item: pdf, preview: SharePreview(Text("Doctor report"))) {
                    Label("Share PDF".noopLocalized, systemImage: "square.and.arrow.up")
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Capsule().fill(NoopHTMLColor.ink))
                        .foregroundStyle(Color.black)
                }
                .padding(.horizontal, NoopSpace.gutter).padding(.vertical, NoopSpace.s)
            }
        }
        .task(id: periodDays) { await build() }
    }

    private func build() async {
        let today = Repository.localDayKey(Date())
        let workouts = await repo.workoutRows(days: periodDays + 1)
        let made = DoctorReport.make(days: repo.days, workouts: workouts, periodDays: periodDays, today: today)
        report = made
        pdf = made.isEmpty ? nil : NoopDoctorReportPDF.write(made, age: profile.age > 0 ? profile.age : nil, sex: profile.sex)
    }
}

// MARK: - Sheet cards

/// The coverage card, one card per section with measured rows, and the not-measured line; or the empty state.
struct NoopDoctorReportCards: View {
    let report: DoctorReport

    var body: some View {
        if report.isEmpty {
            empty
        } else {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                coverage
                section(String(localized: "Sleep"), "moon.fill", NoopHTMLColor.night, report.sleep)
                section(String(localized: "Heart and breathing"), "heart.fill", NoopHTMLColor.blush, report.heart)
                section(String(localized: "Activity"), "figure.walk", NoopHTMLColor.green, report.activity)
                if !report.notMeasured.isEmpty {
                    Text(String(localized: "Not measured: \(ListFormatter.localizedString(byJoining: report.notMeasured.map { $0.lowercasedFirst }))"))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .padding(.horizontal, NoopSpace.xxs)
                }
            }
        }
    }

    private var coverage: some View {
        let share = Double(report.nightsCovered) / Double(max(1, report.periodDays))
        return NoopSlotCard(tint: NoopHTMLColor.ink) {
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                Text(NoopDoctorReportDates.span(report)).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(report.nightsCovered)").font(NoopHTMLFont.outfit(NoopType.title2, weight: .light)).monospacedDigit()
                        .contentTransition(.numericText(value: Double(report.nightsCovered)))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(String(localized: "of \(report.periodDays) nights recorded"))
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule().fill(NoopHTMLColor.ink.opacity(0.85)).frame(width: max(4, g.size.width * share))
                    }
                }
                .frame(height: 4)
                Text(NoopDoctorReportDates.coverageNote(share))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func section(_ title: String, _ icon: String, _ tint: Color, _ rows: [DoctorReport.Row]) -> some View {
        let measured = rows.filter { $0.value != nil }
        if !measured.isEmpty {
            NoopSlotCard(tint: tint) {
                VStack(alignment: .leading, spacing: NoopSpace.m) {
                    Label(title, systemImage: icon).labelStyle(.titleAndIcon)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).textCase(String.noopHasCaps ? .uppercase : nil).noopCapsTracking(0.6)
                        .foregroundStyle(tint)
                    ForEach(Array(measured.enumerated()), id: \.element.label) { i, row in
                        if i > 0 { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 0.5) }
                        NoopDoctorReportRow(row: row, tint: tint)
                    }
                }
            }
        }
    }

    private var empty: some View {
        NoopSlotCard(tint: NoopHTMLColor.night) {
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                Image(systemName: "waveform.path.ecg").font(.system(size: 26, weight: .light)).foregroundStyle(NoopHTMLColor.night)
                    .padding(.bottom, NoopSpace.xxs)
                Text("Nothing measured yet".noopLocalized).font(NoopHTMLFont.sans(NoopType.body, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text("Wear your device through the night. The report fills in as nights and days are recorded, and the PDF is ready once there is something to show.".noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            }
        }
    }
}

/// The coverage card and a section's rows as shapes while the report is read.
struct NoopDoctorReportSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSkeletonBlock(height: 118, radius: 24)
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                NoopSkeletonBlock(width: 80, height: 12)
                ForEach(0..<3, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: NoopSpace.xs) {
                        HStack { NoopSkeletonBlock(width: 120, height: 14); Spacer(); NoopSkeletonBlock(width: 60, height: 18) }
                        NoopSkeletonBlock(height: 30)
                        NoopSkeletonBlock(height: 6, radius: 3)
                    }
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(NoopHTMLColor.ink.opacity(0.03)))
        }
        .noopSkeleton()
    }
}

/// One measure: label and average, then its daily line beside a range bar with the average marked, then the
/// direction and how many days it rests on.
struct NoopDoctorReportRow: View {
    let row: DoctorReport.Row
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.label).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                Spacer(minLength: NoopSpace.xs)
                // The figure carries the weight; its unit sits smaller beside it.
                let parts = (row.value ?? "").split(separator: " ", maxSplits: 1).map(String.init)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(parts.first ?? "").font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    if parts.count > 1 {
                        Text(parts[1]).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    }
                }
                .monospacedDigit()
            }
            if row.points.count >= 2 {
                NoopSparkline(values: row.points, color: tint).frame(height: 30)
                NoopDoctorRangeBar(values: row.points, tint: tint).frame(height: 6)
            }
            HStack(spacing: NoopSpace.xs) {
                if let range = row.range { Text(String(localized: "Range \(range)")) }
                if let change = row.change {
                    HStack(spacing: 3) {
                        Image(systemName: row.direction > 0 ? "arrow.up.right" : row.direction < 0 ? "arrow.down.right" : "arrow.right")
                            .font(.system(size: 10, weight: .semibold))
                        Text(change)
                    }
                }
                Spacer(minLength: 0)
                Text(String(localized: "\(row.days) days"))
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow)).monospacedDigit().foregroundStyle(NoopHTMLColor.copy)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Lowest to highest reading as a track, the average as a dot on it.
struct NoopDoctorRangeBar: View {
    let values: [Double]
    let tint: Color
    var track: Color = Color.white.opacity(0.08)
    var dot: Color = NoopHTMLColor.ink

    var body: some View {
        GeometryReader { g in
            let lo = values.min() ?? 0, hi = values.max() ?? 1
            let mean = values.reduce(0, +) / Double(max(1, values.count))
            let x = hi > lo ? g.size.width * (mean - lo) / (hi - lo) : g.size.width / 2
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(LinearGradient(colors: [tint.opacity(0.25), tint.opacity(0.7)], startPoint: .leading, endPoint: .trailing))
                Circle().fill(dot).frame(width: g.size.height + 4, height: g.size.height + 4)
                    .position(x: min(max(x, 4), g.size.width - 4), y: g.size.height / 2)
            }
        }
        .accessibilityHidden(true)
    }
}

enum NoopDoctorReportDates {
    /// "7 Nov – 6 Dec 2026 · 30 days"
    static func span(_ report: DoctorReport) -> String {
        let key = DateFormatter()
        key.calendar = Calendar(identifier: .gregorian)
        key.locale = Locale(identifier: "en_US_POSIX")
        key.dateFormat = "yyyy-MM-dd"
        guard let a = key.date(from: report.from), let b = key.date(from: report.to) else { return "\(report.from) – \(report.to)" }
        let range = DateIntervalFormatter()
        range.dateTemplate = "dMMMyyyy"
        return String(localized: "\(range.string(from: a, to: b)) · \(report.periodDays) days")
    }

    static func coverageNote(_ share: Double) -> String {
        if share >= 0.8 { return String(localized: "Enough nights for the averages to describe your usual.") }
        if share >= 0.4 { return String(localized: "Some nights missing: the averages lean on the nights recorded.") }
        return String(localized: "Few nights recorded: read the averages as a rough picture.")
    }
}

private extension String {
    var lowercasedFirst: String {
        // Keep acronyms ("REM sleep") as they are, and German nouns capitalised.
        guard let f = first, dropFirst().first?.isLowercase == true,
              AppLanguage.activeLocale.language.languageCode != .german else { return self }
        return f.lowercased() + dropFirst()
    }
}

// MARK: - PDF

/// The daily readings as a thin line, scaled to the row; ink only, so it prints cleanly.
struct NoopDoctorPrintLine: Shape {
    let values: [Double]
    func path(in rect: CGRect) -> Path {
        var p = Path()
        guard values.count >= 2, let lo = values.min(), let hi = values.max() else { return p }
        let span = max(hi - lo, 0.0001)
        for (i, v) in values.enumerated() {
            let pt = CGPoint(x: rect.minX + rect.width * CGFloat(i) / CGFloat(values.count - 1),
                             y: rect.maxY - rect.height * CGFloat((v - lo) / span))
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        return p
    }
}

/// Writes the report as a one-page A4 PDF in the temporary folder, laid out like a lab report: a header band,
/// one table (measure, average, range, daily line, direction, days), the unmeasured list and the note.
enum NoopDoctorReportPDF {
    @MainActor
    static func write(_ report: DoctorReport, age: Int?, sex: String?) -> URL? {
        let page = CGSize(width: 595, height: 842)
        let content = NoopDoctorReportPage(report: report, age: age, sex: sex)
            .frame(width: page.width, height: page.height, alignment: .topLeading)
            .background(Color.white)
            .environment(\.colorScheme, .light)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Health summary \(report.to).pdf")
        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(page)
        var ok = false
        renderer.render { _, draw in
            var box = CGRect(origin: .zero, size: page)
            guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
            ctx.beginPDFPage(nil)
            draw(ctx)
            ctx.endPDFPage()
            ctx.closePDF()
            ok = true
        }
        return ok ? url : nil
    }
}

/// The printed page. Black on white, one weight of rule, tabular figures.
struct NoopDoctorReportPage: View {
    let report: DoctorReport
    let age: Int?
    let sex: String?

    private let ink = Color.black
    private let soft = Color(white: 0.38)
    private let rule = Color(white: 0.82)
    private let cols: [CGFloat] = [138, 112, 62, 82, 78]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Health summary").font(.system(size: 24, weight: .bold)).foregroundStyle(ink)
                    Text(NoopDoctorReportDates.span(report)).font(.system(size: 11)).foregroundStyle(soft)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    let who = [age.map { String(localized: "Age \($0)") }, sex.flatMap { $0.isEmpty ? nil : $0.capitalized }].compactMap { $0 }
                    if !who.isEmpty { Text(who.joined(separator: " · ")).font(.system(size: 11, weight: .medium)).foregroundStyle(ink) }
                    Text(String(localized: "Sleep recorded \(report.nightsCovered) of \(report.periodDays) nights"))
                        .font(.system(size: 11)).foregroundStyle(soft)
                }
            }
            .padding(.bottom, 14)
            Rectangle().fill(ink).frame(height: 1.5)

            header.padding(.top, 14).padding(.bottom, 6)
            Rectangle().fill(rule).frame(height: 0.5)
            section(String(localized: "Sleep"), report.sleep)
            section(String(localized: "Heart and breathing"), report.heart)
            section(String(localized: "Activity"), report.activity)

            if !report.notMeasured.isEmpty {
                Text(String(localized: "Not measured in this period: \(ListFormatter.localizedString(byJoining: report.notMeasured))."))
                    .font(.system(size: 9.5)).foregroundStyle(soft).padding(.top, 14)
            }
            Spacer(minLength: 0)
            Rectangle().fill(rule).frame(height: 0.5).padding(.bottom, 8)
            Text("Measured by a consumer wearable, not a medical device. Average is the mean of the days with a reading; range is the lowest and highest day; direction compares the first half of the period with the second. Made on the phone by Aura.")
                .font(.system(size: 8.5)).foregroundStyle(soft).fixedSize(horizontal: false, vertical: true)
        }
        .padding(44)
    }

    private var header: some View {
        let titles = [String(localized: "Measure"), String(localized: "Average"), String(localized: "Range"),
                      String(localized: "Daily"), String(localized: "Direction")]
        return HStack(spacing: 0) {
            ForEach(Array(titles.enumerated()), id: \.offset) { i, t in
                Text(t.noopCaps).frame(width: cols[i], alignment: .leading)
            }
            Text(String(localized: "Days").noopCaps).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 8, weight: .semibold)).tracking(0.5).foregroundStyle(soft)
    }

    @ViewBuilder
    private func section(_ title: String, _ rows: [DoctorReport.Row]) -> some View {
        let measured = rows.filter { $0.value != nil }
        if !measured.isEmpty {
            Text(title).font(.system(size: 11, weight: .bold)).foregroundStyle(ink).padding(.top, 14).padding(.bottom, 4)
            ForEach(measured, id: \.label) { row in
                HStack(spacing: 0) {
                    Text(row.label).font(.system(size: 10)).foregroundStyle(ink).frame(width: cols[0], alignment: .leading)
                    Text(row.value ?? "").font(.system(size: 10, weight: .semibold)).frame(width: cols[1], alignment: .leading)
                    Text(row.range ?? "–").font(.system(size: 10)).foregroundStyle(soft).frame(width: cols[2], alignment: .leading)
                    Group {
                        if row.points.count >= 2 {
                            NoopDoctorPrintLine(values: row.points).stroke(ink, style: StrokeStyle(lineWidth: 1, lineJoin: .round)).frame(width: cols[3] - 16, height: 14)
                        } else { Text("–").font(.system(size: 10)).foregroundStyle(soft) }
                    }
                    .frame(width: cols[3], alignment: .leading)
                    Text(row.change.map { "\(row.direction > 0 ? "↑" : row.direction < 0 ? "↓" : "→") \($0)" } ?? "–")
                        .font(.system(size: 9.5)).foregroundStyle(soft).frame(width: cols[4], alignment: .leading)
                    Text("\(row.days)").font(.system(size: 10)).foregroundStyle(soft).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .monospacedDigit()
                .padding(.vertical, 6)
                .overlay(alignment: .bottom) { Rectangle().fill(rule).frame(height: 0.5) }
            }
        }
    }
}
#endif
