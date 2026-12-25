import SwiftUI

struct BiscuitDrawing: View {
    let objects: [VectorObject]
    var framing: BiscuitFraming = .body
    /// What a moment puts around it.
    var props: BiscuitProps? = nil
    /// The canvas reaches past the view's frame so a close framing never clips a hover, a squash or a hat, and
    /// further while a moment has a ball in the air or rain falling.
    private var bleed: CGFloat { props != nil ? 1.8 : framing == .head ? 1.25 : 1 }
    var body: some View {
        GeometryReader { proxy in
            Canvas { context, size in
                let scale = min(size.width, size.height) / bleed / 320 * framing.zoom
                context.withCGContext { cg in
                    cg.translateBy(x: size.width / 2 - 160 * scale, y: size.height / 2 - 160 * scale)
                    cg.scaleBy(x: scale, y: scale)
                    paint(in: cg)
                }
            }
            .frame(width: proxy.size.width * bleed, height: proxy.size.height * bleed)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }.aspectRatio(1, contentMode: .fit)
    }

    private func paint(in cg: CGContext) {
        guard let props, let id = (try? BiscuitScene.result.get())?.bindings.nameToObject["Noop Aura"]?["Body"] else {
            PersonalityRenderer.draw(objects: objects, in: cg)
            return
        }
        let body = PersonalityRenderer.outline(of: id, objects: objects)
        props.draw(.behind, body: body.path, tilt: body.turn, in: cg)
        PersonalityRenderer.draw(objects: objects, in: cg)
        props.draw(.front, body: body.path, tilt: body.turn, in: cg)
    }
}
public struct BiscuitView: View {
    private var controller: BiscuitController
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var touching = false
    #if !canImport(UIKit) || os(watchOS)
    @GestureState private var pressing = false
    #endif
    /// A frugal controller's frames run only while this is set.
    @State private var awake = true
    /// Only a breath is under way, which reads smoothly at half the frame rate.
    @State private var breathing = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var pressStart = Date.distantPast
    @State private var pressTravel: CGFloat = 0
    @State private var longPressed = false
    private let onTap: (() -> Void)?
    private let onLongPress: (() -> Void)?
    private let onDrag: ((CGSize?) -> Void)?
    private let label: String?

    /// Lets go of the drawn shading kept between frames, for when the app leaves the screen. The next frame draws it again.
    public static func releaseArt() { PersonalityRenderer.emptyBlurCache() }

    /// `onTap` and `onLongPress` make Biscuit a control as well (a short tap, and a half-second hold
    /// that has not moved); it still reacts to the finger either way. `onDrag` hears the finger's travel
    /// while it is down, and nil once it lifts, for a host that lets Biscuit be pulled about. `label`
    /// replaces the spoken name.
    public init(controller: BiscuitController, label: String? = nil,
                onTap: (() -> Void)? = nil, onLongPress: (() -> Void)? = nil,
                onDrag: ((CGSize?) -> Void)? = nil) {
        self.controller = controller
        self.label = label
        self.onTap = onTap
        self.onLongPress = onLongPress
        self.onDrag = onDrag
    }
    public var body: some View {
        GeometryReader { proxy in
            let still = controller.isPaused || reducedMotion || scenePhase != .active || (controller.frugal && !awake)
            BiscuitFrames(controller: controller, still: still, reducedMotion: reducedMotion,
                          interval: !controller.frugal ? (touching ? 1.0 / 60 : 1.0 / 30) : breathing ? 1.0 / 15 : 1.0 / 30)
                .equatable()
            .contentShape(Rectangle())
            #if canImport(UIKit) && !os(watchOS)
            .overlay {
                BiscuitPress { phase, point, travel in
                    switch phase {
                    case .began: pressBegan(at: point, in: proxy.size)
                    case .moved: pressMoved(to: point, travel: travel, in: proxy.size)
                    case .ended: pressEnded()
                    case .cancelled: pressCancelled()
                    }
                }
            }
            #else
            // A zero-distance drag sees where the finger lands, how long it stays and where it goes.
            .highPriorityGesture(DragGesture(minimumDistance: 0)
                .updating($pressing) { _, pressing, _ in pressing = true }
                .onChanged { value in
                    if !touching { pressBegan(at: value.startLocation, in: proxy.size) }
                    pressMoved(to: value.location, travel: value.translation, in: proxy.size)
                }
                .onEnded { _ in pressEnded() })
            // A gesture the system cancels never ends; let go of the press anyway, without a tap.
            .onChange(of: pressing) { _, isPressing in if !isPressing { pressCancelled() } }
            #endif
            .task(id: touching) {
                guard touching, let onLongPress else { return }
                try? await Task.sleep(for: .seconds(0.5))
                guard !Task.isCancelled, touching, pressTravel < 10 else { return }
                longPressed = true
                onLongPress()
            }
        }
        .aspectRatio(1, contentMode: .fit)
        // Asleep between beats: wakes for the next blink, glance or breath, or the moment anything stirs it.
        .task(id: FrugalWake(stir: controller.stir, active: scenePhase == .active, lowPower: lowPower)) {
            // Still, it only has to redraw when a mood a poke left (annoyed, angry, a sulk) runs out.
            guard controller.frugal, !reducedMotion else {
                guard reducedMotion, scenePhase == .active else { return }
                await controller.redrawWhenMoodLapses()
                return
            }
            while !Task.isCancelled {
                let now = Date()
                if controller.isMoving(at: now) {
                    awake = true
                    breathing = !controller.isMovingQuickly(at: now)
                    try? await Task.sleep(for: .milliseconds(150))
                    continue
                }
                awake = false; breathing = false
                // Low Power Mode keeps it still until something reaches for it, or a lingering mood ends.
                guard scenePhase == .active else { return }
                if lowPower { await controller.redrawWhenMoodLapses(); return }
                let wait = controller.nextBeat(after: now).timeIntervalSince(now) - 1.0 / 30
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled else { return }
                awake = true
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .accessibilityElement()
        .accessibilityLabel(label ?? "Biscuit, \(controller.mood.rawValue)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if let onTap { onTap() } else { controller.poke() } }
    }

    private func pressBegan(at point: CGPoint, in size: CGSize) {
        touching = true; pressStart = Date(); pressTravel = 0; longPressed = false
        onDrag?(.zero)
        controller.touchBegan(at: point, in: size)
    }

    private func pressMoved(to point: CGPoint, travel: CGSize, in size: CGSize) {
        pressTravel = max(pressTravel, hypot(travel.width, travel.height))
        onDrag?(travel)
        controller.touchMoved(to: point, in: size)
    }

    private func pressEnded() {
        touching = false
        onDrag?(nil)
        controller.touchEnded()
        if !longPressed, Date().timeIntervalSince(pressStart) < 0.4, pressTravel < 10 { onTap?() }
    }

    private func pressCancelled() {
        guard touching else { return }
        touching = false
        onDrag?(nil)
        controller.touchEnded(cancelled: true)
    }
}
private struct FrugalWake: Equatable { let stir: Int, active: Bool, lowPower: Bool }

/// Biscuit's frames, cut off from its host: a host redrawing for its own reasons (a tab, a sheet, a
/// setting) would otherwise pose and paint Biscuit again for nothing. It redraws on its own clock or
/// when the controller changes.
private struct BiscuitFrames: View, @MainActor Equatable {
    var controller: BiscuitController
    let still: Bool
    let reducedMotion: Bool
    let interval: Double

    static func == (a: Self, b: Self) -> Bool {
        a.controller === b.controller && a.still == b.still && a.reducedMotion == b.reducedMotion && a.interval == b.interval
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: interval, paused: still)) { timeline in
            // Read so a still Biscuit draws again when something stirs it (a poke, a lapsing mood): `pose`
            // reads only what it draws from, and the touch springs are not observed.
            let _ = controller.stir
            // A paused timeline keeps the date it stopped at; a redraw while still uses the real time,
            // or a mood a poke left behind would be drawn as if it had never run out.
            let objects = controller.pose(at: still ? Date() : timeline.date, reducedMotion: reducedMotion)
            BiscuitDrawing(objects: objects, framing: controller.framing, props: controller.props)
        }
    }
}
/// Static and deterministic: suited to WidgetKit timelines and 40-point placements.
public struct BiscuitStillView: View {
    private let mood: BiscuitMood
    private let outfits: Set<BiscuitOutfit>
    private let color: BiscuitColor
    private let isGhost: Bool
    private let cloudPhase: Double
    private let framing: BiscuitFraming
    private let eyes: BiscuitEyeStyle
    public init(mood: BiscuitMood = .neutral, outfits: Set<BiscuitOutfit> = [], bodyColor: BiscuitColor = .resting, framing: BiscuitFraming = .body, isGhost: Bool = false, cloudPhase: Double = 0, eyes: BiscuitEyeStyle = .biscuit) {
        self.mood = mood; self.outfits = outfits; self.color = bodyColor; self.framing = framing
        self.isGhost = isGhost; self.cloudPhase = cloudPhase; self.eyes = eyes
    }
    public var body: some View {
        BiscuitDrawing(objects: (try? BiscuitScene.result.get().still(mood: mood, outfits: outfits, color: color, framing: framing, isGhost: isGhost, cloudPhase: cloudPhase, eyes: eyes)) ?? [], framing: framing)
            .accessibilityLabel("Biscuit, \(mood.rawValue)")
    }
}
