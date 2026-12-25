#if os(iOS)
import MetalKit
import StrandDesign
import StrandFitness
import SwiftUI

// One opening for every chest: a jeweller's box in a dark room, its enamel in the colour of the rarity. The finger
// lifts its lid, light comes out as far as the lid is up, and past the middle the lid goes on by itself. What was
// inside is then shown where it is used: a background as the sky and the land of Today, any other look large in the
// box's light. A tap opens it too, and a tap on the way goes straight to the look. Reduce Motion cross-fades.

struct NoopChestOpenView: View {
    let chest: RewardChest
    /// For a chest whose content is chosen: what to choose from, once it is open.
    var choose: (([String]) -> Void)? = nil
    let done: () -> Void
    #if DEBUG
    /// `--noop-reward-reveal <rarity>`: the reward to show, with no chest opened or marked.
    var preset: Reward?
    #endif

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopWindow) private var window
    /// Set once, when the lid has gone past the point of falling back.
    @State private var reward: Reward?
    /// What to choose from, for a chest whose content is chosen.
    @State private var choices: [String]?
    @State private var passed = false
    @State private var arrived = false
    @State private var shown = false
    @State private var rise: Task<Void, Never>?

    private var look: NoopLook? {
        if case let .item(id)? = reward { return NoopLook.named(id) }
        return nil
    }

    /// On a split window (the iPhone Duo open) the chest and its look stand before the fold, the words after it.
    private var spread: (first: (x: CGFloat, width: CGFloat), second: (x: CGFloat, width: CGFloat))? {
        var inside = window.insideSafeArea
        inside.railExtra = 0
        return inside.panes(margin: NoopSpace.gutter)
    }

    var body: some View {
        ZStack {
            room
            if let look, look.kind == .background { NoopChestSky(scene: look.id, shown: shown) }
            if let spread {
                HStack(spacing: NoopWindowMetrics.foldGap) {
                    stage.frame(width: spread.first.width)
                    VStack(spacing: NoopSpace.xl) { words; buttons }.frame(width: spread.second.width)
                }
                .padding(.leading, spread.first.x)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: NoopSpace.l) {
                    Spacer(minLength: 0)
                    stage
                    words
                    buttons
                }
                .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.l)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if passed { show() } else if reduceMotion { pass() } }
        .onAppear {
            NoopRewardSound.preload([sound])
            noopWithAnimation(.easeOut(duration: 0.45)) { arrived = true }
            #if DEBUG
            if preset != nil { return }
            #endif
            if NoopGoalsStore.shared.unopened.contains(where: { $0.id == chest.id }) { NoopGoalsStore.shared.markPresented(chest.id) }
        }
        .onDisappear { rise?.cancel() }
    }

    /// Dark, with a little light on the ground the box stands on.
    private var room: some View {
        ZStack {
            Color(hex: 0x070A12)
            RadialGradient(colors: [Color(hex: 0x1B2745), Color(hex: 0x0B101D), Color(hex: 0x070A12)], center: .init(x: 0.5, y: 0.56),
                           startRadius: 0, endRadius: 420)
            RadialGradient(colors: [NoopYouGold.ink.opacity(0.22), .clear], center: .init(x: 0.5, y: 0.45), startRadius: 0, endRadius: 360)
                .opacity(passed ? 1 : 0)
        }
        .ignoresSafeArea()
        .noopAnimation(.easeOut(duration: 0.7), value: passed)
        .accessibilityHidden(true)
    }

    private var empty: Bool { reward == .nothingLeft }

    private var stage: some View {
        ZStack {
            NoopChestBox(still: reduceMotion, rarity: chest.tier.rawValue, pass: pass, skip: show)
                .opacity(arrived ? shown && !empty ? 0 : 1 : 0)
                .offset(y: arrived || reduceMotion ? 0 : 14)
                .accessibilityElement()
                .accessibilityLabel(Text(verbatim: "\(chest.tier.label), \(NoopProgressStore.reasonText(chest))"))
                .accessibilityHint(Text("Open chest"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { if passed { show() } else { pass() } }
                .accessibilityHidden(shown)
            if let reward, !empty, look?.kind != .background {
                NoopChestPrize(reward: reward, look: look)
                    .scaleEffect(shown || reduceMotion ? 1 : 0.35)
                    .offset(y: shown || reduceMotion ? 0 : 70)
                    .opacity(shown ? 1 : 0)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: 420).aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: .infinity)
    }

    private var words: some View {
        ZStack(alignment: .top) {
            VStack(spacing: NoopSpace.xxs) {
                Text(verbatim: NoopProgressStore.reasonText(chest))
                    .font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                Text(reduceMotion ? "Tap to open" : "Lift the lid").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            }
            .opacity(passed || !arrived ? 0 : 1).accessibilityHidden(passed)
            if let reward {
                VStack(spacing: NoopSpace.xxs) {
                    if let rarity {
                        Text(verbatim: [rarity.label, look?.kindTitle].compactMap { $0 }.joined(separator: " · "))
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(rarity.color)
                    }
                    Text(verbatim: title(reward)).font(NoopHTMLFont.serif(NoopType.title1)).foregroundStyle(NoopHTMLColor.ink)
                        .accessibilityAddTraits(.isHeader)
                    if let line = line(reward) {
                        Text(verbatim: line).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    }
                }
                .opacity(shown ? 1 : 0).offset(y: shown || reduceMotion ? 0 : 10)
                .accessibilityHidden(!shown)
            }
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 420, minHeight: 104, alignment: .top)
        .noopAnimation(.easeOut(duration: 0.25), value: passed)
        // The words change under the finger; a tap on them still counts as one on the page.
        .allowsHitTesting(false)
    }

    /// Use it puts the look on (never off) and Later keeps it with the others.
    private var buttons: some View {
        VStack(spacing: NoopSpace.xs) {
            if let look, look.canUse, !look.inUse {
                NoopActionButton(title: "Use it") {
                    look.use()
                    NoopHaptics.play(.settle)
                    done()
                }
                .noopGoldButton()
                NoopActionButton(title: "Later", variant: .plain, action: done).environment(\.noopAccent, .of(NoopHTMLColor.inkSoft))
            } else {
                NoopActionButton(title: "Continue", action: done).noopGoldButton()
            }
        }
        .frame(maxWidth: 420, minHeight: 112, alignment: .bottom)
        .opacity(shown ? 1 : 0).allowsHitTesting(shown).accessibilityHidden(!shown)
    }

    private var rarity: RewardChest.Tier? {
        guard case let .item(id)? = reward else { return nil }
        return AuraPremium.named(id)?.rarity ?? NoopCollectible.named(id)?.rarity ?? NoopFlameSkin.catalog.first { $0.id == id }?.rarity
    }

    private func title(_ reward: Reward) -> String {
        switch reward {
        case .nothingLeft: AuraRewards.shared.nothingLeftTitle
        case let .freeze(n): n == 1 ? String(localized: "Streak freeze") : String(localized: "\(n) streak freezes")
        case .item: look?.name ?? ""
        }
    }

    private func line(_ reward: Reward) -> String? {
        switch reward {
        case .nothingLeft: nil
        case .freeze: String(localized: "Insurance for the day life gets in the way.")
        case .item: look?.place
        }
    }

    // MARK: Beats

    /// The lid is past the point of falling back: the chest is opened, once, and its look is made ready while the light
    /// grows.
    private func pass() {
        guard !passed else { return }
        passed = true
        #if DEBUG
        reward = preset
        #endif
        if reward == nil {
            switch AuraRewards.shared.open(chest.id) {
            case let .reward(won)?: reward = won
            case let .choice(options)?: choices = options
            // Opened meanwhile somewhere else: there is nothing to show.
            case nil: return done()
            }
        }
        rise = Task {
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(900)) }
            guard !Task.isCancelled else { return }
            show()
        }
    }

    /// What was inside, where it is used.
    private func show() {
        guard !shown else { return }
        if let options = choices {
            choices = nil
            rise?.cancel()
            choose?(options)
            return
        }
        guard reward != nil else { return }
        rise?.cancel()
        if NoopRewardSound.on { NoopRewardSound.play(sound) }
        if !empty { NoopHaptics.play(.newBest, after: sound.lead) }
        // Reduce Motion fades it; `noopWithAnimation` would cut.
        withAnimation(reduceMotion ? .easeInOut(duration: 0.3) : .spring(duration: 0.8, bounce: 0.12)) { shown = true }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    /// The medals' own chord, by how rare the chest is.
    private var sound: NoopRewardSound.Cue { .medal(chest.tier.rawValue + 1) }
}

/// A background as Today shows it, under the light and the weather outside now, opening out of the chest.
private struct NoopChestSky: View {
    let scene: String
    let shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { space in
            let full = space.size, depth = full.height * 0.56
            let now = DaySky.now ?? DaySky.Now(condition: .clear, tempC: 15, isDay: true, at: Date(), place: "")
            ZStack(alignment: .top) {
                NoopHTMLColor.canvas
                NoopWeatherSky(now: now, light: now.light(), land: .none, painting: scene, depth: depth)
                    // Held still: nothing here is looked at for long.
                    .environment(\.noopPageHidden, true)
                    .frame(width: full.width, height: NoopWeatherSky.height(depth: depth))
                    .offset(y: -NoopWeatherSky.above)
            }
            .frame(width: full.width, height: full.height, alignment: .top)
            .clipped()
            .mask {
                if reduceMotion { Rectangle() } else {
                    let wide = hypot(full.width, full.height) * 2.6
                    Circle()
                        .fill(RadialGradient(colors: [.black, .black, .clear], center: .center, startRadius: 0, endRadius: wide / 2))
                        .frame(width: wide, height: wide)
                        .scaleEffect(shown ? 1 : 0.001)
                        .position(x: full.width / 2, y: full.height * 0.5)
                }
            }
            .opacity(shown ? 1 : 0)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Any other look, large, in the light it came out of.
private struct NoopChestPrize: View {
    let reward: Reward
    let look: NoopLook?

    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [NoopYouGold.ink.opacity(0.30), .clear], center: .center, startRadius: 0, endRadius: 180))
                .frame(width: 360, height: 360)
            if let look {
                if let skin = look.unlock?.skin { NoopFlameFire(skin: skin, lit: true, w: 150, h: 196) }
                else if look.kind == .icon, let unlock = look.unlock { NoopUnlockInUse(unlock: unlock).padding(.horizontal, NoopSpace.l) }
                else { NoopLookPicture(look: look, size: 200) }
            } else {
                Image(systemName: "snowflake").font(.system(size: 120, weight: .light))
                    .foregroundStyle(LinearGradient(colors: [.white, NoopHTMLColor.blueLight], startPoint: .top, endPoint: .bottom))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - The box

/// The chest itself, drawn by `NoopChestPainter` at any height of its lid.
private struct NoopChestBox: UIViewRepresentable {
    /// Reduce Motion: the picture, with no lid to lift.
    let still: Bool
    let rarity: Int
    let pass: () -> Void
    let skip: () -> Void

    func makeUIView(context: Context) -> ChestCanvas { ChestCanvas(rarity: rarity) }

    func updateUIView(_ view: ChestCanvas, context: Context) {
        view.pass = pass
        view.skip = skip
        view.still = still
    }
}

/// How the lid moves: it follows the finger with some weight, falls back when let go early, and past the middle
/// opens by itself.
struct NoopChestLid {
    enum Hold: Equatable { case rest, finger(Double), falling, opening }

    /// Radians: 0 closed.
    private(set) var angle = 0.0
    private(set) var hold = Hold.rest
    private var speed = 0.0

    static let open = 1.78
    /// Past this it does not come back.
    static let point = 0.78
    /// How far the finger moves up for one radian.
    static let travel = 170.0

    var moving: Bool { hold != .rest }
    var passed: Bool { hold == .opening || angle >= Self.point }
    /// How much of the light inside shows.
    var light: Double {
        let t = min(1, max(0, (angle - 0.02) / 1.3))
        return t * t * (3 - 2 * t)
    }

    /// The finger has moved up this far.
    mutating func lift(_ points: Double) {
        guard !passed else { return }
        hold = .finger(max(0, points) / Self.travel)
    }

    mutating func letGo() {
        guard case .finger = hold else { return }
        hold = .falling
    }

    mutating func openItself() { hold = .opening }

    mutating func advance(_ time: Double) {
        // Long frames are cut up, so the spring holds after a pause.
        var left = min(time, 0.1)
        while left > 0 {
            let dt = min(left, 1.0 / 120)
            left -= dt
            switch hold {
            case .rest: return
            case let .finger(want):
                let before = angle
                angle += (min(want, Self.point + 0.2) - angle) * (1 - exp(-dt * 20))
                speed = (angle - before) / dt
                if angle >= Self.point { hold = .opening }
            case .falling:
                speed += (-150 * angle - 14 * speed) * dt
                angle += speed * dt
                if angle <= 0 { self = NoopChestLid() }
            case .opening:
                speed += (42 * (Self.open - angle) - 11 * speed) * dt
                angle += speed * dt
                if abs(Self.open - angle) < 0.002, abs(speed) < 0.01 { angle = Self.open; speed = 0; hold = .rest }
            }
        }
    }
}

private final class ChestCanvas: UIView, MTKViewDelegate {
    var pass: () -> Void = {}
    var skip: () -> Void = {}
    var still = false { didSet { pan.isEnabled = !still } }

    private let rarity: Int
    private let live = MTKView()
    private let pan = UIPanGestureRecognizer()
    private var painter: NoopChestPainter?
    private var lid = NoopChestLid()
    private var last = 0.0
    /// How long the lid has been up, for the dust in the light.
    private var up = 0.0
    private var told = false
    private var landed = false
    private var notch = 0
    /// Pixels to a point. A slow GPU gets fewer.
    private var density: CGFloat = 2.5

    init(rarity: Int) {
        self.rarity = rarity
        super.init(frame: .zero)
        live.delegate = self
        live.isPaused = true
        live.enableSetNeedsDisplay = false
        live.isOpaque = false
        live.backgroundColor = .clear
        live.colorPixelFormat = NoopChestPainter.format
        // Drawn at `density`; the screen scales it up.
        live.autoResizeDrawable = false
        live.preferredFramesPerSecond = 60
        live.alpha = 0
        addSubview(live)
        pan.maximumNumberOfTouches = 1
        pan.addTarget(self, action: #selector(lifted))
        addGestureRecognizer(pan)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        Self.make { [weak self] painter in
            guard let self else { return }
            self.painter = painter
            live.device = painter?.device
            setNeedsLayout()
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(rarity:)") }

    private static var made: NoopChestPainter?

    /// Builds the box and its shaders off the main thread, once.
    private static func make(_ done: @escaping @MainActor (NoopChestPainter?) -> Void) {
        if let made { return done(made) }
        DispatchQueue.global(qos: .userInitiated).async {
            let device = MTLCreateSystemDefaultDevice()
            let painter = device.flatMap { device in
                device.makeDefaultLibrary().flatMap { library in device.makeCommandQueue().flatMap { NoopChestPainter(library: library, queue: $0) } }
            }
            DispatchQueue.main.async {
                made = painter
                done(painter)
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        live.frame = bounds
        guard painter != nil, bounds.width > 0 else { return }
        fit()
        // At rest one frame is enough.
        if live.isPaused { live.draw() }
    }

    private func fit() {
        let side = (bounds.width * density).rounded()
        if live.drawableSize.width != side { live.drawableSize = CGSize(width: side, height: side) }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { live.isPaused = true }
    }

    @objc private func lifted(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began, .changed: lid.lift(-pan.translation(in: self).y)
        default: lid.letGo()
        }
        run()
    }

    @objc private func tapped() {
        if told { return skip() }
        if still || painter == nil { told = true; return pass() }
        lid.openItself()
        run()
    }

    /// The frame timer runs only while the lid moves.
    private func run() {
        guard painter != nil, lid.moving, live.isPaused else { return }
        last = CACurrentMediaTime()
        live.isPaused = false
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        if !view.isPaused {
            let now = CACurrentMediaTime()
            lid.advance(now - last)
            up = lid.angle > 0 ? up + now - last : 0
            last = now
            feel()
        }
        guard let painter, let drawable = view.currentDrawable, let buffer = painter.queue.makeCommandBuffer() else { return }
        painter.draw(.init(rarity: rarity, lid: lid.angle, light: lid.light, time: up), into: drawable.texture, buffer: buffer)
        buffer.addCompletedHandler { [weak self] done in
            let took = done.gpuEndTime - done.gpuStartTime
            Task { @MainActor in self?.drawn(took) }
        }
        buffer.present(drawable)
        buffer.commit()
        if !lid.moving { view.isPaused = true }
    }

    /// The first frame fades in; one that took too long makes the next ones coarser.
    private func drawn(_ took: Double) {
        if live.alpha == 0 { UIView.animate(withDuration: 0.25) { self.live.alpha = 1 } }
        // The first frames wait for the GPU to wake up.
        if up > 0.2, took > 0.010, density > 1.5 {
            density -= 0.25
            fit()
        }
    }

    /// Notches under the finger, firmer as the lid rises; one soft weight when it stands open, or falls shut.
    private func feel() {
        if case .finger = lid.hold {
            let at = Int(lid.angle / 0.11)
            if at != notch, NoopHaptics.tickDue() { NoopHaptics.tick(strength: Float(lid.angle / NoopChestLid.point) * 0.7) }
            notch = at
        }
        if lid.passed, !told {
            told = true
            pan.isEnabled = false
            pass()
        }
        if told, !landed, lid.angle > NoopChestLid.open - 0.04 {
            landed = true
            NoopHaptics.play(.settle)
        }
        if !lid.moving, lid.angle == 0, notch > 0 {
            notch = 0
            NoopHaptics.play(.settle)
        }
    }
}
#endif
