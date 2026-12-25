import SwiftUI
import WhoopStore
import StrandAnalytics
import StrandFitness

/// Today's water on Today, in four styles that share the water screen's look: a pill, the glass, the day
/// line and the tide. Each reads the same `HydrationDay` the water screen reads, logs the usual glass in
/// one tap, and opens the water screen otherwise. The water is drawn still: Today stays free of
/// animations that never stop, which cost battery (Known bugs, 11-07).
enum NoopWaterSlotStyle: String, CaseIterable {
    case pill = "water-pill", glass = "water-glass", line = "water-line", tide = "water-tide"

    var section: NoopPageSection {
        switch self {
        case .glass:
            NoopPageSection(id: rawValue, title: "Water",
                            detail: String(localized: "Your glass for today, one tap for your usual. Three more water styles in Add."), topic: .food, look: "water")
        case .pill:
            NoopPageSection(id: rawValue, title: "Water · Pill", detail: String(localized: "Half width: a small glass, tap it for a glass"),
                            topic: .food, onByDefault: false, half: true, look: "water")
        case .line:
            NoopPageSection(id: rawValue, title: "Water · Day line", detail: String(localized: "Your water as it went, against the pace"),
                            topic: .food, onByDefault: false, look: "water")
        case .tide:
            NoopPageSection(id: rawValue, title: "Water · Tide", detail: String(localized: "The card is the glass, filling through the day"),
                            topic: .food, onByDefault: false, look: "water")
        }
    }
}

struct NoopWaterSlot: View {
    let style: NoopWaterSlotStyle
    var navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @Environment(\.noopGlow) private var glow
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopNeon) private var neon
    private let goals = NoopGoalsStore.shared
    @State private var day: HydrationDay?
    /// The day the glass belongs to. It turns over at the usual wake or when the night lands, not on a log,
    /// so a card kept open overnight showed yesterday's water until a drink was logged.
    @State private var cycleDay = NoopCycleDay.day()

    var body: some View {
        NoopSectionClock(.everyMinute) { tl in
            Group {
                if let day {
                    slot(Reading(day: day, now: tl.date))
                } else {
                    Color.clear.frame(height: style == .pill ? NoopSlotPill.height : 120)
                }
            }
            .onChange(of: NoopCycleDay.day(for: tl.date), initial: true) { _, now in
                if now != cycleDay { cycleDay = now }
            }
        }
        .task(id: "\(repo.hydrationSeq)|\(cycleDay)") { day = await repo.hydrationDay(sex: profile.sex) }
    }

    @ViewBuilder
    private func slot(_ r: Reading) -> some View {
        switch style {
        case .pill: pill(r)
        case .glass: glassCard(r).noopCardGap()
        case .line: lineCard(r).noopCardGap()
        case .tide: tideCard(r).noopCardGap()
        }
    }

    // MARK: - What the slots say

    struct Reading {
        let day: HydrationDay
        let now: Date
        let status: HydrationEngine.Status

        init(day: HydrationDay, now: Date) {
            self.day = day
            self.now = now
            status = day.status(at: now)
        }

        var total: Double { day.totalMl }
        var need: Double { Double(max(1, day.need.totalML)) }
        var empty: Bool { total <= 0 }
        var met: Bool { status.goalMet }
        var behind: Bool { !met && !empty && status.deficitML > HydrationEngine.onPaceToleranceML }
        var fraction: Double { min(1, total / need) }
        var freshness: HydrationEngine.Freshness { empty ? .fresh : status.freshness }
        var behindMl: Int { Int((status.deficitML / 10).rounded()) * 10 }
        var glassesBack: Int { Int((status.deficitML / Double(max(1, day.glassMl))).rounded(.up)) }

        var litres: String { (total / 1000).formatted(.number.precision(.fractionLength(0...2))) }
        var goalLitres: String { (need / 1000).formatted(.number.precision(.fractionLength(1))) }

        var status1: String {
            if empty { return String(localized: "Day just started") }
            if met { return String(localized: "Goal met") }
            if behind { return String(localized: "\(behindMl) ml behind") }
            return String(localized: "On pace")
        }

        var hint: String {
            if empty { return String(localized: "A glass now sets an easy pace") }
            if met { return String(localized: "A bonus from here") }
            if freshness == .murky { return String(localized: "Going stale · about \(glassesBack) glasses back") }
            if behind { return String(localized: "One glass catches you up") }
            guard let next = nextGlass else { return String(localized: "Fresh to bedtime") }
            return String(localized: "Next glass around \(next.formatted(date: .omitted, time: .shortened))")
        }

        var tideLine: String {
            if empty { return String(localized: "An empty glass. The first one sets the pace.") }
            if met { return String(localized: "Full, and brimming over.") }
            if freshness == .murky { return String(localized: "Going stale. About \(glassesBack) glasses bring it back.") }
            if behind { return String(localized: "A little behind. One glass catches you up.") }
            return String(localized: "Fresh and on time.")
        }

        /// When a glass is due if nothing more is drunk: the moment it would be a glass behind.
        var nextGlass: Date? {
            HydrationEngine.reminderHours(totalML: total, needML: day.need.totalML, hour: HydrationDay.hour(now),
                                          window: day.window, shape: day.shape, glassML: Double(day.glassMl)).first
                .map { NoopCycleDay.dayStart(for: now).addingTimeInterval($0 * 3600) }
        }

        var statusInk: Color { behind ? NoopHTMLColor.warm : empty ? NoopHTMLColor.copy : NoopHTMLColor.blueLight }
        var waterInk: Color {
            met ? NoopHTMLColor.blueLight : freshness == .murky ? NoopWaterTone.murky[0] : freshness == .dull ? NoopWaterTone.dull[0] : NoopWaterTone.fresh[0]
        }
    }

    /// A glass shows the moment it is tapped, as on the Water page: the tile's own day takes it, and the
    /// store is written behind it. The write moves `hydrationSeq`, which reloads the day from the store.
    private func log(_ r: Reading) {
        let id = UUID(), at = Date()
        var shown = r.day
        shown.entries.append(HydrationEntry(id: id, amountMl: r.day.glassMl, loggedAt: at, drink: HydrationDrink.water.rawValue))
        NoopHaptics.play(!r.met && shown.status(at: at).goalMet ? .hydrated : .plop)
        noopWithAnimation(NoopMotion.grow) { day = shown }
        Task { _ = await repo.logDrink(.water, ml: r.day.glassMl, at: at, id: id) }
    }

    private func open() {
        NoopHaptics.play(.tick)
        navigation.push(.hydration)
    }

    // MARK: - Pill

    @ViewBuilder private func pill(_ r: Reading) -> some View {
        if neon != nil { neonTile(r) } else { plainPill(r) }
    }

    /// In Neon: the drop's tile opens Water, and the glass at its foot logs.
    private func neonTile(_ r: Reading) -> some View {
        Button(action: open) {
            NoopNeonTile(title: String(localized: "Water"), figure: String(localized: "\(r.litres) L"), topic: .water,
                         word: r.behind || r.met ? r.status1 : String(localized: "of \(r.goalLitres) L"), keepsFoot: 44)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(String(localized: "Water, \(r.litres) of \(r.goalLitres) litres, \(r.status1)"))
        .overlay(alignment: .bottomTrailing) {
            Button { log(r) } label: {
                Image(systemName: "plus").font(.system(size: 15, weight: .bold)).foregroundStyle(Color(hex: 0x0A2A40))
                    .frame(width: 32, height: 32).background(.white, in: Circle())
                    .frame(width: 44, height: 44).contentShape(Circle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityLabel(String(localized: "Log \(r.day.glassMl) ml of water"))
            .padding(8)
        }
    }

    private func plainPill(_ r: Reading) -> some View {
        HStack(spacing: 8) {
            // The glass logs, as on the water screen; the rest opens it.
            Button { log(r) } label: {
                NoopWaterMiniGlass(reading: r, size: 36)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "plus")
                            .font(.system(size: 8, weight: .black))
                            .foregroundStyle(Color(hex: 0x0A0C0B))
                            .frame(width: 14, height: 14)
                            .background(NoopHTMLColor.blueLight, in: Circle())
                            .offset(x: 3, y: 3)
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityLabel(String(localized: "Log \(r.day.glassMl) ml of water"))
            Button(action: open) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(r.litres) L")
                        .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(r.empty ? NoopHTMLColor.faint : NoopHTMLColor.ink)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(r.behind ? r.status1 : r.met ? r.status1 : String(localized: "of \(r.goalLitres) L"))
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(r.behind ? NoopHTMLColor.warm : NoopHTMLColor.copy)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityLabel(String(localized: "Water, \(r.litres) of \(r.goalLitres) litres, \(r.status1)"))
        }
        .padding(.leading, 5).padding(.trailing, 13)
        .padding(.leading, glow == nil ? 0 : 7)
        .frame(maxWidth: .infinity, minHeight: glow == nil ? NoopSlotPill.height : outline ? NoopSlotPill.outlineHeight : NoopSlotPill.glowHeight)
        .noopCardGround(Capsule().fill(LinearGradient(colors: [Color.white.opacity(0.075), Color.white.opacity(0.045)],
                                                      startPoint: .top, endPoint: .bottom)))
        .noopCardRim(Capsule().strokeBorder(r.met ? NoopHTMLColor.blueLight.opacity(0.55) : NoopHTMLColor.borderStrong,
                                        lineWidth: r.met ? 1 : 0.5))
    }

    // MARK: - Glass

    private func glassCard(_ r: Reading) -> some View {
        HStack(spacing: NoopSpace.m) {
            Button { log(r) } label: {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.08), lineWidth: 3)
                    Circle().trim(from: 0, to: HydrationEngine.paceShare(hour: HydrationDay.hour(r.now), window: r.day.window, shape: r.day.shape))
                        .stroke(NoopHTMLColor.warm.opacity(0.85), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Circle().trim(from: 0, to: r.fraction)
                        .stroke(r.waterInk, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    NoopWaterMiniGlass(reading: r, size: 96)
                }
                .frame(width: 116, height: 116)
                .contentShape(Circle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityLabel(String(localized: "Log \(r.day.glassMl) ml of water"))
            Button(action: open) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("WATER").noopCardFont(.sans(NoopType.eyebrow, weight: .bold)).noopCapsTracking(1.6)
                            .foregroundStyle(.noopCardFaint)
                        Spacer()
                        if goals.streaksOn, let s = goals.waterStreak, s.current > 0 {
                            Label("\(s.current) days", systemImage: "drop.fill")
                                .noopCardFont(.sans(NoopType.eyebrow, weight: .bold))
                                .foregroundStyle(NoopHTMLColor.blueLight)
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(r.litres)
                            .noopCardFont(.outfit(NoopType.title1, weight: .light))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(r.empty ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                        Text("of \(r.goalLitres) L").noopCardFont(.outfit(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    }
                    .padding(.top, 2)
                    Text(r.status1).noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(r.statusInk)
                        .padding(.top, 4)
                    Text(r.hint).noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint(String(localized: "Opens Water"))
        }
        .padding(NoopSpace.cardPadding)
        .modifier(NoopPremiumSurface(tint: NoopIntakeTone.water))
    }

    // MARK: - Day line

    private func lineCard(_ r: Reading) -> some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                HStack(spacing: NoopSpace.xs) {
                    Image(systemName: "drop.fill").foregroundStyle(r.waterInk)
                    (Text(r.litres).foregroundStyle(r.empty ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                     + Text(" of \(r.goalLitres) L").font(neon == nil ? NoopHTMLFont.outfit(NoopType.caption) : .subheadline).foregroundStyle(NoopHTMLColor.copy))
                        .noopCardFont(.outfit(NoopType.subhead, weight: .medium))
                        .monospacedDigit()
                    Spacer(minLength: 4)
                    Text(r.status1)
                        .noopCardFont(.sans(NoopType.eyebrow, weight: .bold))
                        .foregroundStyle(r.statusInk)
                        .padding(.horizontal, 10).frame(height: 26)
                        .background((r.behind ? NoopHTMLColor.warm : NoopHTMLColor.blueLight).opacity(0.14), in: Capsule())
                }
                .lineLimit(1)
                NoopWaterDayLine(reading: r).frame(height: 84)
                HStack {
                    Text(clock(r.day.window.start, r.now))
                    Spacer()
                    Text(r.hint).foregroundStyle(NoopHTMLColor.copy)
                    Spacer()
                    Text(clock(r.day.window.end, r.now))
                }
                .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold))
                .foregroundStyle(.noopCardFaint)
                .lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(NoopSpace.cardPadding)
            .modifier(NoopPremiumSurface(tint: NoopIntakeTone.water))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Water, \(r.litres) of \(r.goalLitres) litres, \(r.status1). \(r.hint)"))
        .accessibilityHint(String(localized: "Opens Water"))
        .accessibilityAction(named: Text("Log \(r.day.glassMl) ml of water")) { log(r) }
    }

    private func clock(_ hour: Double, _ now: Date) -> String {
        NoopCycleDay.dayStart(for: now).addingTimeInterval(hour * 3600).formatted(date: .omitted, time: .shortened)
    }

    // MARK: - Tide

    private func tideCard(_ r: Reading) -> some View {
        // Met: past the top, so the wave's dips do not show the card behind.
        let level = r.met ? 1.06 : r.empty ? 0.06 : 0.1 + 0.82 * r.fraction
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(NoopEmptyGlass(center: UnitPoint(x: 0.3, y: 0.1), startRadius: 0, endRadius: 320))
            NoopWaterFill(freshness: r.met ? .fresh : r.freshness)
                .mask(WaterSurface(level: level, phase: 1.1, amplitude: 6))
                .animation(NoopMotion.grow, value: level)
            if r.met {
                LinearGradient(colors: [NoopHTMLColor.blueLight.opacity(0), NoopHTMLColor.blueLight, NoopHTMLColor.blueLight.opacity(0)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(height: 3)
                    .shadow(color: NoopHTMLColor.blueLight, radius: 8)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("WATER").noopCardFont(.sans(NoopType.eyebrow, weight: .bold)).noopCapsTracking(1.6)
                        .foregroundStyle(NoopHTMLColor.ink.opacity(0.7))
                    Spacer()
                    Text(r.now.formatted(date: .omitted, time: .shortened))
                        .noopCardFont(.sans(NoopType.eyebrow, weight: .bold)).foregroundStyle(NoopHTMLColor.ink.opacity(0.85))
                }
                (Text(r.litres) + Text(" of \(r.goalLitres) L").font(neon == nil ? NoopHTMLFont.outfit(NoopType.subhead) : .body).foregroundColor(NoopHTMLColor.ink.opacity(0.8)))
                    .noopCardFont(.outfit(54, weight: .ultraLight))
                    .monospacedDigit()
                    .foregroundStyle(r.empty ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 1)
                    .padding(.top, NoopSpace.xs)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(r.tideLine)
                    .font(NoopHTMLFont.serif(NoopType.subhead + 2))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
                    .padding(.top, NoopSpace.xs)
                Spacer(minLength: NoopSpace.s)
                HStack {
                    Spacer()
                    Button { log(r) } label: {
                        Label("\(r.day.glassMl) ml", systemImage: "plus")
                            .noopCardFont(.sans(NoopType.caption, weight: .bold))
                            .foregroundStyle(NoopHTMLColor.ink)
                            .padding(.horizontal, NoopSpace.m).frame(height: 44)
                            .background(Color.black.opacity(0.45), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityLabel(String(localized: "Log \(r.day.glassMl) ml of water"))
                }
            }
            .padding(.horizontal, 18).padding(.vertical, NoopSpace.m)
        }
        .frame(height: 212)
        .clipShape(RoundedRectangle(cornerRadius: NoopRadius.panel + 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel + 4, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
        .shadow(color: NoopIntakeTone.water.opacity(r.met ? 0.4 : 0), radius: 22, y: 10)
        .contentShape(RoundedRectangle(cornerRadius: NoopRadius.panel + 4, style: .continuous))
        .multilineTextAlignment(.leading)
        .noopPressableCard(open)
        .accessibilityLabel(String(localized: "Water, \(r.litres) of \(r.goalLitres) litres. \(r.tideLine)"))
        .accessibilityAction(named: Text("Log \(r.day.glassMl) ml of water")) { log(r) }
    }
}

// MARK: - Pieces

/// The water itself, in its freshness.
struct NoopWaterFill: View {
    let freshness: HydrationEngine.Freshness

    var body: some View {
        ZStack {
            LinearGradient(colors: NoopWaterTone.fresh, startPoint: .top, endPoint: .bottom).opacity(freshness == .fresh ? 1 : 0)
            LinearGradient(colors: NoopWaterTone.dull, startPoint: .top, endPoint: .bottom).opacity(freshness == .dull ? 1 : 0)
            LinearGradient(colors: NoopWaterTone.murky, startPoint: .top, endPoint: .bottom).opacity(freshness == .murky ? 1 : 0)
            LinearGradient(colors: [NoopHTMLColor.warm.opacity(0.22), .clear], startPoint: .bottom, endPoint: .center)
                .opacity(freshness == .murky ? 1 : 0)
        }
        .animation(NoopMotion.grow, value: freshness)
    }
}

/// The water screen's glass, small and still.
struct NoopWaterMiniGlass: View {
    let reading: NoopWaterSlot.Reading
    let size: CGFloat

    var body: some View {
        // Met: past the rim, so the wave's dips do not show the empty glass.
        let level = reading.empty ? 0 : reading.met ? 1.06 : max(0.08, reading.fraction)
        let fresh = reading.met ? HydrationEngine.Freshness.fresh : reading.freshness
        ZStack {
            Circle().fill(NoopEmptyGlass(center: UnitPoint(x: 0.5, y: 0.35), startRadius: 0, endRadius: size * 0.6))
            NoopWaterFill(freshness: fresh)
                .mask(WaterSurface(level: level, phase: 0.8, amplitude: max(1.5, size / 30)))
                .animation(NoopMotion.grow, value: level)
            Circle().fill(RadialGradient(colors: [Color.white.opacity(fresh == .fresh ? 0.32 : fresh == .dull ? 0.16 : 0.06), .clear],
                                         center: UnitPoint(x: 0.34, y: 0.22), startRadius: 0, endRadius: size * 0.34))
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .overlay {
            if reading.met {
                Circle().trim(from: 0.6, to: 0.9)
                    .stroke(NoopWaterTone.fresh[0], style: StrokeStyle(lineWidth: max(2, size / 24), lineCap: .round))
                    .shadow(color: NoopWaterTone.fresh[0].opacity(0.6), radius: 4)
                    .padding(-1)
            }
        }
        .shadow(color: NoopIntakeTone.water.opacity(reading.met ? 0.4 : fresh == .fresh && !reading.empty ? 0.16 : 0), radius: size / 5, y: size / 12)
        .accessibilityHidden(true)
    }
}

/// Today's water as it went, wake to bed: the dashed pace, your steps up with each drink, and now.
struct NoopWaterDayLine: View {
    let reading: NoopWaterSlot.Reading

    var body: some View {
        Canvas { ctx, size in
            let day = reading.day, w = day.window
            let need = reading.need, top = 1.12
            func x(_ h: Double) -> CGFloat { CGFloat(min(1, max(0, (h - w.start) / max(1, w.length)))) * size.width }
            func y(_ ml: Double) -> CGFloat { size.height - CGFloat(min(top, ml / need) / top) * size.height }

            var goal = Path()
            goal.move(to: CGPoint(x: 0, y: y(need)))
            goal.addLine(to: CGPoint(x: size.width, y: y(need)))
            ctx.stroke(goal, with: .color(.white.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))

            var pace = Path()
            pace.move(to: CGPoint(x: 0, y: size.height))
            for i in 1...56 {
                let h = w.start + w.length * Double(i) / 56
                pace.addLine(to: CGPoint(x: x(h), y: y(need * HydrationEngine.paceShare(hour: h, window: w, shape: day.shape))))
            }
            ctx.stroke(pace, with: .color(NoopHTMLColor.warm.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))

            // Food, and Apple Health water known only as a sum, have no time: they count from the start, so they only help.
            var cum = day.importedRestMl + day.foodMl
            var step = Path(), area = Path()
            step.move(to: CGPoint(x: 0, y: y(cum)))
            area.move(to: CGPoint(x: 0, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: y(cum)))
            var dots: [CGPoint] = []
            let drinks = day.entries.map { (hour: HydrationDay.hour($0.loggedAt), ml: $0.creditedMl) }
                + day.importedDrinks.map { (hour: $0.hour, ml: $0.ml) }
            for e in drinks.sorted(by: { $0.hour < $1.hour }) {
                let ex = x(e.hour)
                step.addLine(to: CGPoint(x: ex, y: y(cum))); area.addLine(to: CGPoint(x: ex, y: y(cum)))
                cum += e.ml
                step.addLine(to: CGPoint(x: ex, y: y(cum))); area.addLine(to: CGPoint(x: ex, y: y(cum)))
                dots.append(CGPoint(x: ex, y: y(cum)))
            }
            let nx = x(HydrationDay.hour(reading.now))
            step.addLine(to: CGPoint(x: nx, y: y(cum)))
            area.addLine(to: CGPoint(x: nx, y: y(cum)))
            area.addLine(to: CGPoint(x: nx, y: size.height))
            area.closeSubpath()
            ctx.fill(area, with: .color(reading.waterInk.opacity(0.28)))
            ctx.stroke(step, with: .color(reading.waterInk), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
            for d in dots {
                let r = CGRect(x: d.x - 3.2, y: d.y - 3.2, width: 6.4, height: 6.4)
                ctx.fill(Path(ellipseIn: r), with: .color(reading.waterInk))
                ctx.stroke(Path(ellipseIn: r), with: .color(NoopHTMLColor.card), lineWidth: 1.5)
            }
            var now = Path()
            now.move(to: CGPoint(x: nx, y: 0))
            now.addLine(to: CGPoint(x: nx, y: size.height))
            ctx.stroke(now, with: .color(NoopHTMLColor.ink.opacity(0.7)), lineWidth: 1.5)
        }
        .accessibilityHidden(true)
    }
}
