import SwiftUI
import UIKit
import StrandDesign

// MARK: - Motion that the page never sees
//
// A SwiftUI animation that repeats for ever is worked out by the app on every frame, and each frame
// marks its page changed: with a strap live, the heart tile's beat and its live dot kept Today's whole
// graph updating at the display's rate (measured on a phone, 2 Dec 2026: 36 % of the main thread at
// rest with nothing else moving). Here the drawing holds still as far as SwiftUI knows, and Core
// Animation moves its layer in the render server, where it costs the app nothing.

// The render server draws the whole screen again for every frame of one of these loops, every glass card
// included: Today at rest with no sky drew 59 frames a second for a 7 pt dot, a heart symbol and an edge
// light. So they rest wherever the clocks rest, a full sheet over their page included: the heart sheet at
// rest went from 58 frames a second and 0.6 s stalled in 15 s to about 30 and 0.1 s (8 Dec 2026, phone).

/// A drawing that beats with a pulse: a swell, a smaller echo, then rest.
///
/// For a drawing that does not change while it beats (a symbol). A hosted view draws SwiftUI's own
/// transitions on the CPU: a number that rolls its digits in here costs more than the beat saved.
struct NoopBeat<Content: View>: View {
    /// Beats a minute; nil rests.
    let bpm: Int?
    /// How far it swells at the beat and at the echo.
    private let swell: CGFloat = 1.16
    private let echo: CGFloat = 1.08
    /// When the swell peaks, settles, the echo peaks and settles, as fractions of one beat.
    private let marks: [Double] = [0.12, 0.26, 0.36, 0.52]
    @ViewBuilder var content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopPageHidden) private var pageHidden
    @Environment(\.noopDrawFinished) private var drawFinished
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.noopOnSheet) private var onSheet
    @ObservedObject private var motion = NoopMotionState.shared
    @ObservedObject private var cover = NoopSheetCoverState.shared

    var body: some View {
        // A share card is drawn by ImageRenderer, which cannot draw a hosted view; it holds still anyway.
        if drawFinished {
            content()
        } else {
            let resting = pageHidden || (cover.covered && !onSheet) || motion.poseStill(reduceMotion)
            NoopBeatHost(root: NoopBeatRoot(content: content(), locale: locale, typeSize: typeSize),
                         bpm: resting ? nil : bpm.flatMap { $0 > 0 ? min(200, max(30, $0)) : nil },
                         swell: swell, echo: echo, marks: marks)
        }
    }
}

private struct NoopBeatRoot<Content: View>: View {
    let content: Content
    let locale: Locale
    let typeSize: DynamicTypeSize

    var body: some View {
        content
            .environment(\.locale, locale)
            .environment(\.dynamicTypeSize, typeSize)
    }
}

private struct NoopBeatHost<Root: View>: UIViewRepresentable {
    let root: Root
    let bpm: Int?
    let swell: CGFloat
    let echo: CGFloat
    let marks: [Double]

    func makeUIView(context: Context) -> NoopBeatView<Root> {
        NoopBeatView(root: root)
    }

    func updateUIView(_ view: NoopBeatView<Root>, context: Context) {
        view.host.rootView = root
        view.set(bpm: bpm, swell: swell, echo: echo, marks: marks)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: NoopBeatView<Root>, context: Context) -> CGSize? {
        uiView.host.sizeThatFits(in: CGSize(width: proposal.width ?? .greatestFiniteMagnitude,
                                            height: proposal.height ?? .greatestFiniteMagnitude))
    }
}

final class NoopBeatView<Root: View>: UIView {
    let host: UIHostingController<Root>
    private var bpm: Int?
    private var shape: [CGFloat] = []
    private var marks: [Double] = []

    init(root: Root) {
        host = UIHostingController(rootView: root)
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        addSubview(host.view)
        // A layer's animations are dropped when the app leaves the screen.
        NotificationCenter.default.addObserver(self, selector: #selector(restart),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Bounds and centre, never the frame: the layer carries a scale while it beats.
        host.view.bounds = CGRect(origin: .zero, size: bounds.size)
        host.view.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        restart()
    }

    func set(bpm: Int?, swell: CGFloat, echo: CGFloat, marks: [Double]) {
        let shape = [swell, echo]
        let layer = host.view.layer
        if bpm != nil, self.bpm != nil, shape == self.shape, marks == self.marks, layer.animation(forKey: Self.key) != nil {
            // Only the pulse moved: change the pace where the beat stands, so it never jumps.
            self.bpm = bpm
            pace()
            return
        }
        self.bpm = bpm
        self.shape = shape
        self.marks = marks
        restart()
    }

    private static var key: String { "beat" }

    /// One beat takes a second in the layer's own time; the layer's speed sets the pulse.
    @objc private func restart() {
        let layer = host.view.layer
        layer.removeAnimation(forKey: Self.key)
        layer.speed = 1
        layer.timeOffset = 0
        layer.beginTime = 0
        guard bpm != nil, window != nil, shape.count == 2, marks.count == 4 else { return }
        let beat = CAKeyframeAnimation(keyPath: "transform.scale")
        beat.values = [1, shape[0], 1, shape[1], 1, 1]
        beat.keyTimes = ([0] + marks + [1]).map { NSNumber(value: $0) }
        beat.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 5)
        beat.duration = 1
        beat.repeatCount = .infinity
        beat.preferredFrameRateRange = .noopAmbient
        beat.isRemovedOnCompletion = false
        layer.add(beat, forKey: Self.key)
        pace()
    }

    private func pace() {
        guard let bpm else { return }
        let layer = host.view.layer
        let now = layer.convertTime(CACurrentMediaTime(), from: nil)
        layer.beginTime = CACurrentMediaTime()
        layer.timeOffset = now
        layer.speed = Float(bpm) / 60
    }
}

// MARK: - Live dot

/// A small dot that breathes while a reading is live, and rests whenever the performance gate says so.
struct NoopLiveDot: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopPageHidden) private var pageHidden
    @Environment(\.noopOnSheet) private var onSheet
    @ObservedObject private var motion = NoopMotionState.shared
    @ObservedObject private var cover = NoopSheetCoverState.shared

    var body: some View {
        let covered = cover.covered && !onSheet
        NoopLiveDotHost(color: UIColor(color), breathing: !(pageHidden || covered || motion.poseStill(reduceMotion)))
            .frame(width: 16, height: 16)
    }
}

private struct NoopLiveDotHost: UIViewRepresentable {
    let color: UIColor
    let breathing: Bool

    func makeUIView(context: Context) -> NoopLiveDotView { NoopLiveDotView() }

    func updateUIView(_ view: NoopLiveDotView, context: Context) {
        view.set(color: color, breathing: breathing)
    }
}

final class NoopLiveDotView: UIView {
    private let halo = CALayer()
    private let dot = CALayer()
    private var breathing = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        layer.addSublayer(halo)
        layer.addSublayer(dot)
        NotificationCenter.default.addObserver(self, selector: #selector(restart),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let centre = CGPoint(x: bounds.midX, y: bounds.midY)
        halo.bounds = CGRect(x: 0, y: 0, width: 14, height: 14)
        halo.cornerRadius = 7
        halo.position = centre
        dot.bounds = CGRect(x: 0, y: 0, width: 7, height: 7)
        dot.cornerRadius = 3.5
        dot.position = centre
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        restart()
    }

    func set(color: UIColor, breathing: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        halo.backgroundColor = color.withAlphaComponent(color.cgColor.alpha * 0.28).cgColor
        dot.backgroundColor = color.cgColor
        CATransaction.commit()
        guard breathing != self.breathing || (breathing && halo.animation(forKey: "breathe") == nil) else { return }
        self.breathing = breathing
        restart()
    }

    /// The halo grows from half size and fades out, once every 1.4 s. At rest it sits at half size.
    @objc private func restart() {
        halo.removeAnimation(forKey: "breathe")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        halo.transform = CATransform3DMakeScale(0.5, 0.5, 1)
        halo.opacity = 1
        CATransaction.commit()
        guard breathing, window != nil else { return }
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.5
        grow.toValue = 1
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let breathe = CAAnimationGroup()
        breathe.animations = [grow, fade]
        breathe.duration = 1.4
        breathe.timingFunction = CAMediaTimingFunction(name: .easeOut)
        breathe.repeatCount = .infinity
        for motion in [grow, fade, breathe] { motion.preferredFrameRateRange = .noopAmbient }
        breathe.isRemovedOnCompletion = false
        halo.add(breathe, forKey: "breathe")
    }
}
