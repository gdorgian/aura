#if os(iOS)
import StrandAnalytics
import StrandDesign
import SwiftUI

// MARK: - A chip lifted out, and the moment it is given (23 Dec 2026)
//
// Both are one screen: the page darkens and one live chip stands on it. Lifted, the chip comes up out of its well. Given,
// the dial comes to the middle, its lines are cut one by one, and it lands as the chip (`NoopChipScore`). No confetti:
// the lines are the celebration. Everything here runs once and ends; at rest nothing draws.

/// One chip on the stage.
struct NoopChipShown: Equatable, Identifiable {
    let chip: SoberChip
    let target: DetoxLog.Target
    let back: NoopChipBack
    /// When it was earned, newest last.
    let earned: Int
    var again = false
    var id: String { target.key + "-\(chip.days)" }

    init(_ earned: SoberChips.Earned, counter: DetoxLog.State, plan: SoberPlan?) {
        chip = earned.chip
        target = counter.target
        back = NoopChipBack(earned, reason: plan?.reasonOnChips == true ? plan?.reason : nil)
        self.earned = earned.times.last?.at ?? 0
        again = earned.times.count > 1
    }

    init(chip: SoberChip, target: DetoxLog.Target, back: NoopChipBack, earned: Int, again: Bool = false) {
        self.chip = chip; self.target = target; self.back = back; self.earned = earned; self.again = again
    }
}

/// What the stage opens with: a chip from the case, or the moment of one or two chips.
struct NoopChipLift: Identifiable, Equatable {
    enum Way: Equatable {
        case held, given
        /// For the pictures: the moment at rest.
        case rest
    }

    let id = UUID()
    let chip: NoopChipShown
    /// The other counter's chip of the same day, beside it.
    var second: NoopChipShown?
    var way: Way = .held
    /// Where it comes from on screen: its well, or the dial.
    var from: CGRect?
    var turned = false
}

/// Where a view stands on screen, kept without redrawing anything when it moves.
final class NoopChipSpot { var frame: CGRect? }

/// Shows the stage over a page or a sheet, without a transition of its own: the stage moves everything itself.
private struct NoopChipStagePresenter: ViewModifier {
    @Binding var lift: NoopChipLift?
    var navigation: NoopNavigation?

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $lift) { shown in
            NoopChipStage(lift: shown) {
                var quiet = Transaction()
                quiet.disablesAnimations = true
                withTransaction(quiet) { lift = nil }
            }
            .modifier(NoopSoberCover(says: false))
            .environment(\.noopPageHidden, false)
            .environment(\.noopOnSheet, true)
            .environment(\.noopTabBarCover, 0)
            .presentationBackground(.clear)
            .onAppear { NoopSheetCover.shared.opened(); navigation?.chipUp = true }
            .onDisappear { NoopSheetCover.shared.closed(); navigation?.chipUp = false }
        }
        .transaction(value: lift) { $0.disablesAnimations = true }
    }
}

extension View {
    func noopChipStage(_ lift: Binding<NoopChipLift?>, navigation: NoopNavigation? = nil) -> some View {
        modifier(NoopChipStagePresenter(lift: lift, navigation: navigation))
    }
}

private struct NoopChipStage: View {
    let lift: NoopChipLift
    let close: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.auraDayStore) private var dayStore
    @State private var up = false
    @State private var leaving = false
    @State private var turned = false
    /// A finger took hold of the chip, so it stays until it is put away.
    @State private var touched = false
    /// Seconds into the moment, run once from 0 to its length.
    @State private var clock = 0.0
    @State private var ended = false
    @State private var sound: Task<Void, Never>?
    @State private var sharing = false
    /// Struck when the chip is lifted, and gone with the stage.
    @State private var metal: NoopChipMetal?

    private var shown: NoopChipShown { lift.chip }
    private var score: NoopChipScore { NoopChipScore(shown.chip, again: shown.again) }
    private var given: Bool { lift.way == .given }
    private var tint: Color { shown.target.tint }

    var body: some View {
        GeometryReader { screen in
            let size = min(300, screen.size.width - 64, screen.size.height * 0.46)
            let middle = CGPoint(x: screen.size.width / 2, y: screen.size.height * 0.40)
            let away = place(in: screen, size: size, middle: middle)
            ZStack {
                backdrop(middle)
                NoopChipMoment(shown: shown, metal: metal, score: score, size: size, clock: clock, ended: ended || !given, leaving: leaving,
                               turned: $turned) { touched = true }
                    .scaleEffect(up ? 1 : away.scale)
                    .opacity(up || (away.known && !reduceMotion) ? 1 : 0)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: spoken))
                    .accessibilityHint("Turns it over")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("chip")
                    .accessibilityAction { turned.toggle() }
                    .accessibilityAction(.escape) { putAway() }
                    .position(up || reduceMotion ? middle : away.centre)
                words
                    .frame(width: screen.size.width - 2 * NoopSpace.xl)
                    .position(x: middle.x, y: middle.y + size / 2 + 92)
                    .opacity(up && (ended || !given) ? 1 : 0)
                    // A tap on the words is a tap beside the chip.
                    .allowsHitTesting(false)
                if given, !ended {
                    // A tap goes straight to the chip at rest.
                    Color.clear.contentShape(Rectangle()).onTapGesture { finish() }
                        .accessibilityHidden(true)
                }
            }
        }
        .ignoresSafeArea()
        .overlay(alignment: .top) { controls }
        .overlay(alignment: .bottom) { foot }
        .auraShareSheet(isPresented: $sharing) {
            .build(origin: .today, record: dayStore?.record, chip: AuraShareChip(chip: shown.chip, tint: tint), event: .chip)
        }
        .task { await open() }
        .onDisappear { sound?.cancel() }
    }

    /// Where the chip comes from and goes back to. From the dial it goes down into the case instead.
    private func place(in screen: GeometryProxy, size: CGFloat, middle: CGPoint) -> (centre: CGPoint, scale: CGFloat, known: Bool) {
        guard let from = lift.from, !(given && leaving) else {
            return (CGPoint(x: middle.x, y: screen.size.height * 0.84), leaving ? 0.24 : 0.9, false)
        }
        let origin = screen.frame(in: .global).origin
        return (CGPoint(x: from.midX - origin.x, y: from.midY - origin.y), min(from.width, from.height) / (given ? size * NoopChipMoment.dial : size / NoopChipPress.fill), true)
    }

    private func backdrop(_ middle: CGPoint) -> some View {
        ZStack {
            // Solid at rest, or the page's own words run into these.
            Color(hex: 0x05070B)
            RadialGradient(colors: [tint.opacity(0.20), tint.opacity(0.05), .clear], center: .init(x: 0.5, y: 0.40),
                           startRadius: 0, endRadius: 300)
        }
        .opacity(up ? 1 : 0)
        .onTapGesture { if ended || !given { putAway() } }
        .accessibilityHidden(true)
    }

    // MARK: Words

    @ViewBuilder private var words: some View {
        VStack(spacing: NoopSpace.xs) {
            Text(verbatim: headline)
                .font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
            Text(verbatim: detail)
                .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
            if let second = lift.second {
                HStack(spacing: NoopSpace.s) {
                    NoopChipStill(chip: second.chip, size: 56)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: NoopChipText.name(second.chip))
                            .font(NoopHTMLFont.outfit(NoopType.body, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                        Text(verbatim: second.target.title.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(second.target.tint)
                    }
                }
                .accessibilityElement(children: .combine)
                .padding(.top, NoopSpace.s)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var moment: Bool { lift.way != .held }

    private var headline: String {
        guard moment else { return NoopChipText.name(shown.chip) }
        let chip = shown.chip
        if shown.again { return NoopChipText.name(chip) }
        if chip.days == 1 { return String(localized: "Your first day.") }
        if chip.years == 1 { return String(localized: "One year. The ring is closed.") }
        if chip.years > 1 { return NoopChipText.name(chip) }
        return String(localized: "\(chip.days) days. Every line is one of them.")
    }

    private var detail: String {
        guard moment else { return NoopChipText.made(shown.chip) }
        if shown.again { return String(localized: "The same chip, with a second date on the back.") }
        if shown.chip.days < 30 { return String(localized: "It is in your case now.") }
        return String(localized: "Turn it over: the date is on the back.")
    }

    private var spoken: String {
        if turned {
            return [String(localized: "Earned") + " " + NoopChipText.date(shown.back.earned),
                    shown.back.again.map { String(localized: "and \(NoopChipText.date($0))") }, shown.back.reason]
                .compactMap { $0 }.joined(separator: ". ")
        }
        return String(localized: "Chip: \(NoopChipText.name(shown.chip)), \(NoopChipText.made(shown.chip)). Earned \(NoopChipText.date(shown.earned)).")
    }

    // MARK: Controls

    private var controls: some View {
        HStack {
            NoopCloseButton(label: "Put it back") { putAway() }
            Spacer()
            NoopGlassDisc(symbol: "square.and.arrow.up", label: "Share") { sharing = true }
        }
        .padding(.horizontal, NoopSpace.gutter)
        .padding(.top, NoopSpace.xs)
        .opacity(up && (ended || !given) ? 1 : 0)
    }

    private var foot: some View {
        Text(verbatim: reduceMotion ? String(localized: "Tap to turn it over.") : String(localized: "Turn it with a finger. Tap beside it to put it back."))
            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            .multilineTextAlignment(.center)
            .padding(.horizontal, NoopSpace.xl).padding(.bottom, NoopSpace.l)
            .opacity(up && (ended || !given) ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: Time

    private func open() async {
        turned = lift.turned
        if lift.way == .rest { up = true; ended = true; metal = await struck(); return }
        NoopHaptics.prepare()
        let cue = NoopRewardSound.Cue.medal(medal)
        if given {
            NoopRewardSound.preload([cue])
            // Struck before anything moves, so the score never waits for it.
            metal = await struck()
            guard !Task.isCancelled else { return }
        } else {
            // Out of the case the still comes up at once, and the live chip takes its place.
            Task { metal = await struck() }
        }
        withAnimation(reduceMotion ? NoopMotion.fade : .spring(response: 0.46, dampingFraction: 0.86)) { up = true }
        guard given else { NoopHaptics.play(.tick); return }
        UIAccessibility.post(notification: .announcement, argument: headline)
        let score = self.score
        NoopHaptics.play(score.haptic)
        guard !reduceMotion else { withAnimation(NoopMotion.fade) { ended = true }; await rest(); return }
        sound = Task {
            // The cue starts early by its own lead, so it is heard as the chip lands.
            try? await Task.sleep(for: .seconds(max(0, score.hit - cue.lead)))
            guard !Task.isCancelled else { return }
            NoopRewardSound.play(cue)
        }
        withAnimation(.linear(duration: score.length)) { clock = score.length }
        try? await Task.sleep(for: .seconds(score.length))
        guard !Task.isCancelled, !ended else { return }
        withAnimation(NoopMotion.fade) { ended = true }
        await rest()
    }

    private func struck() async -> NoopChipMetal? {
        let chip = shown.chip, back = shown.back, opens = given && score.kind == .year
        return await NoopDrawing.done(on: NoopDrawing.first) { NoopChipPress.shared.live(chip, back: back, opens: opens) }
    }

    /// A chip of the first two weeks goes into the case by itself, once its words were there to read.
    private func rest() async {
        guard shown.chip.days < 30, lift.second == nil, !UIAccessibility.isVoiceOverRunning else { return }
        try? await Task.sleep(for: .seconds(2.4))
        guard !Task.isCancelled, !turned, !touched, !sharing else { return }
        putAway()
    }

    private var medal: Int {
        switch shown.chip.days { case ..<30: 1; case ..<90: 2; case ..<365: 3; case ..<1_825: 4; default: 5 }
    }

    /// Skipped: the score and the sound stop, the chip lies there.
    private func finish() {
        guard !ended else { return }
        NoopHaptics.stop(score.haptic)
        NoopHaptics.play(.tick)
        sound?.cancel()
        NoopRewardSound.stop(.medal(medal))
        withAnimation(NoopMotion.fade) { ended = true }
        Task { await rest() }
    }

    private func putAway() {
        guard !leaving else { return }
        sound?.cancel()
        leaving = true
        // The chip is heard as it drops into its well, near the end of the way down.
        Task {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 300))
            NoopHaptics.chipPut()
        }
        withAnimation(reduceMotion ? NoopMotion.fade : NoopMotion.shrink) { up = false } completion: { close() }
    }
}

/// The dial becoming the chip, at `clock` seconds: every part is worked out from the score, so the picture and the haptics
/// share one time. Once `ended`, the live chip alone, still until a finger or the tilt moves it.
private struct NoopChipMoment: View, Animatable {
    let shown: NoopChipShown
    let metal: NoopChipMetal?
    let score: NoopChipScore
    let size: CGFloat
    var clock: Double
    let ended: Bool
    let leaving: Bool
    @Binding var turned: Bool
    let touched: () -> Void
    /// The dial's frame against the chip's.
    static let dial: CGFloat = 1.12
    /// How much larger the chip comes in, so its ring of days is as wide as the dial's (measured on the struck chip, 0.66 of
    /// its half side). They shrink together, so each line of the dial becomes the same line of the chip.
    private static let near = 0.725 * dial / 0.66

    var animatableData: Double {
        get { clock }
        set { clock = newValue }
    }

    var body: some View {
        let t = ended ? score.length : clock
        let fall = ended ? 1 : score.fall(t)
        // It drops the last bit, faster and faster.
        let scale = 1 + (Self.near - 1) * (1 - fall * fall)
        ZStack {
            if fall < 1 {
                NoopSoberDialFace(dial: SoberMath.Dial(struck: shown.chip), tint: shown.target.tint, size: size * Self.dial, drawn: score.drawn(t))
                    .scaleEffect(scale / Self.near)
                    .opacity(1 - fall)
            }
            NoopChipInHand(chip: shown.chip, metal: metal, turned: $turned, size: size, open: !ended && score.open(t),
                           landing: ended ? nil : score.pose(t), sweep: ended ? 0 : score.sweep(t), leaving: leaving, touched: touched)
                .scaleEffect(scale)
                .opacity(min(1, fall * 1.8))
        }
        .frame(width: size, height: size)
    }
}
#endif
