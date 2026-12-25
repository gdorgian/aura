import SwiftUI
import UIKit.UIGestureRecognizerSubclass
import StrandDesign
import WhoopStore
import StrandAnalytics
import StrandFitness

// MARK: - Water (13 Nov 2026)
//
// The glass is your day. An orb holds what you drank (food water included); a dial of 57 ticks around it runs
// from this morning's wake to two hours before your usual bedtime. Blue ticks reach as far as your water does,
// amber ticks are the gap to now. The water goes stale when you fall behind and clears when you drink.
// Tap the glass for your usual glass; hold and drag it for any drink (sideways = drink, up = size).
// The math lives in `HydrationEngine`; the day's inputs come from `Repository.hydrationDay`.

/// The empty glass, in the colour of the theme's cards where it has one.
struct NoopEmptyGlass: ShapeStyle {
    let center: UnitPoint
    let startRadius: CGFloat
    let endRadius: CGFloat

    func resolve(in environment: EnvironmentValues) -> RadialGradient {
        let own = environment.noopRecipe.map { [NoopThemeFill(part: .raised).color($0), NoopThemeFill(part: .page).color($0)] }
        return RadialGradient(colors: own ?? [NoopWaterTone.glassTop, NoopWaterTone.glassBottom], center: center, startRadius: startRadius, endRadius: endRadius)
    }
}

enum NoopWaterTone {
    static let fresh: [Color] = [Color(hex: 0x5DB3FF), Color(hex: 0x2A86E8), Color(hex: 0x145BB0)]
    static let dull: [Color] = [Color(hex: 0x7FA3C2), Color(hex: 0x577A97), Color(hex: 0x3B566C)]
    static let murky: [Color] = [Color(hex: 0x8F9A97), Color(hex: 0x6A716B), Color(hex: 0x4E5049)]
    static let glassTop = Color(hex: 0x17242C)
    static let glassBottom = Color(hex: 0x0C1317)
    static let tickIdle = Color.white.opacity(0.13)

    static func drink(_ d: HydrationDrink) -> Color {
        switch d {
        case .water: NoopIntakeTone.water
        case .sparkling: NoopHTMLColor.blueLight
        case .electrolyte: NoopIntakeTone.supplements
        case .tea: Color(hex: 0xC9D98A)
        case .coffee: NoopIntakeTone.caffeine
        case .milk: NoopHTMLColor.inkSoft
        case .juice: NoopHTMLColor.amber
        case .beer: NoopHTMLColor.warm
        case .wine: NoopIntakeTone.alcohol
        }
    }

    static func symbol(_ d: HydrationDrink) -> String {
        switch d {
        case .water: "drop.fill"
        case .sparkling: "bubbles.and.sparkles.fill"
        case .electrolyte: "bolt.fill"
        case .tea: "mug.fill"
        case .coffee: "cup.and.saucer.fill"
        case .milk: "waterbottle.fill"
        case .juice: "takeoutbag.and.cup.and.straw.fill"
        case .beer: "mug"
        case .wine: "wineglass.fill"
        }
    }
}

struct NoopWaterPage: View {
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    var navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    @Environment(\.noopTabRootPage) private var tabRootPage
    @Environment(ProfileStore.self) private var profile
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private let goals = NoopGoalsStore.shared
    @State private var day: HydrationDay?
    @State private var now = Date()
    @State private var pick: Pick?
    /// The cancel target's frame in `pickSpace`, so the held finger can be tested against it.
    @State private var cancelFrame: CGRect = .zero
    /// Width of the page in `pickSpace`, for fitting the slide to the room each side of the finger.
    @State private var pageWidth: CGFloat = 0
    /// The hero's own height, last measured. The picker takes the hero's place in a slot this high, so the glass
    /// below never moves. It is the same for every next step at one Text Size (one line of room).
    @State private var heroFit: CGFloat?
    private static let pickSpace = "water.pick"
    /// Width of one drink on the arc, and the slide that moves one drink.
    private static let arcStep: CGFloat = 46
    @State private var pressStart: Date?
    @State private var holdTask: Task<Void, Never>?
    @State private var rippleAt: Date?
    /// Drinks poured in on this page: each one sloshes the surface once.
    @State private var pours = 0
    @State private var drinksOpen = false
    @State private var heatOpen = false
    @State private var goalOpen = false
    /// The base being set on the goal sheet, in ml; nil follows the base for the wearer's sex.
    @State private var ownBase: Int?
    /// When today's goal flood started; nil when not flooding.
    @State private var floodAt: Date?

    /// `--noop-water-demo <empty|one|half|goal>`, in every build (the test phone runs Release, as `--noop-sky`): the
    /// page shows sample drinks and a sample streak, held in memory over the real day's goal and window, so its
    /// states can be pictured without touching the wearer's data. Nothing is written: no drink, delete or undo
    /// reaches the store or Health, no goal or weather setting is saved, and the goal's flood (which records its
    /// day in settings) does not run. Without the argument, nothing of it runs.
    nonisolated static let demo: String? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--noop-water-demo"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }()
    @State private var demoStreak: StreakShown?

    private static let dial: CGFloat = 344
    private static let orb: CGFloat = 230
    /// A drink pouring in: the level rises on a spring that overshoots a little and settles, and the
    /// surface sloshes with it. Started only by a log, never looping.
    private static let pour = Animation.spring(duration: 0.9, bounce: 0.22)
    /// How much higher the waves stand at the height of a slosh, in points.
    private static let swell: CGFloat = 7

    struct Pick: Equatable {
        var drink: Int
        var size: Int
        var hold: Bool
        var base: CGSize?
        var baseDrink = 0
        var baseSize = 0
        /// Where the arc stands under the finger, in drinks: between two drinks while sliding. `drink` is it rounded.
        var position: Double = 0
        /// The finger is over the cancel target: letting go logs nothing.
        var cancelArmed = false
        /// The slide that moves one drink to the left and to the right, fitted when the slide starts so the
        /// first and last drink are both in reach from wherever the finger is (14 Nov 2026: starting on water,
        /// the last drink was off the screen).
        var stepLeft: CGFloat = 46
        var stepRight: CGFloat = 46
        /// The arc's drinks in their order (`HydrationDay.arcOrder`); `drink` indexes into it.
        var order: [HydrationDrink] = HydrationDrink.allCases
        var kind: HydrationDrink { order[drink] }
        var ml: Int { kind.sizes[size] }
    }

    /// The title with a way back, or the title alone while Water is the fourth tab's own page.
    @ViewBuilder private var header: some View {
        if tabRootPage || navigation.isTabRoot {
            HStack { NoopBackTitle("Water", named: true); Spacer() }
                .padding(.top, 2)
                .padding(.bottom, 14)
        } else {
            NoopBackHeader(label: "Nutrition", title: "Water") { navigation.back(or: .nutrition) }
        }
    }

    var body: some View {
        // A split window (the iPhone Duo open): the header, the figure and the glass before the fold, kept in view,
        // the drinks and the details after it.
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: NoopSpace.m) {
                header
                    .padding(.horizontal, -2)
                    // The drink arc rises into this space while a finger holds the glass.
                    .opacity(pick == nil ? 1 : 0)
                    .animation(NoopMotion.fade, value: pick == nil)
                if let day {
                    glassBlock(day)
                } else {
                    glassPlace
                }
            } content: {
                if let day, pick == nil { cards(day).noopThemeCards(theme, .body, neon: .water) }
            }
            // The page's water is its light already: only the title follows.
            .transformEnvironment(\.noopPageFamily) { if theme == .glow { $0 = .glow } }
        }
        .background { waterField.ignoresSafeArea() }
        .environment(\.noopOutlineFigures, true)
        .overlay { if let floodAt { NoopWaterFlood(start: floodAt, reduceMotion: reduceMotion) } }
        .sheet(isPresented: $drinksOpen) { drinksSheet }
        .sheet(isPresented: $heatOpen) { heatSheet }
        .sheet(isPresented: $goalOpen) { goalSheet }
        // `--noop-auto-shots` only: the walk opens each sheet by name as its row does (Goal reads the saved base first).
        .onReceive(NoopAutoScroll.shotSheets) { name in
            drinksOpen = name == "water-drinks"
            heatOpen = name == "water-heat" && Self.demo == nil
            if name == "water-goal" { ownBase = HydrationGoal.ownBaseML }
            goalOpen = name == "water-goal"
            // The tapped picker (VoiceOver, "Other drink"), with its size buttons; the next name closes it.
            if name == "water-sizes" { beginPick(hold: false) } else { pick = nil }
        }
        .task {
            await reload()
            #if DEBUG
            // Screenshots: `--noop-water-pick 3.4` opens the picker as if held, the arc between two drinks;
            // add `--noop-water-cancel` to show the cancel target armed.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "--noop-water-pick"), i + 1 < args.count, let at = Double(args[i + 1]) {
                // The hero lays out first, so the picker gets the slot it has in real use.
                while heroFit == nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
                pick = Pick(drink: Int(at.rounded()), size: 2, hold: true, position: at,
                            cancelArmed: args.contains("--noop-water-cancel"), order: day?.arcOrder ?? HydrationDrink.allCases)
            }
            #endif
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                now = Date()
            }
        }
        // As a tab the page stays alive, so its first load is never run again: it reads the day afresh when
        // the day turns over (the usual wake, or when the night lands) and when a drink is logged elsewhere
        // (hours after waking it still showed yesterday's water).
        .onChange(of: NoopCycleDay.day(for: now)) { Task { await reload() } }
        .onChange(of: repo.hydrationSeq) { Task { await reload() } }
        // A workout saved, corrected or deleted moves today's goal.
        .onChange(of: "\(repo.refreshSeq)|\(navigation.workoutRevision)") { Task { await reload() } }
        // A drink logged as food (a scanned bottle, a drink from Nutrition) counts here too, and moves no
        // `hydrationSeq`: before 2 Dec 2026 it showed only after another drink was added.
        .onReceive(NotificationCenter.default.publisher(for: FoodLog.didChange)) { _ in Task { await reload() } }
        .modifier(WaterHealthRefresh())
    }

    // MARK: Layout

    /// The page's backdrop: the day's water as a colour field behind the cards.
    private var waterField: some View {
        let status = day?.status(at: now)
        let progress = day.map { min(1, $0.totalMl / Double(max(1, $0.need.totalML))) } ?? 0
        return NoopWaterField(progress: progress, freshness: status?.freshness ?? .fresh, met: status?.goalMet ?? false)
            .equatable()
    }

    /// The figure's and the glass's own room while the day is read, so the glass lands where it stays.
    private var glassPlace: some View {
        let empty = HydrationDay(entries: [], importedMl: 0, foodMl: 0,
                                 need: HydrationEngine.need(body: .init(age: 35, sex: "", weightKg: 70), pal: nil, weather: nil),
                                 window: .init(start: HydrationEngine.defaultWakeHour, end: HydrationEngine.defaultBedHour),
                                 shape: HydrationEngine.defaultShape, glassMl: 250, usuals: [])
        return VStack(spacing: NoopSpace.m) {
            hero(empty, empty.status(at: now)).noopThemeCards(theme, .body, neon: .water).hidden()
            Color.clear.frame(height: Self.dial)
        }
        .frame(maxWidth: .infinity)
    }

    /// The figure, the glass and, while a finger holds it, the picker's readout.
    @ViewBuilder private func glassBlock(_ day: HydrationDay) -> some View {
        let status = day.status(at: now)
        VStack(spacing: NoopSpace.m) {
            // The picker takes the number's place, so the glass never moves under a finger that is holding it. The
            // picker is taller than the hero: it rises into the header, which fades out while a finger holds.
            ZStack(alignment: .bottom) {
                if let pick { pickerTop(pick) } else { hero(day, status).noopThemeCards(theme, .body, neon: .water) }
            }
            .frame(height: heroFit, alignment: .bottom)
            ZStack {
                dial(day, status).opacity(pick == nil ? 1 : 0.35)
                glass(day, status)
                    .opacity(pick?.cancelArmed == true ? 0.45 : 1)
                    .scaleEffect(pick?.cancelArmed == true ? 0.94 : 1)
                    .animation(NoopMotion.finger, value: pick?.cancelArmed)
                // Held, the amount above the glass says it all; a tapped pick (VoiceOver) keeps the size buttons.
                if let pick, !pick.hold { sizeColumn(pick) }
            }
            .frame(width: Self.dial, height: Self.dial)
            if let pick {
                pickerReadout(pick)
            }
        }
        .frame(maxWidth: .infinity)
        .coordinateSpace(.named(Self.pickSpace))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
    }

    /// The usual drinks, the details, the hint and the streak; the picker's readout stands in for them while held.
    private func cards(_ day: HydrationDay) -> some View {
        VStack(spacing: NoopSpace.cardGap) {
            usualsRow(day)
                .padding(.bottom, NoopSpace.sectionGap - NoopSpace.cardGap)
            detailsCard(day)
            if Self.demo == nil { WaterHealthHintCard(importedWeekMl: day.importedWeekMl) }
            if let streak = streakShown { streakCard(streak) }
        }
        .frame(maxWidth: .infinity)
    }

    /// The answer first: what you drank, what is left of the goal, how the day is going, and what to do now.
    private func hero(_ day: HydrationDay, _ status: HydrationEngine.Status) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xxs) {
            HStack(alignment: .center, spacing: NoopSpace.xs) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text((day.totalMl / 1000).formatted(.number.precision(.fractionLength(0...2))))
                        .noopCardFont(.outfit200(56)).tracking(-1.8).monospacedDigit()
                        .foregroundStyle(NoopCardInk(day.totalMl > 0 ? NoopHTMLColor.ink : NoopHTMLColor.faint))
                        .contentTransition(.numericText(value: day.totalMl))
                        // One line beside a long status pill: "0,00" dropped its last digit to a line of its own.
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .noopInGlow { waterFigure(day) }
                    Text("L").noopCardFont(.outfit(NoopType.body, weight: .light)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize()
                }
                Spacer(minLength: 0)
                pill(day, status).fixedSize()
            }
            // The 56 pt figure (a fixed size, it does not follow Text Size) has a 71 pt line with about 20 pt of
            // empty room over its digits: 12 pt of it leaves the layout, so the digits sit close under the title.
            .padding(.top, -NoopSpace.s)
            Text(subLine(day)).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .monospacedDigit().lineLimit(1)
            // The next step takes one line of room; a second line hangs into the space above the dial, so a
            // log that makes the step wrap never moves the glass under the finger.
            Text(verbatim: " ").noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
                .overlay(alignment: .topLeading) {
                    Text(nextStep(day, status)).noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, NoopSpace.xxs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heroFit = $0 }
        .accessibilityElement(children: .combine)
    }

    /// The same figure in dots, as high as the digits it stands for.
    private func waterFigure(_ day: HydrationDay) -> some View {
        NoopDotFigure(text: (day.totalMl / 1000).formatted(.number.precision(.fractionLength(0...2))), pitch: 6)
            .foregroundStyle(day.totalMl > 0 ? NoopHTMLColor.ink : NoopHTMLColor.copy)
            .padding(.vertical, 14)
    }

    /// The goal and what is left of it; just the goal on an empty day or once it is met.
    private func subLine(_ day: HydrationDay) -> String {
        let goal = (Double(day.need.totalML) / 1000).formatted(.number.precision(.fractionLength(1)))
        let left = Double(day.need.totalML) - day.totalMl
        guard day.totalMl > 0, left >= 50 else { return String(localized: "of \(goal) L today") }
        let rest = (left / 1000).formatted(.number.precision(.fractionLength(1)))
        return String(localized: "of \(goal) L · \(rest) L to go")
    }

    private func pill(_ day: HydrationDay, _ s: HydrationEngine.Status) -> some View {
        let behind = !s.goalMet && day.totalMl > 0 && s.deficitML > HydrationEngine.onPaceToleranceML
        let tint = behind ? NoopHTMLColor.warm : day.totalMl == 0 ? NoopHTMLColor.copy : NoopHTMLColor.blueLight
        return HStack(spacing: 7) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text(statusWord(day, s)).noopCardFont(.sans(NoopType.caption, weight: .bold)).lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, NoopSpace.s)
        .frame(height: 30)
        .background(tint.opacity(0.14), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private func statusWord(_ day: HydrationDay, _ s: HydrationEngine.Status) -> String {
        if s.goalMet { return String(localized: "Goal met") }
        if day.totalMl == 0 { return String(localized: "Day just started") }
        if s.deficitML > HydrationEngine.onPaceToleranceML {
            return String(localized: "\(Int((s.deficitML / 10).rounded() * 10)) ml behind")
        }
        return s.deficitML < -150 ? String(localized: "Ahead of pace") : String(localized: "On pace")
    }

    // MARK: Dial

    /// Where on the window (0…1) a share of the need is due: the inverse of the pace curve.
    private func position(ofShare share: Double, _ day: HydrationDay) -> Double {
        guard share > 0 else { return 0 }
        guard share < 1 else { return 1 }
        var x = 0.0
        while x < 1, HydrationEngine.paceShare(hour: day.window.start + x * day.window.length, window: day.window, shape: day.shape) < share {
            x += 0.002
        }
        return min(1, x)
    }

    private func nowPosition(_ day: HydrationDay) -> Double {
        min(1, max(0, (HydrationDay.hour(now) - day.window.start) / max(1, day.window.length)))
    }

    private func dial(_ day: HydrationDay, _ status: HydrationEngine.Status) -> some View {
        let reach = day.totalMl > 0 ? position(ofShare: day.totalMl / Double(max(1, day.need.totalML)), day) : 0
        let nowX = nowPosition(day), glows = theme == .glow
        let drinks = day.entries.map { (hour: HydrationDay.hour($0.loggedAt), kind: $0.kind) } + day.importedDrinks.map { (hour: $0.hour, kind: $0.kind) }
        let dots = drinks.map { (x: min(1, max(0, ($0.hour - day.window.start) / max(1, day.window.length))),
                                 color: NoopWaterTone.drink($0.kind)) }
        return ZStack {
            Canvas { ctx, size in
                if theme.outlines { return NoopOutlineDial.water(ctx, size, reach: reach, now: nowX, met: status.goalMet, drinks: dots, kit: theme.recipe) }
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                func point(_ x: Double, _ r: CGFloat) -> CGPoint {
                    let a = (-135 + 270 * x) * .pi / 180
                    return CGPoint(x: c.x + r * sin(a), y: c.y - r * cos(a))
                }
                for i in 0...56 {
                    let x = Double(i) / 56, hour = i % 4 == 0
                    let color: Color = x <= reach && day.totalMl > 0
                        ? (status.goalMet ? NoopHTMLColor.blueLight : NoopIntakeTone.water)
                        : x <= nowX ? NoopHTMLColor.warm.opacity(0.85) : glows ? NoopGlowColor.unlit : NoopWaterTone.tickIdle
                    var p = Path()
                    p.move(to: point(x, hour ? 136 : 139))
                    p.addLine(to: point(x, 150))
                    ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: glows ? 3 : 2, lineCap: .round))
                }
                for d in dots {
                    let p = point(d.x, 162)
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(d.color))
                }
                var n = Path()
                n.move(to: point(nowX, 134))
                n.addLine(to: point(nowX, 160))
                ctx.stroke(n, with: .color(glows ? NoopGlowColor.now : NoopHTMLColor.ink), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            dialLabel(String(localized: "now"), x: nowX, color: NoopHTMLColor.ink)
            if nowX > 0.1 { dialLabel(clock(day.window.start), x: 0, color: glows ? NoopHTMLColor.copy : NoopHTMLColor.faint) }
            if nowX < 0.9 { dialLabel(clock(day.window.end), x: 1, color: glows ? NoopHTMLColor.copy : NoopHTMLColor.faint) }
        }
        .accessibilityHidden(true)
    }

    private func dialLabel(_ text: String, x: Double, color: Color) -> some View {
        let a = (-135 + 270 * x) * .pi / 180, r = Self.dial / 2
        return Text(text)
            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).monospacedDigit()
            .foregroundStyle(color)
            .fixedSize()
            .position(x: r + r * sin(a), y: r - r * cos(a))
    }

    private func clock(_ hour: Double) -> String {
        let m = Int((hour * 60).rounded())
        let d = Calendar.current.date(bySettingHour: (m / 60) % 24, minute: m % 60, second: 0, of: now) ?? now
        return d.formatted(date: .omitted, time: .shortened)
    }

    // MARK: Glass

    private func glass(_ day: HydrationDay, _ status: HydrationEngine.Status) -> some View {
        let picking = pick != nil
        let level = picking ? 0.18 + 0.7 * Double(pick?.size ?? 2) / 4 : min(1, day.totalMl / Double(max(1, day.need.totalML)))
        let fresh = status.freshness
        let tint = pick.map { NoopWaterTone.drink($0.kind) }
        // Still at rest (11 Dec 2026: no clock runs while the page is only looked at). A drink pours in: the level
        // springs up and the surface sloshes once (`pours` turns the wave two full cycles, so its last frame is
        // the resting one), with a single ripple on its own short clock.
        return ZStack {
            Circle().fill(NoopEmptyGlass(center: UnitPoint(x: 0.5, y: 0.35), startRadius: 0, endRadius: Self.orb * 0.6))
            ZStack {
                if let tint {
                    LinearGradient(colors: [tint, tint.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                } else {
                    waterGradient(NoopWaterTone.fresh).opacity(fresh == .fresh ? 1 : 0)
                    waterGradient(NoopWaterTone.dull).opacity(fresh == .dull ? 1 : 0)
                    waterGradient(NoopWaterTone.murky).opacity(fresh == .murky ? 1 : 0)
                    LinearGradient(colors: [NoopHTMLColor.warm.opacity(0.22), .clear], startPoint: .bottom, endPoint: .center)
                        .opacity(fresh == .murky ? 1 : 0)
                }
            }
            .mask(WaterSurface(level: level, phase: Double(pours) * 4 * .pi, swell: Self.swell))
            .noopAnimation(Self.pour, value: pours)
            .animation(NoopMotion.grow, value: fresh)
            .noopAnimation(NoopMotion.grow, value: level)
            if let rippleAt, !reduceMotion {
                NoopAnimatedTimeline(minimumInterval: 1 / 60) { tl in
                    ripple(since: tl.date.timeIntervalSince(rippleAt), level: level)
                }
            }
            Circle().fill(RadialGradient(colors: [Color.white.opacity(fresh == .fresh || picking ? 0.32 : fresh == .dull ? 0.16 : 0.06), .clear],
                                         center: UnitPoint(x: 0.34, y: 0.22), startRadius: 0, endRadius: Self.orb * 0.32))
                .allowsHitTesting(false)
            if level < 0.7 && !picking {
                Text("TAP").font(NoopHTMLFont.outfit(NoopType.eyebrow, weight: .medium)).noopCapsTracking(4)
                    .foregroundStyle(NoopHTMLColor.ink.opacity(0.55))
                    .frame(maxHeight: .infinity, alignment: .top).padding(.top, 30)
            }
        }
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .frame(width: Self.orb, height: Self.orb)
        // Past the goal the glass is overfull: a skin of water brims over the top of the rim.
        .overlay {
            if status.goalMet && !picking {
                Circle()
                    .trim(from: 0.6, to: 0.9)
                    .stroke(LinearGradient(colors: [NoopWaterTone.fresh[0].opacity(0.2), NoopWaterTone.fresh[0], NoopWaterTone.fresh[0].opacity(0.2)],
                                           startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .frame(width: Self.orb + 6, height: Self.orb + 6)
                    .shadow(color: NoopWaterTone.fresh[0].opacity(0.6), radius: 6)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .animation(NoopMotion.grow, value: status.goalMet)
        .shadow(color: NoopIntakeTone.water.opacity(status.goalMet ? 0.45 : fresh == .fresh ? 0.18 : 0), radius: 30, y: 12)
        .scaleEffect(pressStart != nil && !picking ? 0.97 : picking ? 1.03 : 1)
        .animation(NoopMotion.enterShort, value: pressStart != nil)
        .contentShape(Circle())
        .modifier(NoopOrbTouch(space: Self.pickSpace, fallback: orbGesture,
                               press: { pressStart = $0 ? Date() : nil },
                               tap: { if pick == nil { log(.water, ml: day.glassMl) } },
                               hold: { if pick == nil { beginPick(hold: true) } },
                               move: { movePick(to: $0, translation: $1) },
                               ended: { if $0 { endHold() } else { cancelPick() } }))
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Glass of water"))
        .accessibilityValue(String(localized: "\(Int(day.totalMl)) of \(day.need.totalML) millilitres"))
        .accessibilityHint(String(localized: "Double-tap to log \(day.glassMl) ml of water. For any other drink, use the Other drink action."))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { log(.water, ml: day.glassMl) }
        .accessibilityAction(named: Text("Other drink")) { beginPick(hold: false) }
    }

    private func waterGradient(_ c: [Color]) -> LinearGradient {
        LinearGradient(colors: c, startPoint: .top, endPoint: .bottom)
    }

    private func ripple(since dt: Double, level: Double) -> some View {
        let p = min(1, max(0, dt / 0.7))
        return Ellipse()
            .stroke(Color.white.opacity(0.55 * (1 - p)), lineWidth: 1.5)
            .frame(width: 60 + 140 * p, height: 12 + 22 * p)
            .position(x: Self.orb / 2, y: Self.orb * (1 - level))
            .opacity(dt < 0.7 ? 1 : 0)
            .allowsHitTesting(false)
    }

    // MARK: Next step, usuals, details

    /// What to do now, in one line under the figures.
    private func nextStep(_ day: HydrationDay, _ s: HydrationEngine.Status) -> String {
        let need = Double(max(1, day.need.totalML))
        func timeOf(_ ml: Double) -> String { clock(day.window.start + position(ofShare: ml / need, day) * day.window.length) }
        if s.goalMet { return String(localized: "Anything more is a bonus. No more reminders today.") }
        if day.totalMl == 0 {
            return HydrationDay.hour(now) < day.window.start ? String(localized: "A glass when you wake sets an easy pace.")
                                                            : String(localized: "A glass now sets an easy pace.")
        }
        if s.deficitML > HydrationEngine.onPaceToleranceML {
            let glasses = Int((s.deficitML / Double(max(1, day.glassMl))).rounded(.up))
            return glasses <= 1 ? String(localized: "One glass catches you up.") : String(localized: "About \(glasses) glasses bring it back.")
        }
        return String(localized: "Next glass around \(timeOf(day.totalMl + Double(day.glassMl))).")
    }

    /// The usual drinks, one tap each, free on the backdrop (not in a card). The row runs to
    /// the screen's edges, so a pill that does not fit slides in from the edge.
    private func usualsRow(_ day: HydrationDay) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: NoopSpace.xs) {
                ForEach(day.usuals) { u in
                    NoopChip(title: String(localized: "\(u.drink.name) \(u.ml) ml"), dot: NoopWaterTone.drink(u.drink), isOn: false, size: .medium) {
                        log(u.drink, ml: u.ml)
                    }
                    .fixedSize()
                }
            }
            .padding(.horizontal, NoopSpace.gutter)
        }
        .noopRowFade()
        .padding(.horizontal, -NoopSpace.gutter)
    }

    /// Today's drinks, the goal and the weather on one card, a row each. The card is the app's clear glass with no
    /// colour of its own, as the Heart sheet (the water-tinted glass read flat grey-teal);
    /// the colour is in what the rows show.
    private func detailsCard(_ day: HydrationDay) -> some View {
        VStack(spacing: 0) {
            drinksRow(day)
            Divider().overlay(NoopHTMLColor.border).padding(.leading, NoopSpace.cardPadding)
            goalRow(day)
            Divider().overlay(NoopHTMLColor.border).padding(.leading, NoopSpace.cardPadding)
            heatRow(day)
        }
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
    }

    /// One row of the details card: what it is over its line on the left, its value in its own colour on the
    /// right, and a chevron, as the Heart sheet's rows.
    private func detailRow<Value: View>(_ title: LocalizedStringKey, _ line: String, action: @escaping () -> Void,
                                        @ViewBuilder value: () -> Value) -> some View {
        Button(action: action) {
            HStack(spacing: NoopSpace.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    // Two lines when the goal's breakdown is long: it answers "why this goal?", never cut short.
                    Text(line).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: NoopSpace.xs)
                value()
                Image(systemName: "chevron.right").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold)).foregroundStyle(NoopHTMLColor.chevronDim)
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .padding(.vertical, NoopSpace.xs)
            .frame(minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    /// A row's value: the figure in Outfit, its unit small and grey after it.
    private func rowValue(_ figure: String, unit: LocalizedStringKey? = nil, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(figure).noopCardFont(.outfit(NoopType.title3, weight: .regular)).monospacedDigit()
                .foregroundStyle(color)
            if let unit { Text(unit).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy) }
        }
        .fixedSize()
    }

    /// Today's drinks: one dot in each drink's colour on the right.
    private func drinksRow(_ day: HydrationDay) -> some View {
        detailRow("Drinks today", drinksLine(day), action: { drinksOpen = true }) {
            HStack(spacing: NoopSpace.xxs) {
                ForEach(HydrationDrink.allCases.filter { k in day.entries.contains { $0.kind == k } || day.importedDrinks.contains { $0.kind == k } || (k == .water && day.importedRestMl >= 1) }) { k in
                    Circle().fill(NoopWaterTone.drink(k)).frame(width: 10, height: 10)
                }
            }
            .accessibilityHidden(true)
        }
    }

    // MARK: Goal

    private static func liters(_ ml: Int) -> String {
        (Double(ml) / 1000).formatted(.number.precision(.fractionLength(1)))
    }

    /// The goal and where it comes from.
    private func goalRow(_ day: HydrationDay) -> some View {
        let n = day.need
        func signed(_ ml: Int) -> String { ml < 0 ? "−\(-ml)" : "+\(ml)" }
        var parts = [n.ownBase ? String(localized: "your \(Self.liters(n.baseML)) L") : String(localized: "\(Self.liters(n.baseML)) L you")]
        if n.foodCreditML > 0 { parts.append(String(localized: "−\(n.foodCreditML) ml food")) }
        if abs(n.activityML) >= 50 { parts.append(String(localized: "\(signed(n.activityML)) ml activity")) }
        if abs(n.weatherML) >= 50 { parts.append(String(localized: "\(signed(n.weatherML)) ml weather")) }
        if n.workoutML > 0 { parts.append(String(localized: "+\(n.workoutML) ml workout")) }
        // A part never breaks inside ("−220 / ml activity"); the line wraps only at a separator.
        let line = parts.map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }.joined(separator: " · ")
        return detailRow("Goal", line, action: { ownBase = HydrationGoal.ownBaseML; goalOpen = true }) {
            rowValue(Self.liters(n.totalML), unit: "L", color: NoopIntakeTone.water)
                .contentTransition(.numericText(value: Double(n.totalML)))
        }
    }

    private var goalSheet: some View {
        let suggested = day?.need.workedBaseML ?? 0
        let shown = ownBase ?? suggested
        return VStack(alignment: .leading, spacing: NoopSpace.m) {
            Text("Your goal is what your body uses, plus what your activity this week and the weather add.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            NoopTabs(options: [("Suggested", false), ("Your own", true)], selection: Binding(
                get: { ownBase != nil },
                set: { own in ownBase = own ? (ownBase ?? suggested) : nil }))
            HStack {
                if ownBase != nil {
                    NoopIconButton(systemImage: "minus", label: "Less") { ownBase = max(HydrationEngine.ownBaseRange.lowerBound, shown - 100) }
                }
                Spacer()
                VStack(spacing: 2) {
                    Text("\(Self.liters(shown)) L").font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink).contentTransition(.numericText(value: Double(shown)))
                    Text(ownBase == nil ? "Base" : "Your base").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
                Spacer()
                if ownBase != nil {
                    NoopIconButton(systemImage: "plus", label: "More") { ownBase = min(HydrationEngine.ownBaseRange.upperBound, shown + 100) }
                }
            }
            .animation(NoopMotion.arrive, value: shown)
            Text(ownBase == nil
                 ? "\(Self.liters(suggested)) L is your food and drinks on a light day in mild weather, from your weight, age and sex. It comes from a study that measured the water 5,604 people use each day (Yamada et al., Science 2022). Water in the food you log counts toward it. If you log no food for a week, 20% is left to food and the goal drops by that much."
                 : "What you want to drink on a quiet day. Water in the food you log still counts toward it. Workouts and hot days add on top.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            if ownBase == nil, let extra = day?.need.workoutML, extra > 0 {
                Text("Today's workout adds \(extra) ml: about 1 ml for each calorie it burned past the first 200, up to 1 L a day. The activity in the days after leaves that part out, so it counts once.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.top, NoopSpace.s)
        .onChange(of: ownBase) { _, new in
            guard Self.demo == nil else { return }
            HydrationGoal.ownBaseML = new
            repo.noteHydrationChanged()
            Task { await reload() }
        }
        .noopSheetHeader { NoopSheetHeader(title: "Your goal") { goalOpen = false } }
        .background(NoopCanvasFill())
        .noopSheet()
    }

    // MARK: Hot days

    private func heatRow(_ day: HydrationDay) -> some View {
        let on = DayWeather.source != .off
        let high = on ? DayWeather.high(day: NoopCycleDay.day(for: now)) : nil
        let adds = day.need.weatherML >= 50
        let line: String = {
            guard on else { return String(localized: "Off") }
            guard high != nil else { return String(localized: "Waiting for today's weather") }
            return adds ? String(localized: "+\(day.need.weatherML) ml for the weather") : String(localized: "No extra water")
        }()
        // Today's high, warm when the heat adds water.
        // Under `--noop-water-demo` the sheet stays shut: it saves the weather source as soon as one is picked.
        return detailRow("Hot days", line, action: { if Self.demo == nil { heatOpen = true } }) {
            if let high {
                rowValue(high.formatted(.number.precision(.fractionLength(0))) + "°", color: adds ? NoopHTMLColor.warm : NoopHTMLColor.ink)
            }
        }
    }

    private var heatSheet: some View {
        NoopWeatherPlaceSheet(
            title: "Hot days",
            intro: "Warmer, more humid days and higher places raise your goal; cool, dry days lower it a little. The weather comes from Open-Meteo, once a day.",
            onClose: { heatOpen = false },
            onChange: { await heatChanged() })
    }

    /// Read today's high for the new source, then the goal everywhere.
    private func heatChanged() async {
        _ = await DayWeather.refresh()
        repo.noteHydrationChanged()
        await reload()
    }

    // MARK: Streak

    /// What the streak card draws: the run, the leg it is on (from its start to the chest), the last seven days.
    struct StreakShown: Equatable {
        var current: Int
        var legStart: Int
        var target: Int?
        var days: [HydrationHistoryDay]
    }

    private var streakShown: StreakShown? {
        if let demoStreak { return demoStreak }
        guard goals.streaksOn, let s = goals.waterStreak else { return nil }
        let leg = goals.waterLeg
        return StreakShown(current: s.current, legStart: leg?.legStart ?? 0, target: leg?.target, days: Array(goals.water.suffix(7)))
    }

    /// The water streak with its next chest, and the last seven days: filled when hit, a gold ring when
    /// perfect (never a glass behind). Only with Streaks on, as the rest of Goals and Streaks.
    private func streakCard(_ streak: StreakShown) -> some View {
        let done = streak.target == nil ? 0 : max(0, streak.current - streak.legStart)
        let span = streak.target.map { max(1, $0 - streak.legStart) } ?? 1
        let share = min(1, Double(done) / Double(span))
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                Image(systemName: "drop.fill").foregroundStyle(NoopCardInk(streak.current > 0 ? NoopIntakeTone.water : NoopHTMLColor.faint))
                Text(streak.current > 0 ? String(localized: "\(streak.current)-day water streak") : String(localized: "Hit your water to start a streak"))
                    .noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .contentTransition(.numericText(value: Double(streak.current)))
                Spacer()
                if let target = streak.target {
                    Text("Chest at \(target)")
                        .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).foregroundStyle(NoopHTMLColor.gold)
                }
            }
            // The leg's progress: drawn to the card's width, no size held in state.
            Canvas { ctx, size in
                let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2)
                ctx.fill(track, with: .color(NoopWaterTone.tickIdle))
                guard share > 0 else { return }
                let w = max(size.height, size.width * share)
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: w, height: size.height), cornerRadius: size.height / 2),
                         with: .color(NoopIntakeTone.water))
            }
            .frame(height: 4)
            .accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(streak.days, id: \.date) { d in
                    VStack(spacing: NoopSpace.xxs) {
                        dayDot(d)
                        Text(NoopWeekdayText.initial(of: d.date))
                            .noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(d.date.formatted(.dateTime.weekday(.wide))))
                    .accessibilityValue(Text(d.perfect ? "Perfect day" : d.hit ? "Hit" : "Not hit"))
                }
            }
        }
        .padding(NoopSpace.cardPadding)
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
    }

    private func dayDot(_ d: HydrationHistoryDay) -> some View {
        Circle()
            .fill(d.hit ? NoopIntakeTone.water : NoopWaterTone.tickIdle)
            .frame(width: 18, height: 18)
            .overlay(Circle().strokeBorder(NoopHTMLColor.gold, lineWidth: d.perfect ? 2 : 0).padding(-4))
            .frame(width: 26, height: 26)
    }

    private func drinksLine(_ day: HydrationDay) -> String {
        let n = day.entries.count + day.foodDrinks.count + day.importedDrinks.count
        let drinks = n == 0 ? String(localized: "No drinks yet") : n == 1 ? String(localized: "1 drink") : String(localized: "\(n) drinks")
        var parts = n > 0 || !day.showsImported ? [drinks] : []
        if day.showsImported {
            parts.append(String(localized: "\((day.importedMl / 1000).formatted(.number.precision(.fractionLength(1...2)))) L from Apple Health"))
        }
        if day.eatenMl >= 50 {
            parts.append(String(localized: "\((day.eatenMl / 1000).formatted(.number.precision(.fractionLength(1)))) L from food"))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Picker (hold and drag)

    /// iOS 17 only: this drag takes the finger from the page's scroll (`NoopOrbHold` does not).
    private var orbGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.pickSpace))
            .onChanged { v in
                if pressStart == nil {
                    pressStart = Date()
                    holdTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(320))
                        if !Task.isCancelled, pick == nil { beginPick(hold: true) }
                    }
                }
                if pick?.hold == true {
                    movePick(to: v.location, translation: v.translation)
                } else if hypot(v.translation.width, v.translation.height) > 12 {
                    holdTask?.cancel()
                }
            }
            .onEnded { v in
                holdTask?.cancel()
                let quick = Date().timeIntervalSince(pressStart ?? Date()) < 0.32
                pressStart = nil
                if pick?.hold == true {
                    endHold()
                } else if pick == nil, quick, hypot(v.translation.width, v.translation.height) < 12, let day {
                    log(.water, ml: day.glassMl)
                }
            }
    }

    /// The held finger moved: sideways is the drink, up is the size, over the X lets go of both.
    private func movePick(to location: CGPoint, translation: CGSize) {
        guard var p = pick, p.hold else { return }
        let last = Double(p.order.count - 1)
        if p.base == nil {
            p.base = translation; p.baseDrink = p.drink; p.baseSize = p.size
            (p.stepLeft, p.stepRight) = Self.steps(fingerX: location.x, width: pageWidth,
                                                   left: p.drink, right: Int(last) - p.drink)
        }
        let base = p.base ?? .zero
        let dx = translation.width - base.width
        // The arc follows the finger between drinks; the drink is the one nearest the centre.
        p.position = min(last, max(0, Double(p.baseDrink) + Double(dx / (dx < 0 ? p.stepLeft : p.stepRight))))
        p.drink = Int(p.position.rounded())
        p.cancelArmed = cancelFrame.insetBy(dx: -18, dy: -18).contains(location)
        // Heading down to the cancel target must not shrink the size on the way: below the glass the size
        // holds, so the amount read while the X is lit is still the one that was chosen.
        let nearCancel = cancelFrame != .zero && location.y > cancelFrame.minY - 110
        if !p.cancelArmed, !nearCancel {
            p.size = min(4, max(0, p.baseSize + Int(((base.height - translation.height) / 34).rounded())))
        }
        if p != pick { pick = p }
    }

    private func endHold() {
        guard let p = pick, p.hold else { return }
        if p.cancelArmed { cancelPick() } else { commitPick(p) }
    }

    private func beginPick(hold: Bool) {
        // The usual drink sits in the middle of the arc, at its usual size when that is one of its sizes.
        let order = day?.arcOrder ?? HydrationDrink.allCases
        let start = order.count / 2
        let usual = day?.usuals.first { $0.drink == order[start] }
        let size = usual.flatMap { u in order[start].sizes.firstIndex(of: u.ml) } ?? 2
        noopWithAnimation(NoopMotion.enter) {
            pick = Pick(drink: start, size: size, hold: hold, position: Double(start), order: order)
        }
        NoopHaptics.play(.add)
    }

    /// One drink's slide each way: the usual 46 pt when there is room, shorter when the drinks on that side
    /// would not fit between the finger and the screen edge (16 pt kept clear), never under 20 pt.
    static func steps(fingerX: CGFloat, width: CGFloat, left: Int, right: Int) -> (CGFloat, CGFloat) {
        guard width > 0 else { return (arcStep, arcStep) }
        let margin: CGFloat = 16
        func fit(_ room: CGFloat, _ count: Int) -> CGFloat {
            count > 0 ? min(arcStep, max(20, room / CGFloat(count))) : arcStep
        }
        return (fit(fingerX - margin, left), fit(width - margin - fingerX, right))
    }

    private func cancelPick() {
        noopWithAnimation(NoopMotion.enterShort) { pick = nil }
        NoopHaptics.play(.cancel)
    }

    private func commitPick(_ p: Pick) {
        noopWithAnimation(NoopMotion.enterShort) { pick = nil }
        log(p.kind, ml: p.ml)
    }

    /// Above the glass while picking: the drinks on an arc that scrolls under the finger, the chosen one centred
    /// and largest, and the amount. Rises into the header's space, so the glass never moves.
    private func pickerTop(_ p: Pick) -> some View {
        VStack(spacing: NoopSpace.xxs) {
            drinkArc(p)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(p.ml)").font(NoopHTMLFont.outfit200(54)).tracking(-1.2).monospacedDigit()
                    .contentTransition(.numericText(value: Double(p.ml)))
                Text("ml").font(NoopHTMLFont.outfit(NoopType.body, weight: .light)).foregroundStyle(NoopHTMLColor.copy)
            }
            .foregroundStyle(NoopHTMLColor.ink)
            .animation(NoopMotion.quick, value: p.ml)
        }
        .opacity(p.cancelArmed ? 0.35 : 1)
        .animation(NoopMotion.finger, value: p.cancelArmed)
        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
    }

    /// Each drink sits by its distance from the centre: the nearest is lifted and enlarged, the rest step down
    /// the curve, smaller and fainter, and fade out past the edges. Follows the finger between drinks.
    private func drinkArc(_ p: Pick) -> some View {
        let drinks = p.order
        // A tapped pick (VoiceOver, "Other drink") has no finger: it rests on the chosen drink.
        let centre = p.hold ? p.position : Double(p.drink)
        return ZStack {
            ForEach(Array(drinks.enumerated()), id: \.element) { i, d in
                let off = Double(i) - centre
                let lift = exp(-off * off / 0.8)
                Button { pick?.drink = i; pick?.position = Double(i); pick?.base = nil } label: {
                    NoopGlossDisc(symbol: NoopWaterTone.symbol(d), tint: NoopWaterTone.drink(d), size: 40)
                        .scaleEffect(0.72 + 0.68 * lift)
                        .shadow(color: NoopWaterTone.drink(d).opacity(0.55 * lift), radius: 14 * lift, y: 4)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(NoopHTMLPressStyle())
                .offset(x: CGFloat(off) * Self.arcStep, y: CGFloat(3.4 * off * off) - 6)
                .opacity(max(0, 1 - abs(off) / 4.6) * (0.45 + 0.55 * lift))
                .allowsHitTesting(abs(off) < 4)
                .accessibilityLabel(d.name)
                .accessibilityAddTraits(i == p.drink ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 84)
        .animation(p.hold ? nil : NoopMotion.finger, value: centre)
        .sensoryFeedback(.selection, trigger: p.drink)
    }

    private func sizeColumn(_ p: Pick) -> some View {
        // Rows of 44 pt side by side: a full touch each, none over its neighbour.
        VStack(spacing: 0) {
            ForEach(Array(p.kind.sizes.enumerated().reversed()), id: \.offset) { i, ml in
                Button { pick?.size = i; pick?.base = nil } label: {
                    Text("\(ml)").font(NoopHTMLFont.outfit(NoopType.footnote, weight: i == p.size ? .semibold : .regular)).monospacedDigit()
                        .foregroundStyle(i == p.size ? AnyShapeStyle(NoopHTMLColor.blueInk) : AnyShapeStyle(NoopQuietInk()))
                        .frame(width: 52, height: 32)
                        .background(i == p.size ? NoopHTMLColor.ink : .clear, in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                        .frame(height: 44)
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel(String(localized: "\(ml) millilitres"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .animation(NoopMotion.swap, value: p.size)
        .sensoryFeedback(.selection, trigger: p.size)
    }

    /// Below the glass while picking: what it is, what it counts for, and where to let go to log nothing.
    private func pickerReadout(_ p: Pick) -> some View {
        let d = p.kind
        let counts = Int((Double(p.ml) * d.factor).rounded())
        let note = d.factor == 0 ? String(localized: "Doesn't count as water · logged as alcohol")
            : d == .beer ? String(localized: "Counts \(counts) ml of water · alcohol makes your body lose the rest")
            : d == .coffee ? String(localized: "Counts \(counts) ml of water · starts your caffeine clock")
            : String(localized: "Counts \(counts) ml of water")
        return VStack(spacing: NoopSpace.xs) {
            Text(d.name).font(NoopHTMLFont.outfit(NoopType.title1, weight: .medium)).tracking(-0.6)
                .padding(.top, -NoopSpace.l)
                .foregroundStyle(p.cancelArmed ? NoopHTMLColor.faint : NoopWaterTone.drink(d))
                .contentTransition(.interpolate)
                .animation(NoopMotion.quick, value: d)
            Text(p.cancelArmed ? String(localized: "Let go to cancel") : note)
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
                .animation(NoopMotion.quick, value: p.cancelArmed)
            if p.hold {
                Text("Slide for the drink · up for more · let go to log")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                    .opacity(p.cancelArmed ? 0 : 1)
                cancelTarget(armed: p.cancelArmed)
                    .padding(.top, NoopSpace.s)
            } else {
                HStack(spacing: NoopSpace.s) {
                    NoopActionButton(title: "Cancel", variant: .secondary) { noopWithAnimation(NoopMotion.enterShort) { pick = nil } }
                    NoopActionButton(title: String(localized: "Log \(p.ml) ml")) { commitPick(p) }
                }
                .padding(.top, NoopSpace.s)
            }
        }
        .transition(.opacity)
    }

    /// Drag the held finger here and let go to log nothing, instead of logging and then undoing it.
    private func cancelTarget(armed: Bool) -> some View {
        ZStack {
            Image(systemName: "xmark")
                .font(.system(size: armed ? 24 : 18, weight: .semibold))
                .foregroundStyle(armed ? Color.white : NoopHTMLColor.copy)
                .frame(width: armed ? 72 : 56, height: armed ? 72 : 56)
                .background(armed ? AnyShapeStyle(NoopHTMLColor.red) : AnyShapeStyle(NoopThemeFill(part: .raised)), in: Circle())
                .overlay(Circle().strokeBorder(armed ? Color.clear : NoopHTMLColor.borderStrong))
                .shadow(color: NoopHTMLColor.red.opacity(armed ? 0.45 : 0), radius: 18, y: 6)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.pickSpace)) } action: { cancelFrame = $0 }
        }
        // Room for the armed size, so the text above never moves when it grows.
        .frame(height: 72)
        .animation(NoopMotion.finger, value: armed)
        .sensoryFeedback(.impact(weight: .light), trigger: armed)
        .accessibilityHidden(true)
    }

    // MARK: Logging

    /// A drink shows the moment it is tapped: the page's own day takes it, with the ripple and the haptic,
    /// and the store is written behind it. Before 2 Dec 2026 the page waited for the write and a full
    /// re-read of the day, 1 to 2 s on the phone.
    private func log(_ drink: HydrationDrink, ml: Int) {
        let mark = NoopPerf.begin("water.log")
        let wasMet = day.map { $0.status(at: now).goalMet } ?? false
        let id = UUID(), at = Date()
        now = at
        if var shown = day, ml > 0 {
            let entry = HydrationEntry(id: id, amountMl: ml, loggedAt: at, drink: drink.rawValue)
            unwritten.append(entry)
            shown.entries.append(entry)
            noopWithAnimation(Self.pour) { day = shown; pours += 1 }
            floodIfFirstGoal(shown)
        }
        rippleAt = at
        // The ripple's clock stops once it has spread; a second drink inside that time keeps its own.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.8))
            if rippleAt == at { rippleAt = nil }
        }
        let met = day.map { $0.status(at: now).goalMet } ?? false
        NoopHaptics.play(!wasMet && met ? .hydrated : .plop)
        NoopPerf.end("water.log", mark)
        // Sample values: the drink stays on the page only (`unwritten` keeps it through a reload).
        guard Self.demo == nil else { return }
        Task {
            // The write moves `hydrationSeq`, which reloads the day from the store.
            let logged = await repo.logDrink(drink, ml: ml, at: at, id: id)
            unwritten.removeAll { $0.id == id }
            showToast(String(localized: "Added \(ml) ml \(drink.name.lowercased())"), logged: logged)
        }
    }

    /// Takes a drink off the page's own day, ahead of the store.
    /// Drinks the page shows that the store has not written yet.
    @State private var unwritten: [HydrationEntry] = []

    private func removeShown(_ id: UUID) {
        guard var shown = day, shown.entries.contains(where: { $0.id == id }) else { return }
        shown.entries.removeAll { $0.id == id }
        noopWithAnimation(NoopMotion.grow) { day = shown }
    }

    private func reload() async {
        now = Date()
        var next = await NoopPerf.time("water.reload") { await repo.hydrationDay(sex: profile.sex) }
        if let demo = Self.demo {
            next = Self.sampleDay(demo, over: next, now: now)
            demoStreak = Self.sampleStreak(demo, now: now)
        }
        // A drink tapped while this read ran is not in it yet: it stays on the page.
        for entry in unwritten where !next.entries.contains(where: { $0.id == entry.id }) { next.entries.append(entry) }
        if next != day { noopWithAnimation(NoopMotion.grow) { day = next } }
        floodIfFirstGoal(next)
    }

    private static let floodDayKey = "noop.water.flood.day"

    /// The goal met for the first time today, here or anywhere else: the glass overflows and floods the page,
    /// once a day, so it stays a moment.
    private func floodIfFirstGoal(_ day: HydrationDay) {
        let today = NoopCycleDay.day(for: now)
        guard Self.demo == nil, day.status(at: now).goalMet, UserDefaults.standard.string(forKey: Self.floodDayKey) != today else { return }
        UserDefaults.standard.set(today, forKey: Self.floodDayKey)
        floodAt = Date()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(NoopWaterFlood.length))
            floodAt = nil
        }
    }

    /// The app's toast, with Undo when the drink can be taken back.
    private func showToast(_ text: String, logged: (entry: HydrationEntry?, side: [LogEntryRow])?) {
        let undo = logged.map { logged in
            NoopToastCenter.Action(title: String(localized: "Undo")) {
                // Gone from the page at once; the store follows and its change reloads the day.
                if let id = logged.entry?.id { removeShown(id) }
                Task { await repo.undoDrink(logged); await reload() }
            }
        }
        NoopToastCenter.shared.show(text, symbol: "drop.fill", tint: NoopHTMLColor.blueLight, actions: undo.map { [$0] } ?? [])
    }

    // MARK: Drinks today

    private var drinksSheet: some View {
        ScrollView {
            VStack(spacing: 0) {
                let entries = (day?.entries ?? []).reversed()
                ForEach(Array(entries.enumerated()), id: \.element.id) { i, e in
                    if i > 0 { Rectangle().fill(NoopHTMLColor.border).frame(height: 1) }
                    HStack(spacing: NoopSpace.s) {
                        NoopGlossDisc(symbol: NoopWaterTone.symbol(e.kind), tint: NoopWaterTone.drink(e.kind), size: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.kind.name).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            Text(e.loggedAt.formatted(date: .omitted, time: .shortened))
                                .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                        }
                        Spacer()
                        Text("\(e.amountMl) ml").font(NoopHTMLFont.outfit(NoopType.subhead)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                        NoopIconButton(systemImage: "xmark", label: String(localized: "Remove \(e.kind.name) at \(e.loggedAt.formatted(date: .omitted, time: .shortened))")) {
                            removeShown(e.id)
                            guard Self.demo == nil else { unwritten.removeAll { $0.id == e.id }; return }
                            Task {
                                let removed = await repo.deleteDrink(e)
                                await reload()
                                // After the delete has landed, so Undo never races it: the same drink, same id and
                                // time, and its timeline row as it was.
                                let undo = NoopToastCenter.Action(title: String(localized: "Undo")) {
                                    Task { await repo.restoreDrink(removed); await reload() }
                                }
                                NoopToastCenter.shared.show(String(localized: "Drink removed"), symbol: "drop.fill",
                                                            tint: NoopHTMLColor.blueLight, actions: [undo])
                            }
                        }
                    }
                    .padding(.horizontal, NoopSpace.cardPadding)
                    .frame(minHeight: 56)
                }
                // Drinks logged as food: removed or changed where they were logged.
                ForEach(day?.foodDrinks ?? []) { d in
                    if !(day?.entries.isEmpty ?? true) || d.id != day?.foodDrinks.first?.id {
                        Rectangle().fill(NoopHTMLColor.border).frame(height: 1)
                    }
                    keptRow(symbol: NoopWaterTone.symbol(d.kind), tint: NoopWaterTone.drink(d.kind), title: d.name,
                            line: d.at.map { String(localized: "\($0.formatted(date: .omitted, time: .shortened)) · in Nutrition") } ?? String(localized: "In Nutrition"),
                            ml: d.ml)
                }
                // Drinks other apps wrote to Apple Health, owned by those apps, so nothing to remove here.
                ForEach((day?.importedDrinks ?? []).reversed()) { d in
                    if !(day?.entries.isEmpty ?? true) || !(day?.foodDrinks.isEmpty ?? true) || d.id != day?.importedDrinks.last?.id {
                        Rectangle().fill(NoopHTMLColor.border).frame(height: 1)
                    }
                    keptRow(symbol: NoopWaterTone.symbol(d.kind), tint: NoopWaterTone.drink(d.kind), title: d.kind.name,
                            line: [d.at.formatted(date: .omitted, time: .shortened), d.app.isEmpty ? String(localized: "Apple Health") : d.app].joined(separator: " · "),
                            ml: d.ml)
                }
                // A day kept as a sum, from before each drink was read: one row.
                if let day, day.importedRestMl >= 1 {
                    if !day.entries.isEmpty || !day.foodDrinks.isEmpty || !day.importedDrinks.isEmpty {
                        Rectangle().fill(NoopHTMLColor.border).frame(height: 1)
                    }
                    keptRow(symbol: NoopWaterTone.symbol(.water), tint: NoopWaterTone.drink(.water), title: String(localized: "Apple Health"),
                            line: day.importedSources.isEmpty ? String(localized: "Other apps") : day.importedSources.formatted(.list(type: .and)),
                            ml: day.importedRestMl)
                }
                if (day?.entries.isEmpty ?? true) && (day?.foodDrinks.isEmpty ?? true) && !(day?.showsImported ?? false) {
                    Text("Nothing logged today yet.").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        .padding(NoopSpace.l)
                }
            }
            // A list of rows: the see-through card fill, not live glass (one glass per row would move on every scrolled frame).
            .background(NoopHTMLColor.card(sky: !reduceTransparency), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            if day?.entries.contains(where: { $0.kind == .beer || $0.kind == .wine }) == true {
                Text("Beer counts for half and wine for nothing: alcohol makes your body lose water.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, NoopSpace.l).padding(.top, NoopSpace.s)
            }
            if let day, day.eatenMl >= 50 {
                Text("Plus \((day.eatenMl / 1000).formatted(.number.precision(.fractionLength(1)))) L of water in what you ate today.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .padding(NoopSpace.l)
            }
        }
        .noopSheetHeader { NoopSheetHeader(title: "Drinks today") { drinksOpen = false } }
        .background(NoopCanvasFill())
        .noopSheet()
    }

    /// A drink row that is changed where it was logged: its disc, name and line, and the amount.
    private func keptRow(symbol: String, tint: Color, title: String, line: String, ml: Double) -> some View {
        HStack(spacing: NoopSpace.s) {
            NoopGlossDisc(symbol: symbol, tint: tint, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text(line).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
            }
            Spacer()
            Text("\(Int(ml.rounded())) ml").font(NoopHTMLFont.outfit(NoopType.subhead)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .frame(minHeight: 56)
    }
}

/// Reads water from Apple Health as the page comes into view, so a sip from a bottle's app (LARQ) shows without
/// waiting for the hourly wake. The page flags are read here, not in the page's body.
private struct WaterHealthRefresh: ViewModifier {
    @Environment(HealthKitBridge.self) private var health
    @Environment(\.noopPageHidden) private var pageHidden
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        // Keyed on the page alone: a return to the app runs the full pass, which reads water itself.
        content.task(id: pageHidden) {
            guard !pageHidden, scenePhase == .active, NoopWaterPage.demo == nil else { return }
            await health.refreshWater()
        }
    }
}

/// The notice for a wearer whose bottle app could write water to Apple Health (LARQ, 16 Dec 2026), shown while no
/// other app wrote water in 7 days or Aura has no Health access (`WaterHealthHint`). The bridge is read here, not
/// in the page's body.
private struct WaterHealthHintCard: View {
    let importedWeekMl: Double
    @Environment(HealthKitBridge.self) private var health
    @Environment(\.openURL) private var openURL
    @State private var dismissedAt = UserDefaults.standard.object(forKey: WaterHealthHint.dismissedKey) as? Date

    var body: some View {
        if WaterHealthHint.shows(healthUsable: health.auth != .unavailable && health.auth != .entitlementMissing,
                                 healthConnected: health.auth == .authorized, importedWeekMl: importedWeekMl,
                                 dismissedAt: dismissedAt, now: Date()) {
            NoopNoticeCard(tint: NoopIntakeTone.water, title: "Using a smart bottle?",
                           message: "Turn on Apple Health in the bottle's app.",
                           decline: "Hide", accept: "Open",
                           onDecline: {
                               NoopHaptics.play(.cancel)
                               let now = Date()
                               UserDefaults.standard.set(now, forKey: WaterHealthHint.dismissedKey)
                               noopWithAnimation(NoopMotion.fade) { dismissedAt = now }
                           },
                           onAccept: open) {
                Image(systemName: "waterbottle.fill").font(.system(size: 15, weight: .semibold))
            }
        }
    }

    /// Never asked: Aura asks for Health, Water read with it. Otherwise the Health app, where Aura's access and the
    /// bottle app's sharing are both set.
    private func open() {
        if health.auth == .unknown {
            // As Settings' connect: a granted ask runs the first pass, which brings the water in.
            Task {
                await health.requestAuthorization()
                if health.auth == .authorized { _ = await health.sync() }
            }
        } else if let url = URL(string: "x-apple-health://") {
            openURL(url)
        }
    }
}

/// The `--noop-water-demo` samples; never called without the argument.
extension NoopWaterPage {
    /// The real day's goal, window and usual glass with sample drinks: none (`empty`), one glass 40 minutes ago
    /// (`one`), half the goal (`half`) or just past it (`goal`), spread from the start of the day to now.
    static func sampleDay(_ state: String, over real: HydrationDay, now: Date) -> HydrationDay {
        var d = real
        d.entries = []
        d.importedMl = 0
        d.importedSources = []
        d.importedDrinks = []
        d.foodMl = 0
        d.foodDrinks = []
        if d.usuals.isEmpty {
            d.usuals = [.init(drink: .coffee, ml: 240), .init(drink: .sparkling, ml: 500), .init(drink: .tea, ml: 300)]
        }
        switch state {
        case "one":
            d.entries = [HydrationEntry(amountMl: d.glassMl, loggedAt: now.addingTimeInterval(-40 * 60))]
        case "half", "goal":
            let share = state == "goal" ? 1.05 : 0.5
            d.foodMl = 350
            let round: [(HydrationDrink, Int)] = [(.water, d.glassMl), (.coffee, 240), (.water, d.glassMl), (.sparkling, 500), (.tea, 300)]
            while d.totalMl < share * Double(d.need.totalML), d.entries.count < 30 {
                let (drink, ml) = round[d.entries.count % round.count]
                d.entries.append(HydrationEntry(amountMl: ml, loggedAt: now, drink: drink.rawValue))
            }
            let start = min(now.addingTimeInterval(-3600), NoopCycleDay.dayStart(for: now).addingTimeInterval(d.window.start * 3600))
            let span = now.timeIntervalSince(start)
            for i in d.entries.indices {
                d.entries[i].loggedAt = start.addingTimeInterval(span * Double(i + 1) / Double(d.entries.count + 1))
            }
        default:
            break
        }
        return d
    }

    /// A sample streak that matches the state: none yet, one day, halfway up a leg, a long run with perfect days.
    static func sampleStreak(_ state: String, now: Date) -> StreakShown {
        let (current, legStart, target, hits, perfect): (Int, Int, Int, Int, Int) = switch state {
        case "one": (1, 0, 3, 1, 0)
        case "half": (4, 3, 7, 4, 1)
        case "goal": (12, 7, 14, 7, 3)
        default: (0, 0, 3, 0, 0)
        }
        let today = Calendar.current.startOfDay(for: now)
        let days = (0..<7).map { i -> HydrationHistoryDay in
            let hit = i >= 7 - hits
            return HydrationHistoryDay(date: Calendar.current.date(byAdding: .day, value: i - 6, to: today) ?? today,
                                       totalMl: hit ? 2600 : 900, needMl: 2500, logged: true, perfect: hit && i >= 7 - perfect)
        }
        return StreakShown(current: current, legStart: legStart, target: target, days: days)
    }
}

/// The water page's backdrop (11 Dec 2026): a glow of the water's colour behind the glass, and a tide that rises
/// up the page as the day's water nears the goal. Its colour follows the water: cyan while fresh, greyer as it goes
/// stale. Drawn still; it moves only with the drink that changed it, in that drink's own animation.
struct NoopWaterField: View, Equatable {
    /// The day's water as a share of the goal, 0…1.
    let progress: Double
    let freshness: HydrationEngine.Freshness
    let met: Bool

    var body: some View {
        let tone = met || freshness == .fresh ? NoopIntakeTone.water : freshness == .dull ? NoopWaterTone.dull[0] : NoopWaterTone.murky[0]
        ZStack {
            // Strongest behind the glass, where no card sits on it.
            RadialGradient(colors: [tone.opacity(0.26), tone.opacity(0)], center: UnitPoint(x: 0.5, y: 0.36),
                           startRadius: 0, endRadius: 340)
            // The tide: a quarter of the page on an empty day, the whole page at the goal; faint, so the cards read.
            LinearGradient(colors: [tone.opacity(0), tone.opacity(0.07), tone.opacity(0.16)], startPoint: .top, endPoint: .bottom)
                .scaleEffect(x: 1, y: 0.25 + 0.75 * progress, anchor: .bottom)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The water's shape inside the glass: a gentle wave at `level` (0…1 of the height) and everything below it.
/// Level and phase animate together. With a `swell`, moving the phase by 4π sloshes the surface once: the waves
/// stand `swell` points higher halfway through and are back to `amplitude` at the end, where the shape matches the
/// start exactly, so an animated pour ends on the resting frame.
struct WaterSurface: Shape {
    var level: Double
    var phase: Double
    var amplitude: CGFloat = 3.5
    var swell: CGFloat = 0

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(level, phase) }
        set { level = newValue.first; phase = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let y0 = rect.maxY - rect.height * level
        let amp: CGFloat = level <= 0 ? 0 : amplitude + swell * CGFloat(abs(sin(phase / 4)))
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for i in 0...48 {
            let x = rect.minX + rect.width * CGFloat(i) / 48
            p.addLine(to: CGPoint(x: x, y: y0 + amp * sin(CGFloat(i) / 48 * .pi * 4 + phase)))
        }
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// The goal's flood: water pours up from the bottom of the page past the glass, bubbles at its height for a
/// moment, then drains away. With Reduce Motion, a blue wash fades in and out instead.
struct NoopWaterFlood: View {
    let start: Date
    let reduceMotion: Bool

    static let length: Double = 2.8
    private static let rise = 0.55, hold = 1.5

    /// The Reduce Motion wash, faded up and back down over the flood's length without a frame clock.
    @State private var washUp = false

    var body: some View {
        Group {
            if reduceMotion {
                NoopWaterTone.fresh[1].opacity(washUp ? 0.28 : 0)
                    .onAppear {
                        withAnimation(.easeInOut(duration: Self.length / 2)) { washUp = true }
                        withAnimation(.easeInOut(duration: Self.length / 2).delay(Self.length / 2)) { washUp = false }
                    }
            } else {
                NoopAnimatedTimeline(minimumInterval: 1 / 60) { tl in
                    let t = tl.date.timeIntervalSince(start)
                    GeometryReader { geo in
                        let level = Self.level(t)
                        ZStack {
                            LinearGradient(colors: [NoopWaterTone.fresh[0].opacity(0.9), NoopWaterTone.fresh[2].opacity(0.95)],
                                           startPoint: .top, endPoint: .bottom)
                            bubbles(t, size: geo.size, level: level)
                        }
                        .mask(WaterSurface(level: level, phase: t * 5, amplitude: 10))
                        .overlay {
                            // A bright crest riding the surface.
                            WaterSurface(level: level, phase: t * 5, amplitude: 10)
                                .stroke(Color.white.opacity(0.45), lineWidth: 2)
                        }
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Up fast with a little overshoot, a slow swell while it holds, then down.
    static func level(_ t: Double) -> Double {
        let top = 0.36
        if t < rise {
            let p = t / rise
            return top * (1 - pow(1 - p, 3)) * (1 + 0.08 * sin(p * .pi))
        }
        if t < hold { return top + 0.012 * sin((t - rise) * 6) }
        let p = min(1, (t - hold) / (length - hold))
        return top * (1 - p * p)
    }

    private func bubbles(_ t: Double, size: CGSize, level: Double) -> some View {
        let spots: [(x: CGFloat, r: CGFloat, delay: Double)] = [(0.1, 6, 0), (0.24, 4, 0.3), (0.38, 8, 0.15), (0.55, 5, 0.45),
                                                                (0.68, 7, 0.1), (0.82, 4, 0.35), (0.92, 6, 0.2), (0.46, 3, 0.6)]
        let depth = size.height * level
        return ZStack {
            ForEach(spots.indices, id: \.self) { i in
                let s = spots[i], p = ((t + s.delay).truncatingRemainder(dividingBy: 1.2)) / 1.2
                Circle().fill(Color.white.opacity(0.5 * (1 - p)))
                    .frame(width: s.r, height: s.r)
                    .position(x: s.x * size.width, y: size.height - CGFloat(p) * depth)
            }
        }
    }
}

/// The glass under a finger: a tap, or a hold that then follows the finger. A finger that moves before the hold
/// belongs to the page, which scrolls (24 Dec 2026; an immediate drag took every scroll that began on the glass).
private struct NoopOrbTouch<Fallback: Gesture>: ViewModifier {
    /// The named space the finger's place is told in.
    let space: String
    let fallback: Fallback
    let press: (Bool) -> Void
    let tap: () -> Void
    let hold: () -> Void
    let move: (CGPoint, CGSize) -> Void
    /// False when the system took the touch away.
    let ended: (Bool) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(NoopOrbHold(space: space, press: press, tap: tap, hold: hold, move: move, ended: ended))
        } else {
            content.gesture(fallback)
        }
    }
}

@available(iOS 18.0, *)
private struct NoopOrbHold: UIGestureRecognizerRepresentable {
    let space: String
    let press: (Bool) -> Void
    let tap: () -> Void
    let hold: () -> Void
    let move: (CGPoint, CGSize) -> Void
    let ended: (Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> NoopTapOrHoldRecognizer {
        let g = NoopTapOrHoldRecognizer()
        g.minimumPressDuration = 0.32
        g.allowableMovement = NoopTapOrHoldRecognizer.slack
        return g
    }

    func updateUIGestureRecognizer(_ g: NoopTapOrHoldRecognizer, context: Context) {
        g.onPress = press
        g.onTap = tap
    }

    func handleUIGestureRecognizerAction(_ g: NoopTapOrHoldRecognizer, context: Context) {
        let at = context.converter.location(in: .named(space))
        switch g.state {
        case .began: hold()
        // The pick measures from its own first move, so the place itself serves as the travel.
        case .changed: move(at, CGSize(width: at.x, height: at.y))
        case .ended: ended(true)
        case .cancelled: ended(false)
        default: break
        }
    }
}

/// The system's long press, which also tells when the finger is down and when it left before the hold: a tap.
private final class NoopTapOrHoldRecognizer: UILongPressGestureRecognizer {
    static let slack: CGFloat = 12
    var onPress: (Bool) -> Void = { _ in }
    var onTap: () -> Void = {}
    private var start: CGPoint?

    private var travel: CGFloat {
        guard let start else { return .infinity }
        let at = location(in: nil)
        return hypot(at.x - start.x, at.y - start.y)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard numberOfTouches == 1 else { return }
        start = location(in: nil)
        onPress(true)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        // The page's scroll takes over at about 10 pt; the glass lets go just before.
        if state == .possible || state == .failed, travel > 8 { onPress(false) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        let tapped = state == .possible && travel < Self.slack
        super.touchesEnded(touches, with: event)
        if tapped { onTap() }
    }

    override func reset() {
        super.reset()
        start = nil
        onPress(false)
    }
}
