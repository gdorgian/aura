#if os(iOS)
import Biscuit
import StrandFitness
import SwiftUI

// MARK: - The canvas
//
// Every card is drawn on a 360 pt wide canvas — 360 × 640 for a story, 360 × 450 for a post — and
// exported at 3×, so 1080 px wide like any phone screenshot. Type is pinned to the default size so a
// card exported with large Dynamic Type looks the same as everyone else's; the sheet around it still
// follows the wearer's setting.

private struct NoopDrawFinishedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Draw-in animations show their last frame at once. Set by the share card, which is a still image;
    /// the app's own screens leave it off.
    var noopDrawFinished: Bool {
        get { self[NoopDrawFinishedKey.self] }
        set { self[NoopDrawFinishedKey.self] = newValue }
    }
}

private struct NoopReturningKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// A page gone back to (5 Nov 2026): its draw-ins and count-ups show their last frame, as the page was
    /// left, while live motion keeps running. Before, every back replayed them, which read as a blink.
    var noopReturning: Bool {
        get { self[NoopReturningKey.self] }
        set { self[NoopReturningKey.self] = newValue }
    }

    /// The copy of the page underneath a back slide. It plays a returning page's draw-ins; the page that
    /// takes over when the slide lands does not play them again.
    var noopStandIn: Bool {
        get { self[NoopStandInKey.self] }
        set { self[NoopStandInKey.self] = newValue }
    }
}

private struct NoopStandInKey: EnvironmentKey { static let defaultValue = false }

private struct NoopTabRootPageKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// This page is a tab's own page, at the bottom of that tab's stack: it draws no back chevron. A tab's
    /// page keeps the app's navigation while another page is in front, so `NoopNavigation.isTabRoot` is not
    /// its own answer then.
    var noopTabRootPage: Bool {
        get { self[NoopTabRootPageKey.self] }
        set { self[NoopTabRootPageKey.self] = newValue }
    }
}

private struct NoopVisitsKey: EnvironmentKey { static let defaultValue = 0 }

extension EnvironmentValues {
    /// Counts the times a page kept alive beneath a pushed page came back into view (13 Nov 2026). The shell
    /// no longer rebuilds a page you go back to, so a page that loads its own figures adds this to its
    /// `.task(id:)` to read them again, as `onAppear` did when every back built it anew.
    var noopVisits: Int {
        get { self[NoopVisitsKey.self] }
        set { self[NoopVisitsKey.self] = newValue }
    }
}

extension EnvironmentValues {
    /// A page opened as a sheet (Sleep debt, Rhythm, the alarm): it shows the close header, not its back header.
    var noopPageInSheet: Bool {
        get { self[NoopPageInSheetKey.self] }
        set { self[NoopPageInSheetKey.self] = newValue }
    }
}

private struct NoopPageInSheetKey: EnvironmentKey { static let defaultValue = false }

enum AuraShareCanvas {
    static let width: CGFloat = 360
    static func size(_ f: AuraShareFormat) -> CGSize {
        CGSize(width: width, height: width * f.size.height / f.size.width)
    }
    /// The card's own margin: what keeps a sticker clear of a story's top and bottom chrome too.
    static let margin: CGFloat = NoopSpace.xxl
}

/// The palette a card draws with on its backdrop.
struct AuraShareInk {
    let primary: Color
    let secondary: Color
    let track: Color

    static func on(_ b: AuraShareBackdrop) -> AuraShareInk {
        b.isLight
            ? AuraShareInk(primary: NoopHTMLColor.canvas, secondary: NoopHTMLColor.canvas.opacity(0.58),
                           track: NoopHTMLColor.canvas.opacity(0.1))
            : AuraShareInk(primary: NoopHTMLColor.ink, secondary: NoopHTMLColor.copy, track: Color.white.opacity(0.12))
    }
}

/// One finished card: backdrop, layout and the Aura mark. The same view is the preview and the export.
struct AuraShareCardView: View {
    let template: AuraShareTemplate
    let subject: AuraShareSubject
    let backdrop: AuraShareBackdrop
    var format: AuraShareFormat = .story
    var photo: UIImage? = nil
    var showMark = true
    /// The overlay's placement over a photo, set by dragging and pinching in the editor.
    var overlayOffset: CGSize = .zero
    var overlayScale: CGFloat = 1
    /// The strap's pulse when the photo was placed, drawn as a chip at the top of a photo card.
    var liveBPM: Int? = nil
    /// Which of Today's ring designs the rings card draws.
    var ringStyle: NoopRingStyle = .gyro

    private var ink: AuraShareInk { .on(backdrop) }
    private var tint: Color { AuraShareCardView.tint(template, subject) }

    var body: some View {
        let size = AuraShareCanvas.size(format)
        ZStack {
            if template == .recap, let recap = subject.recap {
                NoopRecapPicture(shared: recap, size: size)
            } else {
                AuraShareBackground(backdrop: backdrop, tint: tint, photo: photo)
            }
            AuraShareLayout(template: template, subject: subject, ink: ink, sticker: backdrop == .clear || backdrop == .photo,
                            ringStyle: ringStyle)
                .environment(\.auraShareRouteOnMap, backdrop == .map)
                // Over a photo (ours or the one a Story puts behind a clear sticker) small labels need lift.
                .shadow(color: .black.opacity(backdrop == .clear || backdrop == .photo ? 0.45 : 0), radius: 6, y: 1)
                .scaleEffect(overlayScale)
                .offset(overlayOffset)
            if let liveBPM {
                VStack {
                    HStack(spacing: 6) {
                        Image(systemName: "heart.fill").foregroundStyle(NoopHTMLColor.red)
                        Text("\(liveBPM)").monospacedDigit()
                        Text("BPM").font(NoopHTMLFont.sans(NoopType.eyebrow - 1, weight: .semibold)).noopCapsTracking(1)
                            .foregroundStyle(ink.secondary)
                    }
                    .font(NoopHTMLFont.outfit(NoopType.body, weight: .medium))
                    .foregroundStyle(ink.primary)
                    .padding(.horizontal, NoopSpace.s).frame(height: 32)
                    .background(Color.black.opacity(0.38), in: Capsule())
                    Spacer()
                }
                .padding(.top, AuraShareCanvas.margin + NoopSpace.l)
            }
            if showMark {
                VStack {
                    Spacer()
                    AuraShareMark(ink: ink)
                }
                .padding(.bottom, AuraShareCanvas.margin)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .environment(\.dynamicTypeSize, .large)
        // Every drawing at its finished frame: the rings' draw-in would otherwise be caught mid-way
        // (or not started) in the exported image.
        .environment(\.noopDrawFinished, true)
        .allowsHitTesting(false)
        .environment(\.colorScheme, backdrop.isLight ? .light : .dark)
    }

    /// The colour a card glows in: the session's own, else the metric it leads with, in the app's colours.
    static func tint(_ t: AuraShareTemplate, _ s: AuraShareSubject) -> Color {
        switch t {
        case .session, .route, .stack: s.session?.tint ?? AuraShareMetric.recovery.tint(s.day)
        case .sleepStrip: AuraShareMetric.sleep.tint(s.day)
        case .streak: NoopHTMLColor.warm
        case .hero: AuraShareRanking.heroMetric(s).tint(s.day)
        case .ringsRow, .ringsLine, .note: AuraShareMetric.recovery.tint(s.day)
        case .heart: NoopHTMLColor.red
        case .week: NoopHTMLColor.blue
        case .food: NoopHTMLColor.green
        case .trophy: s.trophy.map { NoopTrophyLook.enamel($0.progress.trophy) } ?? NoopHTMLColor.gold
        case .record: NoopHTMLColor.gold
        case .chip: s.chip?.tint ?? NoopHTMLColor.gold
        case .recap: s.recap?.recap.kind == .year ? NoopHTMLColor.warm : NoopHTMLColor.blue
        }
    }
}

/// The small "Aura" signature with the app's mark, at the foot of every card.
struct AuraShareMark: View {
    let ink: AuraShareInk

    var body: some View {
        HStack(spacing: 6) {
            NoopAppIconArtwork(choice: .current)
                .frame(width: 16, height: 16)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text("Aura")
                .font(NoopHTMLFont.outfit(NoopType.footnote, weight: .medium))
                .noopCapsTracking(0.6)
                .foregroundStyle(ink.primary.opacity(0.86))
        }
        .accessibilityElement(children: .combine)
    }
}

struct AuraShareBackground: View {
    let backdrop: AuraShareBackdrop
    let tint: Color
    var photo: UIImage?

    var body: some View {
        switch backdrop {
        case .clear:
            Color.clear
        case .aura:
            ZStack {
                NoopHTMLColor.canvas
                RadialGradient(colors: [tint.opacity(0.22), .clear], center: .init(x: 0.2, y: 0.1),
                               startRadius: 4, endRadius: 360)
            }
        case .glow:
            ZStack {
                NoopHTMLColor.canvas
                RadialGradient(colors: [tint.opacity(0.75), tint.opacity(0.18), .clear], center: .init(x: 0.5, y: 0.42),
                               startRadius: 10, endRadius: 330)
                LinearGradient(colors: [.clear, NoopHTMLColor.canvas.opacity(0.7)], startPoint: .center, endPoint: .bottom)
            }
        case .light:
            Color(hex: 0xF4F6F5)
        case .photo, .map:
            ZStack {
                NoopHTMLColor.canvas
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFill()
                }
                // A shade at both ends so the card's numbers and the mark read on any photo.
                LinearGradient(stops: [.init(color: .black.opacity(0.42), location: 0),
                                       .init(color: .clear, location: 0.32),
                                       .init(color: .clear, location: 0.62),
                                       .init(color: .black.opacity(0.5), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
    }
}

// MARK: - Layouts

struct AuraShareLayout: View {
    let template: AuraShareTemplate
    let subject: AuraShareSubject
    let ink: AuraShareInk
    /// Over a photo or a story: the card carries its own soft shadow so it reads on anything.
    let sticker: Bool
    var ringStyle: NoopRingStyle = .gyro
    /// The backdrop draws the route on a map, so the layout keeps the route's room but leaves it empty.
    @Environment(\.auraShareRouteOnMap) private var routeOnMap

    var body: some View {
        Group {
            switch template {
            case .ringsRow: ringsRow
            case .ringsLine: ringsLine
            case .hero: hero
            case .session: session
            case .route: route
            case .stack: stack
            case .sleepStrip: sleepStrip
            case .streak: streak
            case .note: note
            case .heart: heart
            case .week: week
            case .food: food
            case .trophy: trophy
            case .chip: chip
            case .record: record
            // The whole card is its picture (`NoopRecapPicture`).
            case .recap: EmptyView()
            }
        }
        .shadow(color: sticker ? .black.opacity(0.35) : .clear, radius: 10, y: 2)
    }

    private var day: AuraShareDay? { subject.day }
    private var rings: NoopRingValues { day?.rings ?? NoopRingValues() }

    // Today's own rings, in the design the wearer picked, drawn exactly as on Today.
    private var ringsRow: some View {
        NoopTodayRings(values: rings, style: ringStyle)
            .frame(width: AuraShareCanvas.width - NoopSpace.l * 2)
            // Its natural height: some designs (Donuts) stretch their panel to whatever height they are offered.
            .fixedSize(horizontal: false, vertical: true)
    }

    // The three numbers on one line, for the edge of a photo.
    private var ringsLine: some View {
        HStack(spacing: NoopSpace.m) {
            lineItem(rings.recovery.map { "\(Int($0.rounded()))%" }, "Recovery", AuraShareMetric.recovery.tint(day))
            lineItem(rings.strain.map(noopStrainText), "Strain", AuraShareMetric.strain.tint(day))
            lineItem(rings.sleepMinutes.map(AuraShareText.duration), "Sleep", AuraShareMetric.sleep.tint(day))
        }
        .padding(.horizontal, NoopSpace.l).padding(.vertical, NoopSpace.s)
        // A solid scrim, not a material: ImageRenderer cannot draw blur, and the export must match the preview.
        .background(sticker ? Color.black.opacity(0.38) : ink.track.opacity(0.6), in: Capsule())
    }

    private func lineItem(_ value: String?, _ label: String, _ tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value ?? "—")
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).monospacedDigit()
                .foregroundStyle(value == nil ? ink.secondary : ink.primary)
            HStack(spacing: 4) {
                Circle().fill(tint).frame(width: 5, height: 5)
                Text(label.noopLocalized.noopCaps).font(NoopHTMLFont.sans(NoopType.eyebrow - 2, weight: .semibold)).noopCapsTracking(1)
                    .foregroundStyle(ink.secondary)
            }
        }
    }

    // One metric, very large.
    private var hero: some View {
        let m = AuraShareRanking.heroMetric(subject)
        let tint = m.tint(day)
        let (value, unit, fill): (String?, String?, Double) = {
            switch m {
            case .recovery: (rings.recovery.map { "\(Int($0.rounded()))" }, "%", rings.recoveryFill)
            case .strain: (rings.strain.map(noopStrainText), nil, rings.strainFill)
            case .sleep: (rings.sleepMinutes.map(AuraShareText.duration), nil, rings.sleepFill)
            case .stress:
                (day?.stress.map { NoopDayRecord.stressNames[NoopDayRecord.stressStep($0)] }, nil, (day?.stress ?? 0) / 3)
            case .age:
                // Half full at calendar age; each year younger fills a tenth more.
                (day?.fitnessAge.map { String(format: "%.1f", locale: AppLanguage.activeLocale, $0) }, nil,
                 min(1, max(0, 0.5 + (Double(day?.chronoAge ?? 0) - (day?.fitnessAge ?? 0)) / 10)))
            }
        }()
        if let score = heroScore(m), let look = day?.look, look != .noop {
            return AnyView(VStack(spacing: NoopSpace.s) {
                Group {
                    switch look {
                    case .dials: NoopDialsHero(score: score, recovery: m == .recovery ? rings.recovery : nil)
                    case .donut, .noop, .glow, .outline, .neon, .kit: NoopDonutHero(score: score)
                    case .glance: NoopGlanceHero(score: score)
                    }
                }
                // Glance is taller than the square, by its word and meter.
                .frame(width: NoopPageHeroMetrics.heroSide, height: look == .glance ? nil : NoopPageHeroMetrics.heroSide)
                if let date = day?.date {
                    Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(ink.secondary)
                }
            })
        }
        return AnyView(VStack(spacing: NoopSpace.s) {
            Text(m.label.noopLocalized.noopCaps).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).noopCapsTracking(2.4)
                .foregroundStyle(tint)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value ?? "—")
                    .font(NoopHTMLFont.outfit200(value?.count ?? 0 > 6 ? NoopType.display * 0.62 : NoopType.display * 1.25))
                    .monospacedDigit().tracking(-2)
                    .foregroundStyle(value == nil ? ink.secondary : ink.primary)
                    .lineLimit(1).minimumScaleFactor(0.5)
                if let unit, value != nil {
                    Text(unit.noopLocalized).font(NoopHTMLFont.outfit(NoopType.title2, weight: .light)).foregroundStyle(ink.secondary)
                }
            }
            AuraShareArc(fill: value == nil ? 0 : fill, tint: tint, track: ink.track)
                .frame(width: 180, height: 6)
            if let date = day?.date {
                Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(ink.secondary)
                    .padding(.top, NoopSpace.xxs)
            }
        }
        .padding(.horizontal, AuraShareCanvas.margin))
    }

    /// The figure for a page-style header, as the score pages hand it over.
    private func heroScore(_ m: AuraShareMetric) -> NoopHeroScore? {
        switch m {
        case .recovery:
            return NoopHeroScore(kind: .recovery, fill: rings.recoveryFill, text: rings.recovery.map { "\(Int($0.rounded()))" })
        case .strain:
            return NoopHeroScore(kind: .strain, fill: rings.strainFill, text: rings.strain.map(noopStrainText), suffix: "",
                                 target: rings.strainTarget)
        case .sleep:
            return NoopHeroScore(kind: .sleep, fill: rings.sleepFill, text: rings.sleep.map { "\(Int(($0 * 100).rounded()))" })
        case .stress, .age:
            return nil
        }
    }

    // A finished session: its title, figures and route shape.
    private var session: some View {
        let s = subject.session
        let tint = s?.tint ?? AuraShareMetric.recovery.tint(day)
        return VStack(alignment: .leading, spacing: NoopSpace.m) {
            HStack(spacing: NoopSpace.s) {
                Image(systemName: s?.symbol ?? "figure.run").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(s?.ink ?? NoopHTMLColor.canvas)
                    .frame(width: 40, height: 40).background(tint, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text((s?.kind ?? "").uppercased()).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                        .noopCapsTracking(1.6).foregroundStyle(tint)
                    Text(s?.when ?? "").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(ink.secondary)
                }
            }
            Text(s?.title ?? "").font(NoopHTMLFont.outfit(NoopType.title1 + 8, weight: .light)).tracking(-0.8)
                .foregroundStyle(ink.primary).lineLimit(2).minimumScaleFactor(0.6)
            if subject.sessionHasRoute, routeOnMap {
                Color.clear.frame(height: 150).padding(.vertical, NoopSpace.xs)
            } else if subject.sessionHasRoute, let route = s?.route {
                NoopRouteShape(points: route)
                    .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    .shadow(color: tint.opacity(0.55), radius: 8)
                    .frame(height: 150)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, NoopSpace.xs)
            }
            figuresGrid(columns: 2)
        }
        .padding(NoopSpace.xl)
        .frame(width: AuraShareCanvas.width - AuraShareCanvas.margin * 2 + NoopSpace.m)
    }

    // A route alone, figures stacked underneath.
    private var route: some View {
        let tint = subject.session?.tint ?? AuraShareMetric.recovery.tint(day)
        return VStack(spacing: NoopSpace.xl) {
            if routeOnMap {
                Color.clear.frame(width: 230, height: 230)
            } else if let r = subject.session?.route {
                NoopRouteShape(points: r)
                    .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    .shadow(color: tint.opacity(0.6), radius: 10)
                    .frame(width: 230, height: 230)
            }
            HStack(alignment: .top, spacing: NoopSpace.l) {
                ForEach(Array((subject.session?.figures ?? []).prefix(3).enumerated()), id: \.offset) { _, f in
                    figure(f.value, f.label, size: NoopType.title2, align: .center)
                }
            }
        }
    }

    // The figures, one per line, large.
    private var stack: some View {
        VStack(alignment: .leading, spacing: NoopSpace.l) {
            Text((subject.session?.title ?? "").uppercased())
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).noopCapsTracking(2)
                .foregroundStyle(subject.session?.tint ?? ink.secondary)
            ForEach(Array((subject.session?.figures ?? []).prefix(4).enumerated()), id: \.offset) { _, f in
                figure(f.value, f.label, size: NoopType.title1 + 10, align: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, AuraShareCanvas.margin + NoopSpace.xs)
    }

    // Last night as one strip with its total.
    private var sleepStrip: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            Text("LAST NIGHT").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).noopCapsTracking(2.4)
                .foregroundStyle(AuraShareMetric.sleep.tint(day))
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                Text(rings.sleepMinutes.map(AuraShareText.duration) ?? "—")
                    .font(NoopHTMLFont.outfit200(NoopType.display * 0.8)).tracking(-1.5).monospacedDigit()
                    .foregroundStyle(ink.primary).lineLimit(1).minimumScaleFactor(0.5)
            }
            AuraShareStageStrip(runs: rings.sleepRuns, fill: rings.sleepFill, track: ink.track)
                .frame(height: 34)
            HStack {
                if let s = rings.sleep {
                    Text("Sleep score \(Int((s * 100).rounded()))%")
                }
                Spacer()
                if let r = rings.recovery { Text("Recovery \(Int(r.rounded()))%") }
            }
            .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(ink.secondary)
        }
        .padding(.horizontal, AuraShareCanvas.margin + NoopSpace.xs)
    }

    // The last seven days: each score's average beside its week of bars, the days named once underneath.
    private var week: some View {
        let w = subject.week ?? AuraShareWeek(days: [])
        let sleepTop = max(540, w.days.compactMap(\.sleepMinutes).max() ?? 0)
        return VStack(alignment: .leading, spacing: NoopSpace.l) {
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                Text("WEEK IN REVIEW").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .noopCapsTracking(2.4).foregroundStyle(NoopHTMLColor.blue)
                Text(w.range.noopLocalized).font(NoopHTMLFont.outfit(NoopType.title2, weight: .light)).tracking(-0.6)
                    .foregroundStyle(ink.primary)
            }
            weekRow("Recovery", w.mean(\.recovery).map { "\(Int($0.rounded()))%" }, AuraShareMetric.recovery.tint(day),
                    w.days.map { $0.recovery.map { $0 / 100 } })
            weekRow("Strain", w.mean(\.strain).map(noopStrainText), AuraShareMetric.strain.tint(day),
                    w.days.map { $0.strain.map { $0 / 100 } })
            weekRow("Sleep", w.mean(\.sleepMinutes).map(AuraShareText.duration), AuraShareMetric.sleep.tint(day),
                    w.days.map { $0.sleepMinutes.map { $0 / sleepTop } })
            HStack(spacing: 0) {
                Spacer().frame(width: 132)
                ForEach(Array(w.days.enumerated()), id: \.offset) { _, d in
                    Text(NoopWeekdayText.initial(of: d.date))
                        .font(NoopHTMLFont.sans(NoopType.eyebrow - 1, weight: .medium))
                        .foregroundStyle(ink.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, -NoopSpace.s)
        }
        .padding(.horizontal, AuraShareCanvas.margin - NoopSpace.xs)
    }

    // Today's plate.
    private var food: some View {
        let f = subject.food ?? AuraShareFood(date: Date(), kcal: 0, goal: 0, macros: [], quality: nil)
        return VStack(alignment: .leading, spacing: NoopSpace.l) {
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                Text("TODAY'S PLATE").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .noopCapsTracking(2.4).foregroundStyle(NoopHTMLColor.green)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Int(f.kcal.rounded()).formatted()).font(NoopHTMLFont.outfit200(NoopType.display)).tracking(-2)
                        .monospacedDigit().foregroundStyle(ink.primary)
                    Text("kcal").font(NoopHTMLFont.sans(NoopType.body)).foregroundStyle(ink.secondary)
                }
                Text("of \(Int(f.goal.rounded()).formatted()) goal").font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(ink.secondary)
            }
            VStack(spacing: NoopSpace.s) {
                ForEach(Array(f.macros.enumerated()), id: \.offset) { _, m in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(m.name.noopLocalized.noopCaps).font(NoopHTMLFont.sans(NoopType.eyebrow - 1, weight: .semibold))
                                .noopCapsTracking(1).foregroundStyle(ink.secondary)
                            Spacer()
                            Text("\(Int(m.eaten.rounded())) / \(Int(m.target.rounded())) g")
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).monospacedDigit()
                                .foregroundStyle(ink.primary)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(ink.track)
                                Capsule().fill(Self.macroTint(m.name))
                                    .frame(width: max(6, geo.size.width * min(1, m.target > 0 ? m.eaten / m.target : 0)))
                            }
                        }
                        .frame(height: 6)
                    }
                }
            }
            if let q = f.quality {
                Text("Food quality \(q)").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.green)
            }
        }
        .padding(.horizontal, AuraShareCanvas.margin - NoopSpace.xs)
    }

    private static func macroTint(_ name: String) -> Color {
        switch name {
        case "Protein": NoopMacroTone.color(.protein)
        case "Carbs": NoopMacroTone.color(.carbs)
        default: NoopMacroTone.color(.fat)
        }
    }

    /// One score's average and its seven bars, 0…1 each; a day with no score draws a short stub.
    private func weekRow(_ label: String, _ average: String?, _ tint: Color, _ values: [Double?]) -> some View {
        HStack(alignment: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(average ?? "—").font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).monospacedDigit()
                    .foregroundStyle(average == nil ? ink.secondary : ink.primary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                HStack(spacing: 4) {
                    Circle().fill(tint).frame(width: 5, height: 5)
                    Text(label.noopLocalized.noopCaps).font(NoopHTMLFont.sans(NoopType.eyebrow - 2, weight: .semibold)).noopCapsTracking(1).lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(ink.secondary)
                }
            }
            .frame(width: 132, alignment: .leading)
            ForEach(Array(values.enumerated()), id: \.offset) { _, v in
                Capsule()
                    .fill(v == nil ? ink.track : tint)
                    .frame(width: 10, height: v.map { 6 + 38 * min(1, max(0, $0)) } ?? 4)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .frame(height: 48, alignment: .bottom)
    }

    // The streak ring and the week that built it.
    private var streak: some View {
        let k = subject.streak?.days ?? 0
        let week = subject.streak?.week ?? []
        return VStack(spacing: NoopSpace.l) {
            NoopProgressStreakRing(count: k, size: .hero)
            HStack(spacing: NoopSpace.s) {
                ForEach(Array(week.enumerated()), id: \.offset) { i, on in
                    VStack(spacing: 6) {
                        Circle()
                            .fill(on ? NoopHTMLColor.warm : ink.track)
                            .frame(width: 22, height: 22)
                            .overlay(Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                                .foregroundStyle(NoopHTMLColor.warmInk).opacity(on ? 1 : 0))
                        Text(weekday(week.count - 1 - i)).font(NoopHTMLFont.sans(NoopType.eyebrow - 1, weight: .medium))
                            .foregroundStyle(ink.secondary)
                    }
                }
            }
        }
    }

    // A trophy tier: the medal, its name, and what it cost.
    @ViewBuilder private var trophy: some View {
        if let t = subject.trophy {
            VStack(spacing: NoopSpace.m) {
                NoopTrophyLook.medal(t.progress.trophy, tier: t.tier, size: .hero, still: true)
                    .scaleEffect(0.8)
                    .frame(width: NoopMedal.Size.hero.side * 0.8, height: NoopMedal.Size.hero.side * 0.8)
                Text(verbatim: NoopTrophyLook.name(t.progress.trophy, tier: t.tier))
                    .font(NoopHTMLFont.outfit(NoopType.title1, weight: .semibold)).foregroundStyle(ink.primary)
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
                Text(verbatim: NoopTrophyLook.cost(t.progress, tier: t.tier))
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(AuraShareCardView.tint(.trophy, subject))
                    .multilineTextAlignment(.center).lineLimit(2)
                Text(verbatim: t.earned.formatted(.dateTime.day().month(.abbreviated).year()))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(ink.secondary)
            }
            .padding(.horizontal, AuraShareCanvas.margin)
        }
    }

    // A Sober chip: the chip and its count.
    @ViewBuilder private var chip: some View {
        if let c = subject.chip {
            VStack(spacing: NoopSpace.m) {
                NoopChipStill(chip: c.chip, size: AuraShareChip.side)
                Text(verbatim: String(localized: "\(NoopChipText.name(c.chip)) free"))
                    .font(NoopHTMLFont.outfit(NoopType.title1, weight: .semibold)).foregroundStyle(ink.primary)
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
                Text(verbatim: NoopChipText.made(c.chip))
                    .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(ink.secondary)
                    .multilineTextAlignment(.center).lineLimit(2)
            }
            .padding(.horizontal, AuraShareCanvas.margin)
        }
    }

    // A personal record in the New Best octagon.
    @ViewBuilder private var record: some View {
        if let r = subject.record {
            let shape = NoopRoundedPolygon.octagon(chamfer: 0.22, aspect: 1.3, corner: 0.04)
            VStack(spacing: NoopSpace.s) {
                Text(r.kind.noopLocalized.noopCaps).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .noopCapsTracking(2.4).foregroundStyle(NoopHTMLColor.gold)
                Text(verbatim: r.value)
                    .font(NoopHTMLFont.outfit(NoopType.display, weight: .light)).monospacedDigit().tracking(-1)
                    .foregroundStyle(ink.primary).lineLimit(1).minimumScaleFactor(0.5)
                Text(r.what.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(ink.secondary)
                    .multilineTextAlignment(.center).lineLimit(2)
            }
            .padding(.horizontal, NoopSpace.l).padding(.vertical, NoopSpace.xl)
            .frame(width: AuraShareCanvas.width - AuraShareCanvas.margin * 2)
            .background(shape.fill(NoopHTMLColor.gold.opacity(0.12)))
            .overlay(shape.stroke(LinearGradient(colors: [Color(hex: 0xFFE7A8), NoopHTMLColor.gold.opacity(0.4)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
        }
    }

    private func weekday(_ daysAgo: Int) -> String {
        let d = Calendar.current.date(byAdding: .day, value: -daysAgo, to: day?.date ?? Date()) ?? Date()
        return NoopWeekdayText.initial(of: d)
    }

    // The day in Aura's own words, with the companion.
    private var note: some View {
        let d = day ?? AuraShareDay(date: Date(), rings: NoopRingValues())
        return VStack(spacing: NoopSpace.l) {
            if NoopAISwitches.biscuitOn {
                BiscuitStillView(mood: AuraShareText.mood(d), bodyColor: .recovery(d.rings.recovery), eyes: NoopBiscuitStyle.shared.eyes)
                    .frame(width: 132, height: 132)
            }
            Text("“\(AuraShareText.note(d))”")
                .font(NoopHTMLFont.serif(NoopType.title2, italic: true))
                .multilineTextAlignment(.center).foregroundStyle(ink.primary)
                .lineLimit(3).minimumScaleFactor(0.7)
                .padding(.horizontal, AuraShareCanvas.margin)
            ringsLine.scaleEffect(0.86)
        }
    }

    // The day's heart rate as one line, its low and high marked.
    private var heart: some View {
        let hr = day?.heart ?? []
        let lo = hr.min() ?? 0, hi = hr.max() ?? 0
        return VStack(alignment: .leading, spacing: NoopSpace.m) {
            Text("HEART TODAY").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).noopCapsTracking(2.4)
                .foregroundStyle(NoopHTMLColor.red)
            AuraShareHeartLine(values: hr)
                .stroke(NoopHTMLColor.red, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .shadow(color: NoopHTMLColor.red.opacity(0.5), radius: 6)
                .frame(height: 120)
            HStack(alignment: .top, spacing: NoopSpace.xl) {
                figure("\(Int(lo.rounded()))", "Low bpm", size: NoopType.title2, align: .leading)
                figure("\(Int(hi.rounded()))", "High bpm", size: NoopType.title2, align: .leading)
                if let r = rings.recovery {
                    figure("\(Int(r.rounded()))%", "Recovery", size: NoopType.title2, align: .leading)
                }
            }
        }
        .padding(.horizontal, AuraShareCanvas.margin + NoopSpace.xs)
    }

    // MARK: Parts

    private func figuresGrid(columns: Int) -> some View {
        // A plain Grid: lazy containers are not reliably drawn by ImageRenderer.
        let figs = Array((subject.session?.figures ?? []).prefix(4))
        let rows = stride(from: 0, to: figs.count, by: columns).map { Array(figs[$0..<min($0 + columns, figs.count)]) }
        return Grid(alignment: .leading, horizontalSpacing: NoopSpace.m, verticalSpacing: NoopSpace.m) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, f in
                        figure(f.value, f.label, size: NoopType.title2, align: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private func figure(_ value: String, _ label: String, size: CGFloat, align: HorizontalAlignment) -> some View {
        VStack(alignment: align, spacing: 2) {
            Text(value.noopLocalized).font(NoopHTMLFont.outfit(size, weight: .light)).monospacedDigit().tracking(-0.4)
                .foregroundStyle(ink.primary).lineLimit(1).minimumScaleFactor(0.6)
            Text(label.noopLocalized.noopCaps).font(NoopHTMLFont.sans(NoopType.eyebrow - 1, weight: .semibold)).noopCapsTracking(1.2)
                .foregroundStyle(ink.secondary)
        }
    }
}

/// A day of heart-rate means as one line, scaled to its own low and high.
struct AuraShareHeartLine: Shape {
    let values: [Double]

    func path(in rect: CGRect) -> Path {
        guard values.count >= 2, let lo = values.min(), let hi = values.max() else { return Path() }
        let span = max(1, hi - lo)
        var p = Path()
        for (i, v) in values.enumerated() {
            let pt = CGPoint(x: rect.minX + rect.width * CGFloat(i) / CGFloat(values.count - 1),
                             y: rect.maxY - rect.height * CGFloat((v - lo) / span))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }
}

/// A short straight gauge under a big number.
struct AuraShareArc: View {
    let fill: Double
    let tint: Color
    let track: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(tint).frame(width: max(geo.size.height, geo.size.width * min(1, max(0, fill))))
                    .opacity(fill > 0 ? 1 : 0)
            }
        }
    }
}

/// The night's stages left to right, deeper stages lower, in the Rest tab's colours. Without stage runs
/// it falls back to a gauge of the sleep score. The Sleep chart setting makes it rows on tracks or one ribbon.
struct AuraShareStageStrip: View {
    @AppStorage(NoopSleepChart.key) private var chart = NoopSleepChart.stepped
    let runs: [NoopRestRecord.StageRun]?
    let fill: Double
    let track: Color

    var body: some View {
        GeometryReader { geo in
            if let runs, let first = runs.first, let last = runs.last, last.to > first.from {
                let span = last.to - first.from
                let ribbon = chart == .ribbon
                ZStack(alignment: .topLeading) {
                    if chart == .rows {
                        ForEach(0..<4, id: \.self) { lane in
                            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(track)
                                .frame(width: geo.size.width, height: geo.size.height / 4 - 2)
                                .offset(y: CGFloat(lane) * geo.size.height / 4)
                        }
                    }
                    ForEach(Array(runs.enumerated()), id: \.offset) { _, r in
                        let x = (r.from - first.from) / span * geo.size.width
                        let w = max(1.5, (r.to - r.from) / span * geo.size.width)
                        let lane = CGFloat(r.stage == 0 ? 0 : 4 - r.stage) // awake top, deep bottom
                        RoundedRectangle(cornerRadius: ribbon ? 0 : 2, style: .continuous)
                            .fill(r.stage == 0 ? Color.white.opacity(0.7) : NoopTodayNightCard.stageColors[r.stage])
                            .frame(width: w, height: ribbon ? geo.size.height / 2 : geo.size.height / 4 - 2)
                            .offset(x: x, y: ribbon ? geo.size.height / 4 : lane * geo.size.height / 4)
                    }
                }
            } else {
                AuraShareArc(fill: fill, tint: NoopHeroFamily.current.dayColor(.sleep, fill * 100), track: track)
                    .frame(height: 8)
                    .frame(maxHeight: .infinity)
            }
        }
    }
}
#endif
