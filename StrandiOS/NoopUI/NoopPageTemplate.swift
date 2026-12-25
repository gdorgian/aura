import SwiftUI

// MARK: - Score page template
//
// The top of every score page is the same frame: a title row (back, title, date), an animated hero
// at one fixed height, then two stat tiles. Only the hero's drawing and the tiles' figures change
// from page to page, so Recovery, Strain, Sleep, Trends and You read as one family. Below it, a
// page's own sections, then its Trends list.

enum NoopPageHeroMetrics {
    /// The hero's drawing area. Every page's hero is drawn into exactly this square.
    static let heroSide: CGFloat = 264
    /// Space from the title row to the hero, and from the hero to the tiles.
    static let gap: CGFloat = 14
}

/// A score page's fixed top: back, title, and the day picker; behind it the page's dusk scene, or
/// for the family a plain slate fall-off, as that app keeps its pages; Glance keeps the plain canvas, Glow has its
/// topic's light.
struct NoopScorePageTitle: View {
    let theme: NoopPageTheme
    let title: String
    @Binding var dayOffset: Int
    var maxBack = 365
    /// Where the month sheet writes its pick, when the arrows step through a remapping binding
    /// (`NoopCycleDay.stepping`): a picked day goes exactly where it was sent. Nil: `dayOffset`.
    var jumpOffset: Binding<Int>? = nil
    /// Days offset 0 lags the calendar, for the month sheet (`NoopDayRecord.cycleShift`).
    var shift = 0
    /// Opens the share studio from the title row, on today only (the cards describe today).
    var share: AuraShareOrigin? = nil
    /// Each day's ring for the month sheet.
    let ring: (Date) -> NoopDayRing?
    /// Nil for a tab's own page, which has nowhere to go back to.
    var back: (() -> Void)? = nil

    @State private var calendarOpen = false
    @Environment(\.noopPageFamily) private var family
    @Environment(\.noopWindow) private var window
    @Environment(\.noopInSheet) private var inSheet
    @Environment(\.noopRecipe) private var recipe
    /// Large serif letters stay clear of the round buttons.
    private var large: Bool { recipe?.figures == .serif }

    var body: some View { if recipe?.header == .sentence { overSentence } else { row } }

    /// The buttons in one row, and the page's name large under them, over its sentence.
    private var overSentence: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: NoopSpace.xs) {
                if let back { NoopBackButton(action: back) }
                Spacer(minLength: 0)
                NoopDayPill(offset: $dayOffset, maxBack: maxBack) { calendarOpen = true }
                if let share, dayOffset == 0, window.column == 0 || inSheet { AuraShareIconButton(origin: share).transition(.opacity) }
            }
            Text(title.noopLocalized).font(recipe?.pageTitle).foregroundStyle(NoopHTMLColor.ink).accessibilityAddTraits(.isHeader)
        }
        .noopFirstColumn()
        .padding(.bottom, NoopSpace.xs)
        .sheet(isPresented: $calendarOpen) {
            NoopDayCalendarSheet(offset: jumpOffset ?? $dayOffset, maxBack: maxBack, shift: shift, ring: ring)
                .noopFloatingSheet(height: NoopDayCalendarSheet.height)
        }
    }

    private var row: some View {
        VStack(spacing: 10) {
            ZStack {
                if family == .glow {
                    // Clear of the round buttons at either end.
                    NoopDotTitle(text: title.noopLocalized).foregroundStyle(NoopHTMLColor.ink).padding(.horizontal, 56)
                } else {
                    Text(title.noopLocalized).font(large ? recipe?.pageTitle : NoopHTMLFont.outfit(NoopType.title3))
                        .foregroundStyle(recipe?.letters ?? NoopHTMLColor.ink)
                        // Large letters stay clear of the round buttons.
                        .lineLimit(large ? 1 : nil).minimumScaleFactor(large ? 0.7 : 1).padding(.horizontal, large ? 56 : 0)
                }
                if let back {
                HStack {
                    NoopBackButton(action: back)
                    Spacer()
                }
                }
                // On the closed iPhone Duo Share stands in the status column instead (the page's `noopColumnActions`).
                if let share, dayOffset == 0, window.column == 0 || inSheet {
                    HStack {
                        Spacer()
                        AuraShareIconButton(origin: share)
                    }
                    .transition(.opacity)
                }
            }
            NoopDayPill(offset: $dayOffset, maxBack: maxBack) { calendarOpen = true }
        }
        .noopFirstColumn()
        .padding(.bottom, NoopPageHeroMetrics.gap)
        .background(alignment: .top) {
            Group {
                switch family {
                case .dials:
                    LinearGradient(colors: [Color(hex: 0x283038), Color(hex: 0x1A1F24).opacity(0.6), .clear],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 560)
                        .noopStretchesOnPull(height: 560)
                case .noop, .donut:
                    NoopPageBackdrop(theme: theme)
                case .glance:
                    // The dots are the light on the page: only the near-black canvas behind them.
                    EmptyView()
                case .glow:
                    NoopGlowBackdrop(topic: theme.glow)
                case .outline:
                    // Only a breath of the page's colour: the cards' lines are its light.
                    NoopGlowBackdrop(topic: theme.glow).opacity(0.28)
                case .neon:
                    // The ring's own light on the bare page.
                    EmptyView()
                case .kit:
                    // The shell paints a recipe's backdrop.
                    EmptyView()
                }
            }
            .noopPageWideBackdrop()
            .offset(y: -140)
            .allowsHitTesting(false)
        }
        .sheet(isPresented: $calendarOpen) {
            NoopDayCalendarSheet(offset: jumpOffset ?? $dayOffset, maxBack: maxBack, shift: shift, ring: ring)
                .noopFloatingSheet(height: NoopDayCalendarSheet.height)
        }
    }
}

/// A score page's hero, centred at the standard size. `natural`: as wide as the page and as tall as it needs,
/// for Glance, which has its word and meter under the ball.
struct NoopScoreHero<Content: View>: View {
    var natural = false
    @ViewBuilder var content: Content
    var body: some View {
        content
            .frame(width: natural ? nil : NoopPageHeroMetrics.heroSide, height: natural ? nil : NoopPageHeroMetrics.heroSide)
            .frame(maxWidth: .infinity)
            .padding(.bottom, NoopPageHeroMetrics.gap)
    }
}

/// Two figures under the hero, as raised cards.
struct NoopStatTiles: View {
    let tiles: [(label: String, value: String)]
    /// What each figure is about, for its light in Glow.
    var topics: [NoopGlowTopic] = []
    /// And its drawing in Neon.
    var neon: [NeonTopic] = []
    @Environment(\.noopGlow) private var glow
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopNeon) private var page

    var body: some View {
        if let page {
            HStack(spacing: NoopSpace.cardGap) {
                ForEach(Array(tiles.enumerated()), id: \.offset) { i, tile in
                    NoopNeonTile(title: tile.label.noopLocalized, figure: tile.value.noopLocalized,
                                 topic: neon.indices.contains(i) ? neon[i] : page, end: .none)
                        .accessibilityElement(children: .combine)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else if let glow {
            HStack(spacing: NoopSpace.cardGap) {
                ForEach(Array(tiles.enumerated()), id: \.offset) { i, tile in
                    let topic = topics.indices.contains(i) ? topics[i] : glow
                    Group {
                        if outline { NoopOutlineTile(label: tile.label.noopLocalized, figure: tile.value.noopLocalized, topic: topic) }
                        else { NoopGlowTile(label: tile.label.noopLocalized, figure: tile.value.noopLocalized, topic: topic) }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            cards
        }
    }

    private var cards: some View {
        HStack(spacing: 10) {
            ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
                VStack(alignment: .leading, spacing: 4) {
                    Text(tile.label.noopLocalized).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    Text(tile.value.noopLocalized).noopCardFont(.outfit(NoopType.title3)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .noopRaisedCard(radius: 18)
            }
        }
    }
}

extension View {
    /// A card raised off the page: a cool slate fill, a fine light edge on top and a
    /// soft shadow below.
    func noopRaisedCard(radius: CGFloat = 20) -> some View {
        self
            .noopCardGround(Color(hex: 0x1C1F26), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .noopCardRim(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.02)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
            .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
    }
}

// MARK: - About this page

/// The last section of a score page: what the score is and what moves it, then one closed row that
/// opens a line for each part of the page (testers, 21 Nov 2026: "what do the lines and bars mean").
/// The title and summary open the score's method page.
/// A line shows only while its section is on the page.
struct NoopPageAbout: View {
    struct Line {
        /// The section the line explains; it also covers that section's alternative designs (`hero-…`).
        let section: String
        let title: String
        let text: String
    }

    let method: NoopMethod
    let title: String
    let summary: String
    let lines: [Line]
    /// The page's sections as shown now.
    let shown: [String]
    /// Off where the section above already ends in the page's gap.
    var gapAbove = true
    @State private var open = false
    @State private var linesHeight: CGFloat = 0
    @State private var methodShown = false

    private var present: [Line] {
        lines.filter { line in shown.contains { $0 == line.section || $0.hasPrefix(line.section + "-") } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Button { methodShown = true } label: {
                VStack(alignment: .leading, spacing: NoopSpace.s) {
                    HStack(spacing: NoopSpace.s) {
                        Text(title.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .bold)).foregroundStyle(NoopQuietInk())
                            .accessibilityHidden(true)
                    }
                    Text(summary.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .lineSpacing(3).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityHint(Text("Shows how this score is made"))
            if !present.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                Button { withAnimation(NoopMotion.swap) { open.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text("How to read this page")
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                            .rotationEffect(.degrees(open ? 180 : 0))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(NoopHTMLColor.copy)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityValue(open ? Text(String(localized: "state.open", defaultValue: "Open", comment: "A section is expanded")) : Text("Closed"))
                // The lines open by growing their own height, so what sits below the section moves with
                // them and nothing crosses text that is still fading in or out.
                Color.clear
                    .frame(height: open ? linesHeight : 0)
                    .overlay(alignment: .topLeading) {
                        linesList
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { linesHeight = $0 }
                            .opacity(open ? 1 : 0)
                    }
                    .clipped()
                    .accessibilityHidden(!open)
                }
            }
        }
        .modifier(NoopMetricSection(flat: true))
        .sheet(isPresented: $methodShown) { NoopMethodSheet(method: method).noopSheet() }
        // Text here wraps; it never shrinks to fit, whatever the page around it sets.
        .minimumScaleFactor(1)
        .padding(.top, gapAbove ? NoopSpace.sectionGap : 0)
        .padding(.bottom, NoopSpace.sectionGap)
    }

    private var linesList: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            ForEach(present, id: \.section) { line in
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.title.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(line.text.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, NoopSpace.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

extension NoopPageAbout {
    private static func trendsLine(_ family: NoopHeroFamily) -> Line {
        Line(section: "trends", title: "Trends",
             text: family.recipe?.opens == true
                ? "Each row is one measure: its latest value, where it stands, and the last seven days as small bars. Tap a row to open its week."
                : "Each row is one measure: its latest value, where it stands, and the last month as a line. The soft band behind the line is your normal range.")
    }

    static func recovery(shown: [String], family: NoopHeroFamily) -> NoopPageAbout {
        NoopPageAbout(
            method: .recovery, title: "About recovery",
            summary: "How ready your body is for strain today, from last night's HRV, resting heart rate and sleep, each against your own normal. Alcohol, a late meal, illness or a hard day before pull it down.",
            lines: [
                Line(section: "hero", title: "Header",
                     text: family == .glance
                        ? "The dots take the colour of your score. Green is 67 or more, yellow 34 to 66, red under 34."
                        : family == .glow
                        ? "The ring of dots fills to your score, in its colour. Green is 67 or more, yellow 34 to 66, red under 34."
                        : family.recipe?.scores.ownBands == true
                        ? "Fills to your score, with its word beside it. High is 67 or more, Medium 34 to 66, Low under 34."
                        : "Fills to your score. Green is 67 or more, yellow 34 to 66, red under 34."),
                Line(section: "tiles", title: "HRV and resting heart rate",
                     text: "Last night's two main inputs. HRV above your normal and resting heart rate below it raise recovery."),
                Line(section: "timeline", title: "Recovery timeline",
                     text: "What you logged that can shape last night, like alcohol, a late meal or a supplement."),
                trendsLine(family)
            ],
            shown: shown)
    }

    static func strain(shown: [String], family: NoopHeroFamily) -> NoopPageAbout {
        NoopPageAbout(
            method: .strain, title: "About strain",
            summary: family.recipe?.scores.ownBands == true
                ? "How hard your heart worked today. The higher and longer your heart rate climbs above resting, the more strain. Push on days of high recovery, go easy on days of low recovery."
                : "How hard your heart worked today. The higher and longer your heart rate climbs above resting, the more strain. Push on green recovery days, go easy on red ones.",
            lines: [
                Line(section: "hero", title: "Header",
                     text: family == .glow
                        ? "The ruler is the whole scale, lit up to the day's strain. The taller lines are the day's target, set from your recovery. Lime is now."
                        : "Fills to today's strain. The marked band is today's target, set from your recovery: lower after a poor night, higher after a good one."),
                Line(section: "tiles", title: "Exercise and energy",
                     text: "Today, time in workouts and all the energy you burned so far. On past days, steps and active energy."),
                Line(section: "timeline", title: "Strain timeline",
                     text: "What you logged that helps you carry or recover from strain, like a sauna, an ice bath or stretching."),
                trendsLine(family)
            ],
            shown: shown)
    }

    static func sleep(shown: [String], family: NoopHeroFamily) -> NoopPageAbout {
        NoopPageAbout(
            method: .sleep, title: "About sleep",
            summary: "How well last night met your sleep need. Half of the score is time asleep against that need; the rest is how much of your time in bed was sleep, your deep and REM share, and how regular your timing is.",
            lines: [
                Line(section: "night", title: "Your sleep",
                     text: family == .glance
                        ? "The dots take the colour of your sleep score. Green is 85 or more, yellow 70 to 84, red under 70. The line on the meter is your sleep need."
                        : family == .glow
                        ? "The ring of lines fills to your sleep score, in its colour. Green is 85 or more, yellow 70 to 84, red under 70."
                        : family == .outline
                        ? "The ring fills to your sleep score, in its colour. Green is 85 or more, yellow 70 to 84, red under 70."
                        : family == .neon || family.recipe != nil
                        ? "The ring fills to your sleep score, out of 100. Its colours are always the same."
                        : "The night against your sleep need. The ring closes when you reach it."),
                Line(section: "inbed", title: "In bed and asleep",
                     text: "The whole bar is your time in bed; the lit part is sleep. The dim ends are time awake before you fell asleep and after you woke."),
                Line(section: "seven", title: "Your last seven",
                     text: family.recipe?.dotted == true
                        ? "One bar per night, in hours. The line across is your sleep need. Tap a bar to see that night."
                        : "One bar per night, in hours. The dashed line is your sleep need. Tap a bar to see that night."),
                Line(section: "shape", title: "Stages",
                     text: family.recipe?.dotted == true
                        ? "The night from left to right, a lane for each stage, with your heart rate over them where it is shown."
                        : "The night from left to right, cut into awake, light, REM and deep, with your heart rate as a line where it is shown."),
                Line(section: "timeline", title: "Sleep timeline",
                     text: "What you logged that evening that can change a night, like caffeine, alcohol or a late meal."),
                trendsLine(family)
            ],
            shown: shown, gapAbove: false)
    }
}

// MARK: - Trends list

/// A page's measures as rows (where it stands, its value, ninety days as a line); each opens the
/// chart sheet with the whole list as chips across the top.
struct NoopTrendsList: View {
    var navigation: NoopNavigation
    var title = "Trends"
    let ids: [String]

    @Environment(Repository.self) private var repo
    @Environment(\.noopGlow) private var glow
    @State private var store = NoopMarkerStore()

    /// The measures this page has, less those with no readings at all once loaded: a row of dashes is a
    /// door into an empty sheet.
    private var shown: [String] {
        ids.filter { NoopMarkers.descriptor($0) != nil && (!store.loaded || store.readings[$0]?.latest != nil) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopKitHeading(title).padding(.horizontal, 2)
            if glow != nil {
                NoopGlowTrends(ids: shown, store: store, open: open)
            } else {
                ForEach(shown, id: \.self) { id in
                    if let d = NoopMarkers.descriptor(id) {
                        Button { open(id) } label: {
                            NoopScoreTrendRow(descriptor: d, reading: store.readings[id], loaded: store.loaded)
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                    }
                }
            }
        }
        .task(id: "\(repo.refreshSeq)|\(ids.joined(separator: ","))") {
            await store.load(ids: ids.filter { NoopMarkers.descriptor($0) != nil }, repo: repo)
        }
    }

    private func open(_ id: String) {
        navigation.metricSheet = NoopMetricSheetRequest(metricID: id, group: "marker", peers: shown)
    }
}

// MARK: - Backdrop and hero pager

/// A page's colours for the backdrop and its cards.
struct NoopPageTheme {
    let sky: Color
    let ridge: Color
    var stars = false
    /// The landscape the donut family paints behind this page (see `noopScene`).
    var scene: Float = 0
    /// Its light in Glow.
    var glow: NoopGlowTopic = .neutral

    static let sleep = NoopPageTheme(sky: Color(hex: 0x7B6BE0), ridge: Color(hex: 0x3B2F7A), stars: true, scene: 0, glow: .night)
    static let recovery = NoopPageTheme(sky: Color(hex: 0x3FC9A0), ridge: Color(hex: 0x1C4F49), scene: 1, glow: .energy)
    static let strain = NoopPageTheme(sky: Color(hex: 0xF0A04B), ridge: Color(hex: 0x5A3418), scene: 2, glow: .move)
    static let trends = NoopPageTheme(sky: Color(hex: 0x00E59A), ridge: Color(hex: 0x15403A), scene: 3)
}

/// The dusk scene behind the top of a score page, drawn on the GPU and paused off screen. The
/// donut family paints a full landscape instead.
struct NoopPageBackdrop: View {
    let theme: NoopPageTheme
    var height: CGFloat = 520

    @Environment(\.noopPageFamily) private var pageFamily
    private var painted: Bool { pageFamily == .donut }

    var body: some View {
        // The dusk ridges and stars move too slowly for 10 frames a second to show, at a third of the cost.
        // The painted landscapes have moving light (the aurora, the glow as the page opens) that steps
        // visibly at 10, so they draw at 30.
        NoopSlotClock(frameInterval: painted ? 1.0 / 30.0 : 1.0 / 10.0) { t, reveal in
            GeometryReader { g in
                if painted {
                    Rectangle().colorEffect(ShaderLibrary.noopScene(.float2(g.size), .float(Float(t)), .float(theme.scene)))
                        .opacity(reveal)
                } else {
                    Rectangle().colorEffect(ShaderLibrary.noopBackdrop(
                        .float2(g.size), .float(Float(t)), .color(theme.sky), .color(theme.ridge), .float(theme.stars ? 1 : 0)))
                        .opacity(reveal)
                }
            }
        }
        .frame(height: painted ? height + 80 : height)
        .frame(maxWidth: .infinity)
        .noopStretchesOnPull(height: painted ? height + 80 : height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
