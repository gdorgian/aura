#if os(iOS)
import SwiftUI
import WhoopStore

/// A time worth keeping, as You shows it and as it is shared: the last finished month's sleep, or the year's worn days.
struct NoopRecap: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case month, year }

    let kind: Kind
    /// The month's first day, or the year's.
    let start: Date
    /// A month: minutes asleep each night, nil for a night not measured. A year: 1 for a day worn, nil for one that was
    /// not, up to today.
    let days: [Double?]

    var id: String { kind.rawValue }
    var measured: [Double] { days.compactMap { $0 } }

    /// The painting it is drawn over.
    var scene: String { kind == .month ? "frost" : "ridge" }
    var name: String { start.formatted(kind == .month ? .dateTime.month(.wide).locale(AppLanguage.activeLocale) : .dateTime.year().locale(AppLanguage.activeLocale)) }
    var title: String { start.formatted(kind == .month ? .dateTime.month(.wide).year().locale(AppLanguage.activeLocale) : .dateTime.year().locale(AppLanguage.activeLocale)) }
    var value: String {
        switch kind {
        case .month: NoopDurationText.short(minutes: Int((measured.reduce(0, +) / Double(max(1, measured.count))).rounded()), padMinutes: true)
        case .year: measured.count == 1 ? String(localized: "1 day") : String(localized: "\(measured.count) days")
        }
    }
    var label: String { kind == .month ? String(localized: "Average sleep") : String(localized: "Band worn") }

    /// The month that has finished; nil when no night of it was measured.
    static func month(_ metrics: [DailyMetric], now: Date, calendar: Calendar = .current) -> NoopRecap? {
        guard let this = calendar.dateInterval(of: .month, for: now)?.start,
              let start = calendar.date(byAdding: .month, value: -1, to: this),
              let count = calendar.range(of: .day, in: .month, for: start)?.count else { return nil }
        let c = calendar.dateComponents([.year, .month], from: start)
        let prefix = String(format: "%04d-%02d-", c.year ?? 0, c.month ?? 0)
        var days = [Double?](repeating: nil, count: count)
        for metric in metrics where metric.day.hasPrefix(prefix) {
            guard let day = Int(metric.day.suffix(2)), (1...count).contains(day), let asleep = metric.totalSleepMin, asleep > 0 else { continue }
            days[day - 1] = asleep
        }
        return days.contains { $0 != nil } ? NoopRecap(kind: .month, start: start, days: days) : nil
    }

    /// This year's worn days (kept as 20261224), only from 20 December to the year's end.
    static func year(worn: Set<Int>, now: Date, calendar: Calendar = .current) -> NoopRecap? {
        let c = calendar.dateComponents([.year, .month, .day], from: now)
        guard c.month == 12, (c.day ?? 0) >= 20, let year = c.year, let start = calendar.dateInterval(of: .year, for: now)?.start,
              let count = calendar.dateComponents([.day], from: start, to: now).day else { return nil }
        let days = (0...count).map { offset -> Double? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let d = calendar.dateComponents([.month, .day], from: date)
            return worn.contains(year * 10_000 + (d.month ?? 0) * 100 + (d.day ?? 0)) ? 1 : nil
        }
        return days.contains { $0 != nil } ? NoopRecap(kind: .year, start: start, days: days) : nil
    }
}

/// What the share card draws. The picture is decoded before the sheet opens: a card is exported in one pass and cannot
/// wait for it.
struct AuraShareRecap {
    let recap: NoopRecap
    let picture: UIImage?
}

// MARK: - The card

struct NoopYouMomentsCard: View {
    @Environment(Repository.self) private var repo
    @State private var moments: [NoopRecap] = []
    @State private var pictures: [String: UIImage] = [:]
    @State private var loaded = false
    @State private var shared: AuraShareRecap?
    @State private var sharing = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Text("Moments").font(NoopHTMLFont.outfit(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                .frame(minHeight: 44).accessibilityAddTraits(.isHeader)
            if moments.isEmpty, loaded {
                Text("Share a recap at the end of the month").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, NoopSpace.xs)
            }
            if !moments.isEmpty {
                HStack(spacing: NoopSpace.s) {
                    ForEach(moments) { recap in
                        NoopMomentTile(recap: recap, picture: pictures[recap.id]) { share(recap) }
                    }
                }
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding).padding(.top, NoopSpace.xs).padding(.bottom, NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
        // Worn days are counted a little after the refresh that brought them.
        .noopFrontTask(id: "\(repo.refreshSeq)-\(NoopProgressStore.shared.wornDays.count)-\(Repository.localDayKey(Date()))") { await load() }
        .auraShareSheet(isPresented: $sharing) {
            var subject = AuraShareSubject(origin: .recap, recap: shared)
            subject.moment = shared?.recap.title
            return subject
        }
    }

    private func load() async {
        let now = Date()
        let read = [NoopRecap.month(repo.days, now: now), NoopRecap.year(worn: NoopProgressStore.shared.wornDays, now: now)].compactMap { $0 }
        if moments != read { moments = read }
        loaded = true
        for recap in read where pictures[recap.id] == nil {
            let scene = recap.scene
            pictures[recap.id] = await Task.detached(priority: .userInitiated) { AuraMedalArt.scene(scene, pixels: 1_100) }.value
        }
    }

    private func share(_ recap: NoopRecap) {
        guard !sharing else { return }
        Task {
            let scene = recap.scene
            shared = AuraShareRecap(recap: recap, picture: await Task.detached(priority: .userInitiated) { AuraMedalArt.scene(scene, pixels: 1_900) }.value)
            sharing = true
        }
    }
}

private struct NoopMomentTile: View {
    let recap: NoopRecap
    let picture: UIImage?
    let share: () -> Void

    var body: some View {
        Button(action: share) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top) {
                    Text(verbatim: recap.name).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).padding(.top, NoopSpace.xxs)
                    Spacer(minLength: NoopSpace.xxs)
                    Image(systemName: "square.and.arrow.up").font(.system(size: 13, weight: .medium))
                        .frame(width: 32, height: 32)
                        .background(Color.black.opacity(0.32), in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5))
                }
                Spacer(minLength: NoopSpace.s)
                Text(verbatim: recap.value).font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).monospacedDigit()
                Text(verbatim: recap.label).font(NoopHTMLFont.sans(NoopType.caption))
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(.white)
            .padding(NoopSpace.s)
            .frame(maxWidth: .infinity, minHeight: 162, alignment: .leading)
            .background {
                ZStack {
                    Color(hex: recap.kind == .month ? 0x0B0F1C : 0x1B1218)
                    if let picture {
                        Image(uiImage: picture).resizable().scaledToFill().transition(.opacity)
                    }
                    LinearGradient(stops: [.init(color: .black.opacity(0.36), location: 0), .init(color: .clear, location: 0.36),
                                           .init(color: .clear, location: 0.46), .init(color: .black.opacity(0.62), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .noopAnimation(NoopMotion.fade, value: picture != nil)
            }
            .clipShape(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(recap.name), \(recap.value), \(recap.label)"))
        .accessibilityHint("Share")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - The shared card

/// The month or the year as it is shared, over its own painting whatever backdrop was used last.
struct NoopRecapPicture: View {
    let shared: AuraShareRecap
    let size: CGSize

    private var recap: NoopRecap { shared.recap }
    private var isMonth: Bool { recap.kind == .month }
    private var side: CGFloat { AuraShareCanvas.margin }
    private var quiet: Color { Color(hex: isMonth ? 0xD6DBE0 : 0xDDCDC4) }
    /// A post is a third shorter than a story: the words sit higher and the graph keeps its place above the mark.
    private var isPost: Bool { size.height < 600 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(hex: isMonth ? 0x0B0F1C : 0x1B1218)
            painting
            shade
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: recap.title).font(NoopHTMLFont.outfit(19)).foregroundStyle(Color(hex: isMonth ? 0xDFE4ED : 0xFFEBDB))
                score.shadow(color: Color(hex: 0x12101C).opacity(0.25), radius: 11, y: 2).padding(.top, isPost ? 2 : NoopSpace.s)
                Text(verbatim: recap.label).font(NoopHTMLFont.outfit(20.5)).foregroundStyle(Color(hex: 0xF7F5F2))
                Spacer(minLength: 0)
                graph.fixedSize(horizontal: false, vertical: true)
                    // Its foot stays above the Aura mark.
                    .padding(.bottom, 84)
            }
            .lineLimit(1).minimumScaleFactor(0.5)
            .foregroundStyle(.white)
            .padding(.top, isPost ? NoopSpace.l : 46).padding(.horizontal, side)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    @ViewBuilder private var painting: some View {
        if let picture = shared.picture {
            let height = size.height * (isMonth ? 0.66 : 0.61), top = size.height * (isMonth ? 0.09 : isPost ? 0.27 : 0.17)
            let width = max(size.width, height * picture.size.width / max(1, picture.size.height))
            Image(uiImage: picture).resizable().frame(width: width, height: width * picture.size.height / max(1, picture.size.width))
                .offset(x: -(width - size.width) * (isMonth ? 0.77 : 0.24))
                .frame(width: size.width, height: height, alignment: .leading)
                .clipped()
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.20),
                                             .init(color: .black, location: 0.73), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                .offset(y: top)
        }
    }

    private var shade: some View {
        ZStack {
            LinearGradient(stops: isMonth
                ? [.init(color: Color(hex: 0x0E1326).opacity(0.94), location: 0), .init(color: Color(hex: 0x0E1827).opacity(0.32), location: 0.26),
                   .init(color: .clear, location: 0.42), .init(color: Color(hex: 0x060814).opacity(0.25), location: 0.55),
                   .init(color: Color(hex: 0x090F1D), location: 0.75), .init(color: Color(hex: 0x060B15), location: 1)]
                : [.init(color: Color(hex: 0x251722).opacity(0.98), location: 0), .init(color: Color(hex: 0x341524).opacity(0.44), location: 0.26),
                   .init(color: .clear, location: 0.42), .init(color: Color(hex: 0x230C19).opacity(0.27), location: 0.56),
                   .init(color: Color(hex: 0x1D1118), location: 0.75), .init(color: Color(hex: 0x100E11), location: 1)],
                startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [isMonth ? Color(hex: 0x238B94).opacity(0.27) : Color(hex: 0xBD6841).opacity(0.14), .clear],
                           center: UnitPoint(x: 0.1, y: isMonth ? -0.08 : 0.01), startRadius: 0, endRadius: 280)
        }
    }

    /// The figure: digits large, their units at half the size.
    private var score: some View {
        recap.value.reduce(Text(verbatim: "")) { text, character in
            text + (character.isNumber
                ? Text(verbatim: String(character)).font(NoopHTMLFont.outfit(76, weight: .medium)).tracking(-3)
                : Text(verbatim: String(character)).font(NoopHTMLFont.outfit(38, weight: .regular)).foregroundStyle(Color.white.opacity(0.85)))
        }
    }

    private var graph: some View {
        let through = Calendar.current.date(byAdding: .day, value: recap.days.count - 1, to: recap.start) ?? recap.start
        let day = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(AppLanguage.activeLocale)
        let nights = recap.measured.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(isMonth ? "Sleep by night" : "Days worn").font(NoopHTMLFont.outfit(16.5, weight: .medium))
                Spacer(minLength: NoopSpace.xs)
                Text(verbatim: isMonth ? (nights == 1 ? String(localized: "1 night") : String(localized: "\(nights) nights"))
                     : String(localized: "moments.through \(through.formatted(day))"))
                    .font(NoopHTMLFont.outfit(13.6)).foregroundStyle(quiet)
            }
            Group { if isMonth { nightBars } else { dayMarks } }
                .frame(width: size.width - side * 2, height: 82).padding(.top, NoopSpace.s).padding(.bottom, NoopSpace.xxs)
            Group {
                if isMonth {
                    ZStack {
                        Text(verbatim: recap.start.formatted(day)).frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: "15")
                        Text(verbatim: "\(recap.days.count)").frame(maxWidth: .infinity, alignment: .trailing)
                    }
                } else {
                    HStack(spacing: 0) {
                        ForEach(Array(Self.monthLetters.enumerated()), id: \.offset) { _, letter in
                            Text(verbatim: letter).frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .font(NoopHTMLFont.outfit(12)).foregroundStyle(isMonth ? Color(hex: 0xC1C7D5) : quiet)
        }
    }

    private static var monthLetters: [String] {
        var calendar = Calendar.current
        calendar.locale = AppLanguage.activeLocale
        return calendar.veryShortStandaloneMonthSymbols
    }

    private var nightBars: some View {
        let days = recap.days, longest = max(1, recap.measured.max() ?? 1)
        return Canvas { context, area in
            let step = area.width / CGFloat(max(1, days.count)), width = step * 0.6
            for (i, minutes) in days.enumerated() {
                let height = minutes.map { max(6, 69 * $0 / longest) } ?? 4
                let bar = Path(roundedRect: CGRect(x: step * CGFloat(i) + (step - width) / 2, y: 75 - height, width: width, height: height), cornerRadius: width / 2)
                context.fill(bar, with: minutes == nil ? .color(.white.opacity(0.28))
                    : .linearGradient(Gradient(colors: [Color(hex: 0xBDF7F3), Color(hex: 0x6989E7).opacity(0.7)]),
                                      startPoint: CGPoint(x: 0, y: 75 - height), endPoint: CGPoint(x: 0, y: 75)))
            }
        }
    }

    /// A block of four days across for every month, so a year fits the card.
    private var dayMarks: some View {
        let days = recap.days, start = recap.start
        return Canvas { context, area in
            let calendar = Calendar.current, step = area.width / 12
            for (i, worn) in days.enumerated() {
                guard let date = calendar.date(byAdding: .day, value: i, to: start) else { continue }
                let c = calendar.dateComponents([.month, .day], from: date), month = CGFloat((c.month ?? 1) - 1), day = (c.day ?? 1) - 1
                let mark = Path(roundedRect: CGRect(x: 2 + month * step + CGFloat(day % 4) * 5.35, y: 7 + CGFloat(day / 4) * 9.1, width: 4.25, height: 6.8), cornerRadius: 2.12)
                context.fill(mark, with: worn == nil ? .color(.white.opacity(0.13))
                    : .linearGradient(Gradient(colors: [Color(hex: 0xFFE2AA), Color(hex: 0xEE956D)]), startPoint: CGPoint(x: 0, y: 7), endPoint: CGPoint(x: 0, y: 78)))
            }
        }
    }
}
#endif
