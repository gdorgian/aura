#if os(iOS)
import Metal
import StrandDesign
import SwiftUI
import UIKit

// MARK: - Drawings that never stop, off the main thread
//
// A clock on a page costs the main thread every tick, whatever it draws: rain on Today, with its canvases already drawn
// elsewhere, still kept it a quarter busy with 75 ticks a second (10 Dec 2026). Here one thread of its own holds the
// clock, works out where the small shapes are and hands them to the graphics chip. The page hears of a drawing only when
// its data changes or it has to rest.
//
// For what is made of dots, drops, streaks and plain boxes. It keeps the frame rate it is given: a Core Animation loop
// would have the whole screen drawn 60 times a second.

/// One shape. Must match `InkMark` in the Metal file.
struct NoopInkMark: Sendable {
    enum Shape: Float { case oval = 0, streak = 1, box = 2, shaft = 3 }
    var centre, half, axis: SIMD2<Float>
    var line, shape: Float
    /// Down an oval, along a streak and a box, out from the middle to the sides of a shaft: `to` is its middle.
    var from, to: SIMD4<Float>
}

/// The shapes of one frame, bottom to top, in points.
struct NoopInkPen {
    typealias Ink = SIMD4<Float>
    fileprivate(set) var marks: [NoopInkMark] = []

    static func white(_ alpha: Double) -> Ink { Ink(1, 1, 1, Float(alpha)) }
    static func black(_ alpha: Double) -> Ink { Ink(0, 0, 0, Float(alpha)) }

    /// An oval, filled or as a line; `foot` is its colour at the bottom.
    mutating func oval(x: Double, y: Double, width: Double, height: Double, _ ink: Ink, foot: Ink? = nil, line: Double = 0) {
        add(.oval, x, y, width / 2, height / 2, SIMD2(1, 0), line, ink, foot ?? ink)
    }

    /// A line from `a` to `b`, its colour running from one to the other.
    mutating func streak(from a: CGPoint, to b: CGPoint, width: Double, _ from: Ink, _ to: Ink, round: Bool = true) {
        let dx = b.x - a.x, dy = b.y - a.y, length = hypot(dx, dy)
        guard length > 0 else { return }
        add(round ? .streak : .box, (a.x + b.x) / 2, (a.y + b.y) / 2, length / 2 + (round ? width / 2 : 0), width / 2,
            SIMD2(Float(dx / length), Float(dy / length)), 0, from, to)
    }

    /// An upright box, its colour running down it.
    mutating func box(_ rect: CGRect, _ top: Ink, _ foot: Ink) {
        add(.box, rect.midX, rect.midY, rect.height / 2, rect.width / 2, SIMD2(0, 1), 0, top, foot)
    }

    /// A box that is `ink` along its middle and clear at both sides.
    mutating func shaft(_ rect: CGRect, _ ink: Ink) {
        add(.shaft, rect.midX, rect.midY, rect.width / 2, rect.height / 2, SIMD2(1, 0), 0, Ink(ink.x, ink.y, ink.z, 0), ink)
    }

    private mutating func add(_ shape: NoopInkMark.Shape, _ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ axis: SIMD2<Float>,
                              _ line: Double, _ from: Ink, _ to: Ink) {
        guard rx > 0, ry > 0, from.w > 0 || to.w > 0 else { return }
        marks.append(NoopInkMark(centre: SIMD2(Float(x), Float(y)), half: SIMD2(Float(rx), Float(ry)), axis: axis,
                                 line: Float(line), shape: shape.rawValue, from: from, to: to))
    }
}

extension Color {
    /// The colour as the pen takes it.
    var noopInk: NoopInkPen.Ink {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return NoopInkPen.Ink(Float(r), Float(g), Float(b), Float(a))
    }
}

/// What is drawn, as plain values: worked out on the drawing's own thread.
protocol NoopInkDrawing: Equatable, Sendable {
    /// `time` counts from the reference date; `reveal` goes from 0 to 1 while the drawing comes in.
    func draw(_ pen: inout NoopInkPen, size: CGSize, time: Double, reveal: Double)
}

/// A drawing that moves by itself. It rests wherever a clock of the page does (`NoopAnimatedTimeline`): with its page, under
/// a full sheet, scrolled away, out of the app and under Reduce Motion.
struct NoopInk<Drawing: NoopInkDrawing>: View {
    let drawing: Drawing
    var perSecond = 30.0
    /// False holds it at the frame it has.
    var live = true
    /// Points around the frame that it may draw in while it comes in; none once it is there.
    var room: CGFloat = 0

    @State private var appeared: Date?
    @State private var arrived = false
    @State private var onScreen = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopPageHidden) private var pageHidden
    @Environment(\.noopOnSheet) private var onSheet
    @Environment(\.noopDrawFinished) private var drawFinished
    @Environment(\.noopReturning) private var returning
    @Environment(\.displayScale) private var scale
    @ObservedObject private var motion = NoopMotionState.shared
    @ObservedObject private var cover = NoopSheetCoverState.shared

    var body: some View {
        // A share card is drawn by a renderer that has no layers.
        if drawFinished || NoopInkPress.shared == nil {
            Canvas { context, size in
                var pen = NoopInkPen()
                drawing.draw(&pen, size: size, time: 0, reveal: 1)
                for mark in pen.marks { mark.paint(in: context) }
            }
        } else {
            let resting = !live || pageHidden || (cover.covered && !onSheet) || !onScreen || motion.poseStill(reduceMotion)
            NoopInkHost(plan: NoopInkPlan(drawing: drawing, every: resting ? nil : motion.frameInterval(1 / perSecond), scale: scale,
                                          appeared: appeared ?? Date(), settled: arrived || returning || !onScreen || reduceMotion || motion.quietMotion,
                                          still: reduceMotion))
                .padding(arrived ? 0 : -room)
                .allowsHitTesting(false)
                .onAppear { if appeared == nil { appeared = Date() } }
                .task {
                    guard !arrived else { return }
                    try? await Task.sleep(for: .seconds(NoopInkPlan.drawIn + 0.1))
                    if !Task.isCancelled { arrived = true }
                }
                .modifier(NoopSlotVisibility(onScreen: $onScreen))
        }
    }
}

/// What the thread needs to know of a drawing.
private struct NoopInkPlan: Sendable {
    /// How long a drawing takes to come in, as `NoopSlotClock`.
    static let drawIn = 1.5
    let drawing: any NoopInkDrawing
    /// Seconds between two frames; nil rests.
    let every: Double?
    let scale: CGFloat
    let appeared: Date
    /// Drawn whole, not on its way in.
    let settled: Bool
    /// At the start of its time, as every still drawing.
    let still: Bool

    static func pixels(_ size: CGSize, _ scale: CGFloat) -> CGSize {
        CGSize(width: (size.width * scale - 0.01).rounded(.up), height: (size.height * scale - 0.01).rounded(.up))
    }

    /// The same drawing in the same state, whether it moves or not.
    func looks(like other: NoopInkPlan) -> Bool {
        func same<D: NoopInkDrawing>(_ own: D) -> Bool { other.drawing as? D == own }
        return same(drawing) && scale == other.scale && settled == other.settled && still == other.still
    }
}

private struct NoopInkHost: UIViewRepresentable {
    let plan: NoopInkPlan
    func makeUIView(context: Context) -> NoopInkView { NoopInkView() }
    func updateUIView(_ view: NoopInkView, context: Context) { view.plan = plan }
    static func dismantleUIView(_ view: NoopInkView, coordinator: ()) { view.end() }
}

private final class NoopInkView: UIView {
    var plan: NoopInkPlan? { didSet { tell() } }
    private let sheet = CAMetalLayer()
    private let id = UUID()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        sheet.device = NoopInkPress.shared?.device
        sheet.pixelFormat = .bgra8Unorm
        sheet.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        sheet.isOpaque = false
        // A new size shows the last frame in its middle, unstretched, until the next one is there.
        sheet.contentsGravity = .center
        layer.addSublayer(sheet)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let plan {
            // Whole pixels, or the drawing would be laid between them.
            sheet.contentsScale = plan.scale
            sheet.frame.size = NoopInkPlan.pixels(bounds.size, plan.scale).applying(CGAffineTransform(scaleX: 1 / plan.scale, y: 1 / plan.scale))
        }
        CATransaction.commit()
        tell()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        tell()
    }

    func end() { NoopInkPress.shared?.forget(id) }

    private func tell() {
        guard let plan, bounds.width > 0, bounds.height > 0, window != nil else { return end() }
        NoopInkPress.shared?.take(plan, on: sheet, size: bounds.size, id: id)
    }
}

/// The thread with the clock, and the chip's side of the drawing. Everything but `take` and `forget` runs on the thread.
private final class NoopInkPress: NSObject, @unchecked Sendable {
    static let shared: NoopInkPress? = {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        return NoopInkPress(device: device, queue: queue)
    }()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    /// Built by the thread at its first frame, so no page waits for it.
    private lazy var pipeline = device.makeDefaultLibrary().flatMap { Self.pipeline(device, $0) }
    /// It lives as long as the app.
    private let thread: Thread
    private var link: CADisplayLink?
    private var sheets: [UUID: Sheet] = [:]
    /// The last tick of each pace: drawings of one pace share their frames, so the screen is composed once for all of them.
    private var ticks: [Double: CFTimeInterval] = [:]
    /// The chip refuses work in the background.
    private var asleep = false
    private var counts: [String: Int] = [:]
    private var since = CACurrentMediaTime()

    private struct Sheet {
        var plan: NoopInkPlan
        let layer: CAMetalLayer
        var size: CGSize
        /// What is on it is not what it should show.
        var stale = true
        /// It shows nothing, as a sky between two meteors.
        var blank = false
    }

    private init(device: MTLDevice, queue: MTLCommandQueue) {
        (self.device, self.queue) = (device, queue)
        thread = Thread {
            RunLoop.current.add(Port(), forMode: .common)
            while true { RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
        thread.name = "aura.ink"
        thread.qualityOfService = .userInitiated
        thread.start()
        super.init()
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
            self?.run { $0.asleep = true; $0.pace() }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in
            self?.run { press in
                press.asleep = false
                for id in press.sheets.keys { press.sheets[id]?.stale = true }
                press.refresh()
            }
        }
    }

    private static func pipeline(_ device: MTLDevice, _ library: MTLLibrary) -> MTLRenderPipelineState? {
        let shape = MTLRenderPipelineDescriptor()
        shape.vertexFunction = library.makeFunction(name: "noopInkVertex")
        shape.fragmentFunction = library.makeFunction(name: "noopInkFragment")
        guard shape.vertexFunction != nil, let color = shape.colorAttachments[0] else { return nil }
        color.pixelFormat = .bgra8Unorm
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .one
        color.sourceAlphaBlendFactor = .one
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        return try? device.makeRenderPipelineState(descriptor: shape)
    }

    /// Work for the thread, in the order it is given; what comes before its loop runs waits there.
    private func run(_ work: @escaping @Sendable (NoopInkPress) -> Void) {
        perform(#selector(perform(work:)), on: thread, with: Work(work), waitUntilDone: false)
    }

    private final class Work: NSObject {
        let work: @Sendable (NoopInkPress) -> Void
        init(_ work: @escaping @Sendable (NoopInkPress) -> Void) { self.work = work }
    }

    @objc private func perform(work: Work) { autoreleasepool { work.work(self) } }

    func take(_ plan: NoopInkPlan, on layer: CAMetalLayer, size: CGSize, id: UUID) {
        nonisolated(unsafe) let layer = layer
        run { press in
            if let old = press.sheets[id] {
                press.sheets[id]?.stale = old.stale || old.size != size || !plan.looks(like: old.plan)
                press.sheets[id]?.plan = plan
                press.sheets[id]?.size = size
            } else {
                press.sheets[id] = Sheet(plan: plan, layer: layer, size: size)
            }
            press.refresh()
        }
    }

    func forget(_ id: UUID) {
        run { press in
            guard press.sheets.removeValue(forKey: id) != nil else { return }
            press.pace()
        }
    }

    /// Draws at once what rests with an old frame, and what has none yet.
    private func refresh() {
        for (id, sheet) in sheets where sheet.stale { autoreleasepool { draw(id, at: CACurrentMediaTime()) } }
        pace()
    }

    /// The clock runs only while something moves, and no faster than that needs.
    private func pace() {
        let paces = asleep ? [] : Set(sheets.values.compactMap(\.plan.every))
        ticks = ticks.filter { paces.contains($0.key) }
        guard let fastest = paces.min() else {
            link?.invalidate()
            link = nil
            return
        }
        if link == nil {
            link = CADisplayLink(target: self, selector: #selector(tick))
            link?.add(to: .current, forMode: .common)
        }
        // Paces that do not go into each other meet on the display's 60.
        let rate = Float(paces.count == 1 ? 1 / fastest : 60)
        if link?.preferredFrameRateRange.preferred != rate {
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        var due: Set<Double> = []
        for every in Set(sheets.values.compactMap(\.plan.every)) {
            // A display's step is never quite even.
            guard now - (ticks[every] ?? 0) > every - 0.004 else { continue }
            due.insert(every)
            ticks[every] = now
        }
        // The run loop frees nothing between two ticks by itself.
        for (id, sheet) in sheets { if let every = sheet.plan.every, due.contains(every) { autoreleasepool { draw(id, at: now) } } }
    }

    private func draw(_ id: UUID, at now: CFTimeInterval) {
        guard !asleep, let sheet = sheets[id] else { return }
        let plan = sheet.plan, scale = Double(plan.scale)
        let pixels = NoopInkPlan.pixels(sheet.size, plan.scale)
        guard pixels.width >= 1, pixels.height >= 1, pixels.width <= 8192, pixels.height <= 8192 else { return }
        let time = Date().timeIntervalSinceReferenceDate + now - CACurrentMediaTime()
        // Ease out: quick start, long settle, as `NoopSlotClock`.
        let x = min(1, max(0, (time - plan.appeared.timeIntervalSinceReferenceDate) / NoopInkPlan.drawIn))
        var pen = NoopInkPen()
        plan.drawing.draw(&pen, size: sheet.size, time: plan.still ? 0 : time, reveal: plan.settled ? 1 : 1 - pow(1 - x, 3))
        guard !(pen.marks.isEmpty && sheet.blank && !sheet.stale) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if sheet.layer.drawableSize != pixels { sheet.layer.drawableSize = pixels }
        CATransaction.commit()
        guard let drawable = sheet.layer.nextDrawable(), let work = queue.makeCommandBuffer() else { return }
        encode(pen.marks, to: drawable.texture, size: sheet.size, scale: scale, in: work)
        work.present(drawable)
        work.commit()
        sheets[id]?.stale = false
        sheets[id]?.blank = pen.marks.isEmpty
        if NoopLoopLog.on { count(String(describing: type(of: plan.drawing))) }
    }

    private func encode(_ marks: [NoopInkMark], to texture: MTLTexture, size: CGSize, scale: Double, in work: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let pipeline, let encoder = work.makeRenderCommandEncoder(descriptor: pass) else { return }
        if !marks.isEmpty, let buffer = device.makeBuffer(bytes: marks, length: marks.count * MemoryLayout<NoopInkMark>.stride) {
            var frame = SIMD4<Float>(Float(texture.width) / Float(scale), Float(texture.height) / Float(scale), Float(scale), 0)
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.setFragmentBuffer(buffer, offset: 0, index: 0)
            encoder.setVertexBytes(&frame, length: 16, index: 1)
            encoder.setFragmentBytes(&frame, length: 16, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: marks.count)
        }
        encoder.endEncoding()
    }

    /// With `--noop-loops-log`: what this thread drew, beside the page's clocks.
    private func count(_ name: String) {
        counts[name, default: 0] += 1
        let span = CACurrentMediaTime() - since
        guard span >= 5 else { return }
        for (name, count) in counts.sorted(by: { $0.key < $1.key }) {
            fputs("NOOP-INK \(name) \(String(format: "%.0f", Double(count) / span)) frames/s\n", stderr)
        }
        counts = [:]
        since = CACurrentMediaTime()
    }
}

extension NoopInkMark {
    /// The same shape on a canvas, for a picture that is drawn once.
    func paint(in context: GraphicsContext) {
        var context = context
        let half = CGSize(width: CGFloat(self.half.x), height: CGFloat(self.half.y))
        context.translateBy(x: CGFloat(centre.x), y: CGFloat(centre.y))
        context.rotate(by: .radians(Double(atan2(axis.y, axis.x))))
        func color(_ c: SIMD4<Float>) -> Color { Color(.sRGB, red: Double(c.x), green: Double(c.y), blue: Double(c.z), opacity: Double(c.w)) }
        let rect = CGRect(x: -half.width, y: -half.height, width: 2 * half.width, height: 2 * half.height)
        let ends = Gradient(colors: [color(from), color(to)])
        switch Shape(rawValue: shape) ?? .oval {
        case .oval:
            let path = Path(ellipseIn: rect)
            if line > 0 { return context.stroke(path, with: .color(color(from)), lineWidth: CGFloat(line)) }
            context.fill(path, with: from == to ? .color(color(from)) : .linearGradient(ends, startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
        case .streak:
            context.fill(Path(roundedRect: rect, cornerRadius: half.height),
                         with: .linearGradient(ends, startPoint: CGPoint(x: rect.minX + half.height, y: 0), endPoint: CGPoint(x: rect.maxX - half.height, y: 0)))
        case .box:
            context.fill(Path(rect), with: .linearGradient(ends, startPoint: CGPoint(x: rect.minX, y: 0), endPoint: CGPoint(x: rect.maxX, y: 0)))
        case .shaft:
            context.fill(Path(rect), with: .linearGradient(Gradient(colors: [color(from), color(to), color(from)]),
                                                           startPoint: CGPoint(x: rect.minX, y: 0), endPoint: CGPoint(x: rect.maxX, y: 0)))
        }
    }
}
#endif
