import Combine
import Foundation
import StrandAnalytics
import StrandDesign
import WhoopStore
import SwiftUI

struct NoopBreatheScreens: View {
    var navigation: NoopNavigation
    @Environment(AppModel.self) private var model
    private let session = NoopBreatheSession.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("noop.breathe.protocol") private var protocolID = NoopBreatheCatalog.defaultID
    @State private var arrival = Date()
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop

    private static let aura = Color(hex: 0x7FC9EE)
    /// The light around the orb and its ring; in Neon the violet blue of its breathing card.
    private var air: Color { Color(hex: theme == .neon ? 0x5163CC : 0x2FB2F0) }
    private var airPale: Color { Color(hex: theme == .neon ? 0x9CB8F8 : 0x9FE2FB) }
    private static let body = Color(hex: 0xB7C3C9)
    nonisolated static let sub = Color(hex: 0x7F8A85)

    /// Why the pace test cannot start here, or nil (only a Fitbit is live, so no beat timing).
    private var sweepBlocked: String? {
        NoopBreatheSweep.blockedReason(strapConnected: model.live.connected, fitbitStreaming: FitbitLiveLink.shared.streaming)
    }

    private var groups: [NoopBreatheGroup] { NoopBreatheCatalog.groups(lockedPace: session.lockedPace, demo: false) }
    private var current: NoopBreatheItem {
        NoopBreatheCatalog.item(id: protocolID,
                                lockedPace: session.lockedPace, demo: false)
    }

    var body: some View {
        Group {
            switch navigation.route {
            case .bcatalog: catalogScreen.noopThemeCards(theme, .breath, neon: .breathing).environment(\.noopOutlineFigures, true)
            case .bplayer: playerScreen.transformEnvironment(\.noopNeon) { if theme == .neon { $0 = .breathing } }
            case .bsweep: sweepScreen.transformEnvironment(\.noopNeon) { if theme == .neon { $0 = .breathing } }
            case .bfound: foundScreen.noopThemeCards(theme, .breath, neon: .breathing).environment(\.noopOutlineFigures, true)
            default: breatheScreen.noopThemeCards(theme, .breath, neon: .breathing).environment(\.noopOutlineFigures, true)
            }
        }
        .onAppear {
            session.attach(model: model, live: model.live)
            arrival = Date()
        }
    }

    // MARK: Header — the app's glass back disc (was Breathe's own thin-ringed chevron)

    private func header(_ label: String) -> some View {
        HStack(spacing: 12) {
            NoopBackButton { navigation.back(or: navigation.route == .breathe ? .today : .breathe) }
            NoopBackTitle(label)
            Spacer()
        }
        .padding(.horizontal, -2)
        .padding(.top, -2)
    }

    private func closeButton(_ action: @escaping () -> Void) -> some View {
        NoopCloseButton(action: action)
    }

    private func lineSpacing(_ size: CGFloat, _ cssLineHeight: CGFloat) -> CGFloat {
        // Instrument Sans' own line is 1.22 em; CSS adds the rest as leading.
        max(0, size * cssLineHeight - size * 1.22)
    }

    private func copy(_ text: String, _ size: CGFloat, _ lh: CGFloat, _ color: Color) -> some View {
        Text(text.noopLocalized)
            .noopCardFont(.sans(size))
            .foregroundStyle(NoopNeonInk(color))
            .lineSpacing(lineSpacing(size, lh))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func primary(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopActionFill(.blue, ink: true))
                .frame(maxWidth: .infinity)
                .frame(minHeight: 54)
                .background(NoopActionFill(.blue), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private func secondary(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 52)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 0.5))
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private func listCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, NoopSpace.cardPadding)
            .padding(.vertical, 4)
            .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
    }

    // MARK: Orb layers

    private func orbBody(_ size: CGFloat, shadowBlur: CGFloat, shadowY: CGFloat, opacity: Double) -> some View {
        NoopBreatheSphereArtwork(
            treatment: .screen,
            diameter: size,
            shadowBlur: shadowBlur,
            shadowY: shadowY,
            shadowOpacity: opacity
        )
    }

    private func glow(_ size: CGFloat, alpha: Double) -> some View {
        // radial-gradient(circle, …) defaults to farthest-corner: √2 × half the box.
        Circle()
            .fill(RadialGradient(
                stops: [
                    .init(color: air.opacity(alpha), location: 0),
                    .init(color: air.opacity(0), location: 0.66),
                    .init(color: .clear, location: 1)
                ],
                center: .center, startRadius: 0, endRadius: size / 2 * sqrt(2)
            ))
            .frame(width: size, height: size)
    }

    // MARK: 2.8 breathe

    private var foundPace: Double? { session.lockedPace }

    private var breatheScreen: some View {
        // A split window (the iPhone Duo open): the orb, the pace and Start before the fold, kept in view, the
        // practice, the sweep and what changed after it.
        NoopScreen(topInset: 58, columns: true) {
            NoopSpreadStack(spacing: 11) {
                header("Today")
                    .padding(.bottom, 8 - 11)
                breatheHero
                    .frame(height: 292)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, -11)
                VStack(alignment: .leading, spacing: 6) {
                    Text(foundPace.map { String(localized: "\(NoopBreatheWords.half($0)) a minute") } ?? String(localized: "A pace, until you find yours"))
                        .noopCardFont(.title(NoopType.title3))
                        .tracking(-0.575)
                    copy(homeLine, 13, 1.55, NoopHTMLColor.copy)
                }
                .padding(.horizontal, 2)

                primary(String(localized: "Start \u{00B7} \(current.name.noopLocalized)")) { session.once = nil; navigation.push(.bplayer) }
            } content: {
                Button { navigation.push(.bcatalog) } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(current.name.noopLocalized)
                                .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Text(protocolMeta(current))
                                .noopCardFont(.sans(NoopType.caption))
                                .foregroundStyle(NoopNeonInk(Self.sub))
                        }
                        Spacer(minLength: 0)
                        Text("Change")
                            .noopCardFont(.sans(NoopType.caption))
                            .foregroundStyle(.noopCardFaint)
                        Act2CSSChevron(size: 8, color: NoopHTMLColor.chevronDim)
                    }
                    .padding(.horizontal, NoopSpace.cardPadding)
                    .padding(.vertical, 15)
                    .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
                    .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
                    .contentShape(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
                }
                .buttonStyle(NoopHTMLPressStyle())

                Button { navigation.push(.bsweep) } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            NoopSectionLabel(sweepEyebrow, color: Self.aura)
                            Spacer()
                            if sweepBlocked == nil { Act2CSSChevron(size: 8, color: Self.aura) }
                        }
                        Text(foundPace == nil ? "Find your pace" : "Test it again")
                            .noopCardFont(.title(NoopType.title3))
                            .tracking(-0.38)
                            .foregroundStyle(NoopHTMLColor.ink)
                        copy(sweepBlocked ?? sweepLine, 12.5, 1.55, Self.body)
                    }
                    .padding(.horizontal, NoopSpace.cardPadding)
                    .padding(.vertical, 15)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .noopCardGround(NoopHTMLColor.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
                    .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).stroke(NoopHTMLColor.blue.opacity(0.2), lineWidth: 0.5))
                    .contentShape(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
                }
                .buttonStyle(NoopHTMLPressStyle())
                .disabled(sweepBlocked != nil)

                if foundPace != nil {
                    afterRows(vertical: 13, pace: foundPace)
                }

                copy(homeFootnote,
                     11.5, 1.6, NoopHTMLColor.faint)
                    .padding(.horizontal, 2)
                    .padding(.top, 2)
            }
            .padding(.bottom, 26)
            .noopGlowPage(theme, .breath)
        }
    }

    /// Glow, Outline and the recipes draw the pace still; every other theme breathes.
    @ViewBuilder private var breatheHero: some View {
        switch theme {
        case .glow: glowDial
        case .outline, .glance, .kit: NoopOutlineBreath(pace: foundPace ?? 6, found: foundPace != nil)
        default: breathingOrb
        }
    }

    /// Glow's still dial: the pace on the range people are commonly tested in, 4.5 to 7.
    private var glowDial: some View {
        NoopGlowPageDial(topic: .breath, figure: NoopBreatheWords.rate(foundPace ?? 6),
                         caption: foundPace == nil ? String(localized: "starting pace") : String(localized: "your pace"),
                         fill: ((foundPace ?? 6) - 4.5) / 2.5, color: foundPace == nil ? NoopGlowColor.bar : nil, mark: .white,
                         ends: (NoopBreatheWords.rate(4.5), NoopBreatheWords.rate(7)))
    }

    private var breathingOrb: some View {
        NoopAnimatedTimeline(minimumInterval: 1 / 30, paused: reduceMotion) { timeline in
            // auraBreathe: 10 s ease-in-out, scale .92 ↔ 1.06, opacity .5 ↔ .85.
            let t = timeline.date.timeIntervalSince(arrival).truncatingRemainder(dividingBy: 10) / 10
            let k = reduceMotion ? 0.5 : 0.5 - 0.5 * cos(2 * .pi * t)
            let scale = 0.92 + 0.14 * k
            let alpha = 0.5 + 0.35 * k
            ZStack {
                glow(280, alpha: 0.20).scaleEffect(scale).opacity(alpha)
                Circle().stroke(airPale.opacity(0.28), lineWidth: 1)
                    .frame(width: 214, height: 214).scaleEffect(scale).opacity(alpha)
                orbBody(150, shadowBlur: 52, shadowY: 18, opacity: 0.55)
                VStack(spacing: 3) {
                    Text(NoopBreatheWords.rate(foundPace ?? 6))
                        .font(NoopHTMLFont.outfit200(38))
                        .tracking(-1.14)
                        .monospacedDigit()
                        .foregroundStyle(Color(hex: 0xF6FDFF))
                        .shadow(color: Color(hex: 0x041E30).opacity(0.55), radius: 8, y: 2)
                        .frame(minHeight: 38)
                    Text((foundPace == nil ? String(localized: "starting pace") : String(localized: "your pace")).noopCaps)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                        .noopCapsTracking(1.05)
                        .foregroundStyle(Color(hex: 0xF6FDFF).opacity(0.72))
                }
                .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var sweepDate: String? {
        return BiofeedbackPrefs.lockedPaceDate?.formatted(.dateTime.day().month(.wide))
    }

    private var homeLine: String {
        guard foundPace != nil else {
            return "Breathe starts at six a minute, inside the commonly tested 4.5–7 range. A ten-minute sweep compares five paces against your recorded heart response."
        }
        if let sweepDate { return String(localized: "Locked from your sweep on \(sweepDate). Resonance sessions now run at it.") }
        return "Locked from your latest saved sweep. Resonance sessions now run at it."
    }

    private var sweepEyebrow: String {
        guard foundPace != nil else { return "Ten minutes, once" }
        return sweepDate.map { String(localized: "Swept \($0)") } ?? String(localized: "Saved sweep")
    }

    private var sweepLine: String {
        guard foundPace != nil else {
            return "The sweep compares how strongly your recorded heart rate changes at five paced breathing rates."
        }
        return "The saved pace is dated. Re-test whenever you want a newer measurement."
    }

    private var homeFootnote: String {
        if foundPace != nil {
            return "A pace selected from your recorded sweep. Nothing here treats anything, and a connected device can carry the cue while your eyes are shut."
        }
        return "No personal pace has been measured yet. Nothing here treats anything; without a connected device, the cue stays on screen."
    }

    private func protocolMeta(_ item: NoopBreatheItem) -> String {
        switch item.kind {
        case .guided: return "Guided \u{00B7} your own tempo"
        case .sweep: return item.detail
        case .paced:
            let cycle = item.cycleSeconds
            let seconds = cycle == cycle.rounded() ? String(Int(cycle)) : String(format: "%.0f", locale: AppLanguage.activeLocale, cycle)
            return String(localized: "\(item.pattern) \u{00B7} \(seconds)s a breath")
        }
    }

    private struct AfterRow: Identifiable {
        var id: String { k }
        let k: String
        let sub: String
        let v: String
    }

    private func afterRowsData(_ pace: Double?) -> [AfterRow] {
        guard let pace else { return [] }
        // Only what the build actually does with the pace.
        return [AfterRow(k: "Resonance", sub: "A protocol in the catalog that paces at your rate", v: NoopBreatheWords.rate(pace))]
    }

    private func afterRows(vertical: CGFloat, pace: Double?) -> some View {
        let rows = afterRowsData(pace)
        return listCard {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.k.noopLocalized)
                            .noopCardFont(.sans(NoopType.footnote))
                            .foregroundStyle(NoopHTMLColor.ink)
                        copy(row.sub, 11.5, 1.5, Self.sub)
                    }
                    Spacer(minLength: 0)
                    Text(row.v.noopLocalized)
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(Self.aura)
                        .monospacedDigit()
                }
                .padding(.vertical, vertical)
                .overlay(alignment: .bottom) {
                    if index < rows.count - 1 {
                        Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5)
                    }
                }
            }
        }
    }

    // MARK: 2.9 bcatalog

    private var catalogScreen: some View {
        let groups = self.groups
        // A split window (the iPhone Duo open): the groups cut once, where the two sides come out most even.
        return NoopScreen(topInset: 58, columns: true) {
            NoopSpreadStack(spacing: 13) {
                header("Breathe")
                    .padding(.bottom, 16 - 13)
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(NoopBreatheCatalog.countWord(groups)) ways to breathe")
                        .noopCardFont(.title(NoopType.title2))
                        .tracking(-0.625)
                    copy(String(localized: "All of them already in the catalog. Grouped by what they are for, because \(NoopBreatheCatalog.countWord(groups).lowercased()) in one list is a menu nobody reads."),
                         13, 1.6, NoopHTMLColor.copy)
                }
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        NoopSectionLabel(group.id)
                            .padding(.horizontal, 2)
                            .padding(.top, 6)
                        listCard {
                            ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                                catalogRow(item, last: index == group.items.count - 1)
                            }
                        }
                        if let warning = group.warning {
                            copy(warning, 11.5, 1.6, Color(hex: 0xC8934B))
                                .padding(.horizontal, 2)
                        }
                    }
                }
            }
            .padding(.bottom, 26)
            .noopGlowPage(theme, .breath)
        }
    }

    private func catalogRow(_ item: NoopBreatheItem, last: Bool) -> some View {
        let on = item.id == current.id
        let blocked = item.kind == .sweep ? sweepBlocked : nil
        return Button {
            if item.kind == .sweep {
                navigation.replace(with: .bsweep)
            } else {
                protocolID = item.id
                navigation.unwind(to: .breathe)
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name.noopLocalized)
                        .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(on ? Self.aura : NoopHTMLColor.ink)
                    Text(blocked ?? item.detail.noopLocalized)
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(NoopNeonInk(Self.sub))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(item.pattern.noopLocalized)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(NoopCardInk(on ? Self.aura : NoopHTMLColor.faint))
            }
            .padding(.vertical, 13)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if !last { Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5) }
            }
        }
        .buttonStyle(NoopPlainHitStyle())
        .disabled(blocked != nil)
    }

    // MARK: 2.10 bplayer

    private var playerScreen: some View {
        let item = session.once.map { NoopBreatheCatalog.item(id: $0, lockedPace: session.lockedPace, demo: false) } ?? current
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                closeButton { endPlayer() }
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text("\(clock(elapsed(at: timeline.date))) of \(clock(item.sessionSeconds))")
                            .font(NoopHTMLFont.sans(NoopType.eyebrow))
                            .foregroundStyle(NoopQuietInk())
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 0)
                buzzChip(item)
            }
            .padding(.horizontal, 18)
            .padding(.top, 2)

            Spacer(minLength: 0)
            VStack(spacing: 26) {
                NoopAnimatedTimeline(minimumInterval: 1 / 30) { timeline in
                    let t = session.sessionStart.map { timeline.date.timeIntervalSince($0) }
                    pacer(item, at: timeline.date)
                        // Each inhale and exhale felt as one swell under it, so the pace holds with the eyes closed.
                        .onChange(of: t.flatMap { NoopBreathePacer.stage(item: item, at: $0)?.index }, initial: true) { _, _ in
                            guard item.kind == .paced, let t, t < Double(item.sessionSeconds),
                                  let stage = NoopBreathePacer.stage(item: item, at: t) else { return }
                            switch stage.phase {
                            case .inhale: NoopHaptics.breath(inhale: true, seconds: stage.seconds)
                            case .exhale: NoopHaptics.breath(inhale: false, seconds: stage.seconds)
                            case .hold, .textOnly: NoopHaptics.stopBreath()
                            }
                        }
                }
                heartTrace
            }
            .padding(.horizontal, 20)
            Spacer(minLength: 0)

            secondary("End the session") { endPlayer() }
                .padding(.horizontal, 20)
                .padding(.bottom, 30)
        }
        .sessionFrame()
        .onAppear { session.startSession(item) }
        .onDisappear { NoopHaptics.stopBreath() }
    }

    private func elapsed(at date: Date) -> Int {
        guard let start = session.sessionStart else { return 0 }
        return max(0, Int(date.timeIntervalSince(start)))
    }

    private func clock(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private func endPlayer() {
        NoopHaptics.stopBreath()
        session.endSession()
        navigation.unwind(to: .breathe)
    }

    private func buzzChip(_ item: NoopBreatheItem) -> some View {
        // A promise about hardware: say so when there is no strap to keep it.
        let on = session.buzzesOn
        let buzzing = on && session.wristCanBuzz && item.kind == .paced
        return NoopAnimatedTimeline(minimumInterval: 1 / 20) { timeline in
            let t = session.sessionStart.map { timeline.date.timeIntervalSince($0) } ?? 0
            let b = NoopBreathePacer.breath(item: item, at: t)
            HStack(spacing: 6) {
                Circle()
                    .fill(buzzing ? Self.aura : NoopHTMLColor.faint)
                    .frame(width: 7, height: 7)
                    .opacity(buzzing ? (b > 0.9 || b < 0.1 ? 1 : 0.35) : 1)
                Text(buzzing ? "Buzzing the cue" : item.kind == .guided ? "Guided \u{00B7} no cue"
                     : on ? "No device \u{00B7} on screen" : "Buzzes off \u{00B7} on screen")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                    .foregroundStyle(NoopOutlineInk(buzzing ? Self.aura : NoopHTMLColor.muted, buzzing ? Self.aura : NoopHTMLColor.copy))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background((buzzing ? NoopHTMLColor.blue.opacity(0.1) : Color.white.opacity(0.04)), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).stroke(buzzing ? NoopHTMLColor.blue.opacity(0.24) : NoopHTMLColor.borderStrong, lineWidth: 0.5))
        }
    }

    private func pacer(_ item: NoopBreatheItem, at date: Date) -> some View {
        let t = session.sessionStart.map { date.timeIntervalSince($0) } ?? 0
        let done = t >= Double(item.sessionSeconds)
        let state = NoopBreathePacer.state(item: item, at: t)
        // Reduce Motion: the pacer holds still and the word keeps the cadence.
        let b = reduceMotion ? 1.0 : state.breath
        let word: String = {
            if done { return "Done" }
            switch state.phase {
            case .inhale: return "Breathe in"
            case .exhale: return "Breathe out"
            case .hold: return "Hold"
            case .textOnly: return "Your own pace"
            }
        }()
        return ZStack {
            Circle().stroke(Color.white.opacity(0.05), lineWidth: 1).frame(width: 296, height: 296)
            glow(290, alpha: 0.10 + 0.16 * b)
            Circle().stroke(airPale.opacity(0.16 + 0.3 * b), lineWidth: 1)
                .frame(width: 230, height: 230).scaleEffect(0.72 + 0.28 * b)
            orbBody(150, shadowBlur: 52, shadowY: 18, opacity: 0.55).scaleEffect(0.62 + 0.38 * b)
            VStack(spacing: 5) {
                Text(word.noopLocalized)
                    .font(NoopHTMLFont.outfit(NoopType.title2, weight: .light))
                    .tracking(-0.54)
                    .foregroundStyle(Color(hex: 0xF6FDFF))
                    .shadow(color: Color(hex: 0x041E30).opacity(0.55), radius: 8, y: 2)
                    // The word stays inside the orb as it empties: it narrows with the orb's width.
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: 150 * (0.62 + 0.38 * b) - 18)
                if !done && state.secondsLeft > 0 {
                    Text("\(state.secondsLeft)")
                        .font(NoopHTMLFont.outfit(NoopType.body, weight: .light))
                        .foregroundStyle(Color(hex: 0xF6FDFF).opacity(0.75))
                        .monospacedDigit()
                }
            }
        }
        .frame(width: 300, height: 300)
    }

    private var heartTrace: some View {
        let samples = session.samples
        let swing: String = {
            guard samples.count > 8 else { return "\u{2014}"}
            let recent = samples.suffix(40)
            return String(format: "%.1f", locale: AppLanguage.activeLocale, (recent.max() ?? 0) - (recent.min() ?? 0))
        }()
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                NoopSectionLabel("Your heart, against the pace")
                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(swing.noopLocalized)
                        .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .monospacedDigit()
                    Text("bpm swing")
                        .font(NoopHTMLFont.sans(NoopType.eyebrow))
                        .foregroundStyle(Self.sub)
                }
            }
            NoopBreatheTrace(heart: samples, pace: session.paceSamples)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(height: 96)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
            copy(samples.isEmpty
                 ? "No heart rate is coming in, so there is nothing to draw against the pace. The pacer still runs."
                 : "The dashed line is the pace you are following. The bright one is your heart answering it \u{2014} the bigger the swing, the better this pace fits you.",
                 11.5, 1.55, Self.sub)
        }
    }

    // MARK: 2.11 bsweep

    private var sweepScreen: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                closeButton {
                    session.cancelSweep()
                    navigation.unwind(to: .breathe)
                }
                TimelineView(.periodic(from: .now, by: 0.5)) { timeline in
                    let step = session.sweepStep(at: timeline.date)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Finding your pace")
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text(sweepStepLabel(step))
                            .font(NoopHTMLFont.sans(NoopType.eyebrow))
                            .foregroundStyle(NoopQuietInk())
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.top, 2)

            Spacer(minLength: 0)
            NoopAnimatedTimeline(minimumInterval: 1 / 30) { timeline in
                sweepBody(at: timeline.date)
            }
            .padding(.horizontal, 20)
            Spacer(minLength: 0)

            VStack(spacing: 9) {
                secondary("Stop \u{2014} keep what it has") {
                    session.keepSweep()
                    navigation.replace(with: .bfound)
                }
                Text("Ten minutes, five paces, two minutes each. Stopping early keeps every pace it finished.")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow))
                    .foregroundStyle(NoopQuietInk())
                    .multilineTextAlignment(.center)
                    .lineSpacing(lineSpacing(11, 1.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 30)
        }
        .sessionFrame()
        .onAppear {
            // Reached another way with only a Fitbit live: show the result page and its reason instead of starting.
            if sweepBlocked != nil, !session.sweepRunning { navigation.replace(with: .bfound); return }
            if session.sweepStart == nil || (!session.sweepRunning) { session.startSweep() }
        }
        .onChange(of: session.sweep) { _, _ in
            if navigation.route == .bsweep { navigation.replace(with: .bfound) }
        }
    }

    private func sweepStepLabel(_ step: (index: Int, progress: Double)) -> String {
        if model.bpm == nil {
            return String(localized: "Pace \(step.index + 1) of 5 \u{00B7} no heart rate to measure")
        }
        // A whole pace went by with heart rate but no time between beats: the sweep cannot score it (a Fitbit).
        if step.index > 0, !session.sweepHeardBeats {
            return String(localized: "Pace \(step.index + 1) of 5 \u{00B7} no beat timing to measure")
        }
        let secondsPerPace = NoopBreatheSession.sweepSecondsPerPace
        let left = max(1, Int(ceil((1 - step.progress) * Double(secondsPerPace))))
        return String(localized: "Pace \(step.index + 1) of 5 \u{00B7} \(left)s left")
    }

    private func sweepBody(at date: Date) -> some View {
        let step = session.sweepStep(at: date)
        let rate = NoopBreatheSession.sweepPaces[step.index]
        let t = date.timeIntervalSince(session.sweepStart ?? date)
        let wave = NoopBreathePacer.sine(rate: rate, at: t)
        let b = reduceMotion ? 1.0 : wave.breath
        return VStack(spacing: 24) {
            ZStack {
                glow(240, alpha: 0.09 + 0.14 * b)
                Circle().stroke(airPale.opacity(0.14 + 0.26 * b), lineWidth: 1)
                    .frame(width: 196, height: 196).scaleEffect(0.74 + 0.26 * b)
                orbBody(120, shadowBlur: 40, shadowY: 14, opacity: 0.5).scaleEffect(0.66 + 0.34 * b)
                VStack(spacing: 2) {
                    Text(NoopBreatheWords.rate(rate))
                        .font(NoopHTMLFont.outfit200(34))
                        .tracking(-1.02)
                        .foregroundStyle(Color(hex: 0xF6FDFF))
                        .monospacedDigit()
                    Text("BREATHS / MIN")
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                        .noopCapsTracking(1)
                        .foregroundStyle(Color(hex: 0xF6FDFF).opacity(0.7))
                }
            }
            .frame(width: 250, height: 250)

            Text(wave.inhaling ? "In, slowly" : "And out")
                .font(NoopHTMLFont.serif(17))
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .multilineTextAlignment(.center)

            VStack(alignment: .leading, spacing: 10) {
                NoopSectionLabel("How hard your heart swung at each")
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(0..<5, id: \.self) { i in
                        sweepBar(i, step: step)
                    }
                }
                .frame(height: 132, alignment: .bottom)
            }
        }
    }

    private func sweepBar(_ i: Int, step: (index: Int, progress: Double)) -> some View {
        let done = i < step.index
        let isLive = i == step.index
        let h: Double
        let figure: String
        let best: Bool
        let swings = (0..<5).map { session.measuredSwing($0) }
        let top = swings.compactMap { $0 }.max() ?? 0
        let mine = swings[i]
        h = top > 0 && (done || isLive) ? (mine ?? 0) / top : 0
        figure = (done || isLive) ? mine.map { String(format: "%.1f", locale: AppLanguage.activeLocale, $0) } ?? "" : ""
        let doneSwings = (0..<step.index).compactMap { swings[$0] }
        best = done && doneSwings.count >= 2 && mine == doneSwings.max()
    
        let fill: AnyShapeStyle = best
            ? AnyShapeStyle(LinearGradient(colors: [airPale, air], startPoint: .top, endPoint: .bottom))
            : AnyShapeStyle(isLive ? airPale.opacity(0.55) : done ? airPale.opacity(0.28) : Color.white.opacity(0.07))
        return VStack(spacing: 7) {
            Text(figure.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.eyebrow))
                .foregroundStyle(best ? airPale : Self.sub)
                .monospacedDigit()
            UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 3, bottomTrailingRadius: 3, topTrailingRadius: 8)
                .fill(fill)
                .frame(height: max(3, h * 78))
            Text(NoopBreatheWords.rate(NoopBreatheSession.sweepPaces[i]))
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: isLive || best ? .semibold : .regular))
                .foregroundStyle(best ? airPale : isLive ? NoopHTMLColor.ink : NoopHTMLColor.faint)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 2.12 bfound

    private var result: NoopBreatheSweep? {
        return session.sweep
    }

    private var foundScreen: some View {
        let result = self.result
        let peak = result?.peak
        // A split window (the iPhone Duo open): the pace before the fold, kept in view, the curve and what to do
        // next after it.
        return NoopScreen(topInset: 58, columns: true) {
            NoopSpreadStack(spacing: 0) {
                header("Breathe")
                    .padding(.bottom, 24)
                VStack(spacing: 8) {
                    NoopSectionLabel("Your pace", color: Self.aura)
                    if let peak {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(NoopBreatheWords.rate(peak.bpm))
                                .noopCardFont(.outfit200(76))
                                .tracking(-3.42)
                                .monospacedDigit()
                                .foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                                .noopGlowFigure(NoopBreatheWords.rate(peak.bpm), pitch: 8)
                            Text("breaths / min")
                                .noopCardFont(.sans(NoopType.subhead))
                                .foregroundStyle(NoopHTMLColor.copy)
                        }
                        .frame(minHeight: 74)
                    } else {
                        Text("No clear pace")
                            .noopCardFont(.title(NoopType.title1, weight: .light))
                            .tracking(-1)
                            .foregroundStyle(NoopHTMLColor.ink)
                            .padding(.vertical, 10)
                    }
                    Text(foundSentence(result))
                        .noopCardFont(.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .multilineTextAlignment(.center)
                        .lineSpacing(lineSpacing(13, 1.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
            } content: {
                VStack(spacing: 12) {
                    if let result, result.points.contains(where: { $0.amplitude != nil }) {
                        VStack(alignment: .leading, spacing: 12) {
                            NoopSectionLabel("The curve it found")
                            NoopBreatheCurve(sweep: result, htmlPoints: false)
                                .frame(height: 128)
                        }
                        .padding(.horizontal, NoopSpace.cardPadding)
                        .padding(.top, 16)
                        .padding(.bottom, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
                        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
                    }

                    if let peak { afterRows(vertical: 15.5, pace: peak.bpm) }

                    if let peak {
                        primary(String(localized: "Breathe at \(NoopBreatheWords.rate(peak.bpm))")) {
                            protocolID = "noop.resonance"
                            session.once = nil
                            navigation.replace(with: .bplayer)
                        }
                    } else if let sweepBlocked {
                        copy(sweepBlocked, 13, 1.55, NoopHTMLColor.copy)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        primary(result == nil ? "Find your pace" : "Try again") { navigation.replace(with: .bsweep) }
                    }
                    copy(resultFootnote(result),
                         11.5, 1.6, NoopHTMLColor.faint)
                        .padding(.horizontal, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 26)
            }
            .padding(.bottom, 26)
            .noopGlowPage(theme, .breath)
        }
    }

    private func foundSentence(_ result: NoopBreatheSweep?) -> String {
        guard let result else {
            return "No sweep has been saved yet. With heart-rate data, the ten-minute sweep compares five paced rates."
        }
        guard let peak = result.peak else {
            if result.heardNoBeats {
                return "This test reads the time between heartbeats, and your band sent none, only heart rate. A Fitbit sends only heart rate, so it cannot find your pace."
            }
            return "None of the paces it tried cleared the others, so it has not picked one. Nothing changes until a sweep finds one."
        }
        let half = NoopBreatheWords.half(30 / peak.bpm)
        let lead = String(localized: "\(half) seconds in, \(half.lowercased()) out.")
        // The prototype's sentence is verbatim; its bars are not its curve, so its margin is not derived.
        guard let margin = result.margin else { return lead }
        return lead + String(localized: " Your heart swung \(margin) % harder here than at any other pace it tried.")
    }

    private func resultFootnote(_ result: NoopBreatheSweep?) -> String {
        guard result?.peak != nil else {
            return "No pace was selected from this sweep. It is an estimate from wrist heart-rate timing, not a treatment or clinical measurement."
        }
        return "This pace was selected from the recorded sweep and may be tested again. It is an estimate from wrist heart-rate timing, not a treatment or clinical measurement."
    }
}
