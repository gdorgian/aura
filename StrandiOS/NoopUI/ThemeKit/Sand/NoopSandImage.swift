import SwiftUI

// MARK: - Sand on a page

/// The drawn pictures, at most `limit` bytes of them. One that is asked for twice at once is drawn once.
@MainActor
final class NoopSandStore {
    static let shared = NoopSandStore()
    /// A page's widest pictures are some 3 MB each.
    nonisolated static let limit = 24 * 1024 * 1024

    private final class Key: NSObject {
        let picture: NoopSandPicture
        init(_ picture: NoopSandPicture) { self.picture = picture }
        override var hash: Int { picture.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? Key)?.picture == picture }
    }

    private let held = NSCache<Key, CGImage>()
    private var drawing: [NoopSandPicture: Task<CGImage?, Never>] = [:]

    init(limit: Int = NoopSandStore.limit) { held.totalCostLimit = limit }

    func image(_ picture: NoopSandPicture) -> CGImage? { held.object(forKey: Key(picture)) }

    /// The picture, drawn off the main thread if it is not held.
    func drawn(_ picture: NoopSandPicture) async -> CGImage? {
        if let image = image(picture) { return image }
        if let running = drawing[picture] { return await running.value }
        let task = Task.detached(priority: .userInitiated) { picture.draw() }
        drawing[picture] = task
        let image = await task.value
        drawing[picture] = nil
        if let image { keep(image, for: picture) }
        return image
    }

    func keep(_ image: CGImage, for picture: NoopSandPicture) {
        held.setObject(image, forKey: Key(picture), cost: image.bytesPerRow * image.height)
    }
}

extension EnvironmentValues {
    /// Pictures are drawn in place, for a view that is saved as an image and cannot wait.
    @Entry var noopSandAtOnce = false
}

/// A picture of sand in its own size. Until it is drawn its place is empty; a new value keeps the old picture till then.
struct NoopSandImage: View {
    let picture: NoopSandPicture
    @Environment(\.noopSandAtOnce) private var atOnce
    @State private var drawn: CGImage?

    var body: some View {
        let size = picture.size, image = atOnce ? picture.draw() : NoopSandStore.shared.image(picture) ?? drawn
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.none)
            } else {
                Color.clear
            }
        }
        .frame(width: size.width, height: size.height)
        .task(id: picture) {
            guard !atOnce else { return }
            let image = await NoopSandStore.shared.drawn(picture)
            if !Task.isCancelled { drawn = image }
        }
        .accessibilityHidden(true)
    }
}

/// Gives a drawing the width it has, in whole points. Sand is made for one width and never stretched.
struct NoopSandWide<Content: View>: View {
    let height: CGFloat
    /// From one edge of the page to the other. It takes the column's width, so it widens nothing around it.
    var bleeds = false
    @ViewBuilder let content: (Int) -> Content

    var body: some View {
        if bleeds { Color.clear.frame(height: height).overlay { measured.noopPageWideBackdrop() } } else { measured }
    }

    private var measured: some View {
        GeometryReader { proxy in
            let width = Int(proxy.size.width)
            if width > 0 { content(width) }
        }
        .frame(height: height)
    }
}

// MARK: Bars

/// A bar of sand up to a value. The grey stretch is a target or a usual range, the white line its middle or another
/// value of yours to compare with.
struct NoopSandBar: View {
    /// 0…1; nil without a reading.
    let fill: Double?
    let ramp: NoopSandRamp
    var height: CGFloat = 17
    var zone: ClosedRange<Double>? = nil
    var mark: Double? = nil
    /// On a light panel.
    var lit = false
    var corner: CGFloat = 3.5
    var seed = 7
    @Environment(\.colorSchemeContrast) private var contrast

    /// 200 steps are finer than a grain on the widest bar.
    static func steps(_ fill: Double) -> Int { Int((min(1, max(0, fill)) * 200).rounded()) }
    static func thousandths(_ range: ClosedRange<Double>) -> ClosedRange<Int> {
        let from = Int((min(1, max(0, range.lowerBound)) * 1000).rounded())
        return from...max(from, Int((min(1, max(0, range.upperBound)) * 1000).rounded()))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        NoopSandWide(height: height) { width in
            NoopSandImage(picture: .bar(width: width, height: Int(height), fill: fill.map(Self.steps), ramp: ramp, zone: zone.map(Self.thousandths),
                                        lit: lit, seed: seed))
                .background { if contrast == .increased { Color(hex: lit ? 0x101012 : 0x242424) } }
                .clipShape(shape)
                .overlay(alignment: .leading) {
                    if let mark {
                        Rectangle().fill(.white).frame(width: 2, height: height + 7)
                            .offset(x: CGFloat(width) * CGFloat(min(1, max(0, mark))) - 1)
                    }
                }
        }
        .padding(.vertical, mark == nil ? 0 : 3.5)
        .flipsForRightToLeftLayoutDirection(true)
        .accessibilityHidden(true)
    }
}

/// The small lit pointer: where you are now. Its tip is `size / 2` under its middle.
struct NoopSandPointer: View {
    let color: Color
    var size: CGFloat = 14

    var body: some View {
        Canvas { context, box in
            let c = CGPoint(x: box.width / 2, y: box.height / 2), r = size / 2
            let light = Gradient(stops: [.init(color: color.opacity(0.42), location: 0), .init(color: color.opacity(0.3), location: 0.35),
                                         .init(color: color.opacity(0.08), location: 0.7), .init(color: color.opacity(0), location: 1)])
            context.fill(Path(ellipseIn: CGRect(origin: .zero, size: box)), with: .radialGradient(light, center: c, startRadius: 0, endRadius: box.width / 2))
            var tip = Path()
            tip.addLines([CGPoint(x: c.x - r + 1, y: c.y - r + 1), CGPoint(x: c.x + r - 1, y: c.y - r + 1), CGPoint(x: c.x, y: c.y + r)])
            tip.closeSubpath()
            context.fill(tip, with: .color(color))
            context.stroke(tip, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
        .frame(width: size * 3.4, height: size * 3.4)
        .accessibilityHidden(true)
    }
}

/// A scale in parts with one lit, and a dot at the reading.
struct NoopSandRange: View {
    let colors: [Color]
    /// The part the reading is in, and how far into it, 0…1.
    let at: Int
    let inside: Double

    /// Below, inside and above a range, for a place `fill` with the range `aim` on the same line.
    static func place(_ fill: Double, _ aim: ClosedRange<Double>) -> (at: Int, inside: Double) {
        if fill < aim.lowerBound { return (0, fill / max(aim.lowerBound, 0.001)) }
        if fill > aim.upperBound { return (2, (fill - aim.upperBound) / max(1 - aim.upperBound, 0.001)) }
        return (1, (fill - aim.lowerBound) / max(aim.upperBound - aim.lowerBound, 0.001))
    }

    var body: some View {
        Canvas { context, size in
            guard colors.indices.contains(at) else { return }
            let gap: CGFloat = 2, count = CGFloat(colors.count), wide = (size.width - gap * (count - 1)) / count, y = size.height / 2
            for (i, color) in colors.enumerated() {
                context.fill(Path(CGRect(x: CGFloat(i) * (wide + gap), y: y - 2.9, width: wide, height: 5.8)), with: .color(color.opacity(i == at ? 1 : 0.38)))
            }
            let x = CGFloat(at) * (wide + gap) + wide * CGFloat(min(1, max(0, inside))), color = colors[at]
            let p = CGPoint(x: min(size.width - 7, max(7, x)), y: y)
            func disc(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)) }
            context.fill(disc(15), with: .radialGradient(Gradient(colors: [color.opacity(0.45), color.opacity(0.14), color.opacity(0)]), center: p, startRadius: 5, endRadius: 15))
            context.fill(disc(7.6), with: .color(.black))
            context.fill(disc(5.6), with: .color(color))
        }
        .frame(height: 30)
        .flipsForRightToLeftLayoutDirection(true)
        .accessibilityHidden(true)
    }
}
