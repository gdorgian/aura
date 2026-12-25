import SwiftUI

// MARK: - Neon's stills
//
// Colour, grain and drawing of a card, and each ring, are one finished picture per topic, size and screen scale. They
// are painted once, off the main thread, and only for what is on screen in Neon. Until a picture is there the card
// shows its plain gradient at the same size, so nothing moves when it arrives. No view paints, blurs or measures.

/// One picture to paint, by everything that shows in it.
enum NoopNeonStill: Hashable, Sendable {
    case card(NeonPicture, lit: Bool, pixels: CGFloat)
    case ring(NeonRing, side: CGFloat, pixels: CGFloat)

    func paint() -> CGImage? {
        switch self {
        case let .card(picture, lit, pixels): picture.image(lit: lit ? 1 : 0, pixels: pixels)
        case let .ring(ring, side, pixels): ring.picture(side, pixels: pixels)
        }
    }
}

/// Paints one picture at a time, for whoever still wants it when its turn comes.
private actor NoopNeonPainter {
    func paint(_ still: NoopNeonStill) -> CGImage? { Task.isCancelled ? nil : still.paint() }
}

/// The pictures kept for the next time their card comes on screen, the least used ones leaving first.
@MainActor final class NoopNeonStore {
    static let shared = NoopNeonStore()
    /// Two long pages of cards on the largest screen.
    static let limit = 64 << 20

    private struct Kept { let image: CGImage; var used: Int }
    private var kept: [NoopNeonStill: Kept] = [:]
    private var clock = 0
    private var bytes = 0
    /// Two, so a page fills quickly and other work keeps its cores.
    private let painters = [NoopNeonPainter(), NoopNeonPainter()]
    private var turn = 0
    /// What is being painted, for everyone who asks for it meanwhile.
    private var painting: [NoopNeonStill: Paint] = [:]
    /// Counts the times the store was emptied: a picture asked for before that is shown, not kept.
    private var round = 0

    @MainActor private final class Paint {
        let task: Task<CGImage?, Never>
        var waiting = 0
        init(_ task: Task<CGImage?, Never>) { self.task = task }
    }

    init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.empty() }
        }
    }

    var cost: Int { bytes }
    var count: Int { kept.count }
    var isPainting: Bool { !painting.isEmpty }
    /// Pictures begun so far.
    private(set) var begun = 0

    /// The picture if it is there already: a look in a dictionary, for a view's body.
    func ready(_ still: NoopNeonStill) -> CGImage? { kept[still]?.image }

    func image(_ still: NoopNeonStill) async -> CGImage? {
        clock += 1
        if kept[still] != nil {
            kept[still]?.used = clock
            return kept[still]?.image
        }
        let asked = round, paint = painting[still] ?? start(still)
        paint.waiting += 1
        let image = await withTaskCancellationHandler { await paint.task.value } onCancel: {
            Task { @MainActor in self.leave(paint, still) }
        }
        if painting[still] === paint { painting[still] = nil }
        guard let image else { return nil }
        // Whoever else waited for it may have put it there already.
        if let there = kept[still]?.image { return there }
        if asked == round { keep(image, for: still) }
        return image
    }

    private func start(_ still: NoopNeonStill) -> Paint {
        begun += 1
        turn = (turn + 1) % painters.count
        let painter = painters[turn], paint = Paint(Task { await painter.paint(still) })
        painting[still] = paint
        return paint
    }

    /// A card that went away: the last one out calls the painting off, if it has not begun.
    private func leave(_ paint: Paint, _ still: NoopNeonStill) {
        paint.waiting -= 1
        guard paint.waiting == 0, painting[still] === paint else { return }
        paint.task.cancel()
        painting[still] = nil
    }

    func keep(_ image: CGImage, for still: NoopNeonStill) {
        clock += 1
        kept[still] = Kept(image: image, used: clock)
        bytes += image.bytesPerRow * image.height
        while bytes > Self.limit, kept.count > 1, let oldest = kept.min(by: { $0.value.used < $1.value.used }) {
            kept[oldest.key] = nil
            bytes -= oldest.value.image.bytesPerRow * oldest.value.image.height
        }
    }

    /// On a memory warning, and when the wearer leaves Neon. A card on screen holds its own picture until it goes.
    func empty() {
        kept = [:]
        bytes = 0
        round += 1
    }
}

/// A still at its size, or `plain` until it has been painted. A card that changes its size keeps the old picture
/// until the new one is there. After a memory warning the cards outside the screen let theirs go as well.
struct NoopNeonImage<Plain: View>: View {
    let still: NoopNeonStill
    @ViewBuilder var plain: Plain
    @State private var last: CGImage?
    @State private var dropped = false
    @State private var seen = Seen()

    /// Whether the card is on screen; no view reads it, so scrolling redraws nothing.
    private final class Seen { var now = true }

    var body: some View {
        Group {
            if !dropped, let image = NoopNeonStore.shared.ready(still) ?? last {
                Image(decorative: image, scale: 1).resizable()
            } else {
                plain
            }
        }
        .task(id: dropped ? nil : still) {
            guard !dropped else { return }
            // A size that is still changing under a finger or an opening card asks for one picture, at its end.
            if last != nil, NoopNeonStore.shared.ready(still) == nil {
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            }
            if let image = await NoopNeonStore.shared.image(still), !Task.isCancelled { last = image }
        }
        .onDisappear { last = nil }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            if !seen.now { last = nil; dropped = true }
        }
        .modifier(NoopSlotVisibility(onScreen: Binding(get: { seen.now }, set: { seen.now = $0; if $0, dropped { dropped = false } })))
    }
}

/// The surface of a card in Neon: its topic's drawing where the card says where its words stand, and the calm fill
/// of the same topic for every other card.
struct NoopNeonGround: View {
    let topic: NeonTopic
    /// Off on a day without data: the drawing stays dark.
    var lit = true
    /// The busy cards that set all their words in white keep the drawing a little lighter.
    var whiteWords = false
    /// Off until the card knows what it shows: the plain colours, and no picture yet.
    var loaded = true
    /// Where the words stand on a card of this size. Nil is the calm fill.
    var words: ((CGSize) -> NeonWords)? = nil
    static let radius: CGFloat = 28
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        GeometryReader { room in
            let size = Self.size(room.size, calm: words == nil)
            let plain = LinearGradient(colors: words == nil ? [topic.plain.calmLeft, topic.plain.calmRight] : [topic.plain.left, topic.plain.right],
                                       startPoint: .leading, endPoint: .trailing)
            if !loaded {
                plain
            } else if size.width > 1, size.height > 1 {
                NoopNeonImage(still: .card(picture(size), lit: lit, pixels: size.height > 320 ? min(2, scale) : scale)) { plain }
                    // A card taller than the tallest picture stretches it, so its foot has a ground too.
                    .frame(width: size.width, height: max(size.height, room.size.height))
            }
        }
        .clipShape(shape)
        // The edge catches a little of the light, strongest at the top.
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
        .accessibilityHidden(true)
    }

    private func picture(_ size: CGSize) -> NeonPicture {
        if let words { return NeonPicture(topic: topic, size: size, words: words(size)) }
        return NeonPicture(topic: topic, size: size, calm: true, ceiling: whiteWords ? nil : NeonPicture.anywhere)
    }

    /// Whole points. A calm card's height goes in steps, cut at its foot, so one more line of text or an opening list
    /// seldom needs a new picture.
    static func size(_ room: CGSize, calm: Bool) -> CGSize {
        let height = calm ? min(1000, (room.height / 40).rounded(.up) * 40) : room.height.rounded(.up)
        return CGSize(width: room.width.rounded(.up), height: height)
    }
}

extension NeonTopic {
    /// The mean colours of the drawn card and of the calm one at their left and right sides, for the moment before
    /// the picture is there. Taken from the pictures themselves.
    var plain: (left: Color, right: Color, calmLeft: Color, calmRight: Color) {
        let c: (UInt32, UInt32, UInt32, UInt32) = switch self {
        case .sleep: (0x4735B4, 0x5853C8, 0x201A5E, 0x231F61)
        case .vitals: (0xBE5213, 0xF3A955, 0x452618, 0x452C1B)
        case .stress: (0xA42D4B, 0xBF5671, 0x4E142A, 0x51192F)
        case .workout: (0x1D4EB6, 0x405FCC, 0x10265D, 0x152760)
        case .journal: (0x993B76, 0xBD6292, 0x4A1736, 0x4F1D38)
        case .water: (0x05678E, 0x2D8CB8, 0x0B2D50, 0x0C3155)
        case .food: (0x236B3A, 0x6C9A3B, 0x1B2D20, 0x27331C)
        case .heart: (0xA01D51, 0xD85069, 0x4D102B, 0x56172D)
        case .steps: (0x0C6A58, 0x39977D, 0x192D28, 0x1C322B)
        case .energy: (0x87520F, 0xD28C35, 0x352617, 0x402E19)
        case .weight: (0x4C5085, 0x726794, 0x232535, 0x2A2837)
        case .alarm: (0x2E2F73, 0x9A6C99, 0x191D31, 0x322736)
        case .supplements: (0x753499, 0xB0758D, 0x301F3C, 0x392931)
        case .sober: (0x1D5E65, 0x7F9B8F, 0x192A2C, 0x29312E)
        case .day: (0x3E2F6D, 0x985E6D, 0x201A42, 0x37243C)
        case .hrv: (0x225582, 0x5997B7, 0x10284E, 0x153152)
        case .breathing: (0x305AA7, 0x7C91D5, 0x132958, 0x1F2F5A)
        case .temperature: (0x9F412E, 0xC96753, 0x3E221D, 0x432821)
        case .debt: (0x4A2D89, 0xB5759C, 0x221752, 0x382352)
        case .bedtime: (0x1F367F, 0x8C6794, 0x171B50, 0x2A2154)
        case .strength: (0x376C25, 0x609947, 0x192F0E, 0x1B320E)
        }
        return (Color(hex: c.0), Color(hex: c.1), Color(hex: c.2), Color(hex: c.3))
    }
}
