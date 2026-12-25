#if os(iOS)
import SwiftUI
import MetalKit

/// Use only for an opened award. The case and other scrolling views use the small preview.
struct AuraMedalRenderer: View {
    let key: String
    let title: String
    let subtitle: String
    let earned: Date?

    @State private var medal: PreparedMedal?

    var body: some View {
        let request = MedalRequest(key: key, title: title, subtitle: subtitle, earned: earned)
        ZStack {
            if let medal, medal.request == request {
                MedalSurfaceView(medal: medal)
            } else if let image = AuraMedalArt.thumbnailMade(key) {
                // As large as the medal that takes its place.
                Image(uiImage: image).resizable().scaledToFit().scaleEffect(1 / NoopChipPress.trophyFill)
                    .accessibilityLabel(Text(title))
            } else {
                Image(systemName: "medal").resizable().scaledToFit()
                    .accessibilityLabel(Text(title))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .task(id: request) {
            medal = nil
            let prepared = await MedalLoader.shared.prepare(request)
            if !Task.isCancelled { medal = prepared }
        }
        .onDisappear { medal = nil }
    }
}

private struct MedalRequest: Equatable, Sendable {
    let key, title, subtitle: String
    let earned: Date?
}

// After upload, the loader hands the struck medal to a single display view.
private struct PreparedMedal: Sendable {
    let request: MedalRequest
    let medal: StruckMedal
}

/// Compile the shared pipeline and upload the two data textures away from the UI thread.
private actor MedalLoader {
    static let shared = MedalLoader()
    private lazy var gpu = MedalGPU(samples: NoopChipPress.samples)

    func prepare(_ request: MedalRequest) -> PreparedMedal? {
        guard !Task.isCancelled, let gpu, let item = AuraMedalArt.item(request.key),
              let face = AuraMedalArt.face(request.key),
              let back = AuraMedalArt.back(request.key, title: request.title, subtitle: request.subtitle,
                                           earned: request.earned), !Task.isCancelled,
              let medal = StruckMedal(item, front: face, back: back, on: gpu) else { return nil }
        return PreparedMedal(request: request, medal: medal)
    }
}

private struct MedalSurfaceView: UIViewRepresentable {
    let medal: PreparedMedal
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    func makeUIView(context: Context) -> MedalCanvas {
        MedalCanvas(medal: medal)
    }

    func updateUIView(_ view: MedalCanvas, context: Context) {
        view.configure(medal, reduceMotion: reduceMotion, active: phase == .active)
    }
}

private final class MedalCanvas: MTKView {
    private var medal: PreparedMedal
    private let turner = NoopTurner(NoopCoinTurn())
    private let targets = MedalTargets()
    private lazy var grip = NoopTurnGrip(turner)
    private var reduced = false
    private var active = false

    init(medal: PreparedMedal) {
        self.medal = medal
        super.init(frame: .zero, device: medal.medal.gpu.device)
        // It draws when it turns and never by itself.
        isPaused = true
        enableSetNeedsDisplay = true
        isOpaque = false
        backgroundColor = .clear
        colorPixelFormat = .bgra8Unorm
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = "medal"
        accessibilityHint = String(localized: "Turn over the medal")
        addGestureRecognizer(grip)
        turner.moved = { [weak self] in self?.turned() }
    }

    required init(coder: NSCoder) { fatalError("Use init(medal:)") }

    func configure(_ next: PreparedMedal, reduceMotion: Bool, active: Bool) {
        guard medal.request != next.request || reduced != reduceMotion || self.active != active || accessibilityLabel == nil else { return }
        let other = medal.request != next.request
        medal = next
        reduced = reduceMotion
        // With Reduce Motion the medal only turns over, so a drag on it scrolls.
        grip.hold = reduceMotion ? .still : .whole
        self.active = active
        accessibilityLabel = next.request.title
        if !active || reduced || other {
            turner.stop()
            turner.change { $0.lie(on: other ? false : nil) }
        }
        turned()
        if !active { releaseDrawables() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window == nil else { turned(); return }
        turner.stop()
        turner.change { $0.lie() }
    }

    /// Only the medal's own circle turns it: a drag from the corners around it scrolls the page.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { grip.takes(point, on: self) }

    private func turned() {
        if reduced, turner.turn.moving {
            if turner.turn.turnsOver { NoopHaptics.turned(edge: false) }
            turner.change { $0.lie() }
            return
        }
        if active, window != nil { setNeedsDisplay() }
    }

    /// Asked for by VoiceOver, so nothing is put into words while it turns.
    override var accessibilityValue: String? {
        get {
            guard turner.turn.backUp else { return String(localized: "Front") }
            let date = medal.request.earned?.formatted(date: .abbreviated, time: .omitted)
            return [medal.request.subtitle, date].compactMap { $0 }.joined(separator: ", ")
        }
        set {}
    }

    override func accessibilityActivate() -> Bool {
        turner.change { $0.turnOver(to: !$0.backUp) }
        return true
    }

    override func draw(_ rect: CGRect) {
        guard active, window != nil else { return }
        guard let drawable = currentDrawable, let pass = targets.pass(into: drawable.texture, on: medal.medal.gpu),
              let buffer = medal.medal.gpu.queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        medal.medal.draw(turner.turn.attitude, with: encoder)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}
#endif
