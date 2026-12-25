#if os(iOS)
import StrandAnalytics
import StrandDesign
import simd
import SwiftUI

// MARK: - A Sober chip on screen (23 Dec 2026)
//
// The medal shader draws every chip (`NoopChipPress`). Only the chip in the hand is live: it draws while a finger or the
// tilt moves it, and stops at rest. Every other chip is a still, made once.

/// The live chip. Animates its light. Until its metal is struck the still lies in its place.
struct NoopChipFace: View, Animatable {
    let chip: SoberChip
    let metal: NoopChipMetal?
    let size: CGFloat
    let attitude: simd_quatd
    var light = CGPoint.zero
    /// A year's ring still open, before the click that closes it.
    var open = false

    var animatableData: CGPoint.AnimatableData {
        get { light.animatableData }
        set { light.animatableData = newValue }
    }

    var body: some View {
        ZStack {
            if let metal {
                NoopChipSurface(medal: open ? metal.open ?? metal.closed : metal.closed, attitude: attitude, light: light)
            } else {
                // The case's own still, made already, so nothing is waited for.
                NoopChipStill(chip: chip, size: NoopChipCase.side)
                    .scaleEffect(size / NoopChipPress.fill / NoopChipCase.side)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The stills, made once each and kept in memory only: by milestone and size. A still shows the front,
/// so nothing the wearer wrote is ever in here.
nonisolated enum NoopChipStills {
    private final class Kept: @unchecked Sendable {
        let images = NSCache<NSString, UIImage>()
        init() { images.countLimit = 80 }
    }
    private static let kept = Kept()

    private static func key(_ chip: SoberChip, _ size: CGFloat) -> NSString { "\(chip.days) \(size)" as NSString }
    /// Three pixels a point everywhere, so an exported card finds the still that was made for it.
    private static let scale: CGFloat = 3

    /// The still if it was made already.
    static func made(_ chip: SoberChip, size: CGFloat) -> UIImage? {
        kept.images.object(forKey: key(chip, size))
    }

    /// The still, made now if it has to be.
    @discardableResult
    static func still(_ chip: SoberChip, size: CGFloat) -> UIImage? {
        if let made = made(chip, size: size) { return made }
        guard let picture = NoopChipPress.shared.still(chip, side: Int((size * scale).rounded()), detail: .init(size)) else { return nil }
        let image = UIImage(cgImage: picture, scale: scale, orientation: .up)
        kept.images.setObject(image, forKey: key(chip, size))
        return image
    }
}

/// A chip as a still: 96 pt in the case, 56 and 36 on cards, larger on a share card and in the trophy sheet.
struct NoopChipStill: View {
    let chip: SoberChip
    var size: CGFloat = 96
    @State private var drawn: UIImage?

    private struct Asked: Hashable { let chip: SoberChip, size: CGFloat }

    var body: some View {
        ZStack {
            if let image = NoopChipStills.made(chip, size: size) ?? drawn {
                Image(uiImage: image).resizable()
            }
        }
        .frame(width: size, height: size)
        .task(id: Asked(chip: chip, size: size)) {
            let asked = Asked(chip: chip, size: size)
            guard NoopChipStills.made(chip, size: size) == nil else { return }
            let image = await NoopDrawing.done { NoopChipStills.still(asked.chip, size: asked.size) }
            if !Task.isCancelled { drawn = image }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: NoopChipText.name(chip)))
    }
}

/// The live chip: a finger turns it every way, a flick spins it, and it settles on a face; the tilt moves its light.
/// Reduce Motion: it stands still under a fixed light and a tap turns it over with a cross-fade.
struct NoopChipInHand: View {
    let chip: SoberChip
    let metal: NoopChipMetal?
    /// The back is up.
    @Binding var turned: Bool
    var size: CGFloat = 300
    var open = false
    /// Turned by the moment while it lands; the hand takes over at rest.
    var landing: NoopChipPose?
    var sweep: CGFloat = 0
    /// On its way back into the case: the front comes round.
    var leaving = false
    /// A finger took hold of it.
    let touched: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared
    @State private var turner = NoopTurner(NoopCoinTurn())
    @State private var light = CGPoint.zero
    @State private var tilt = NoopTilt()

    var body: some View {
        let still = motion.poseStill(reduceMotion)
        ZStack {
            if reduceMotion {
                NoopChipFace(chip: chip, metal: metal, size: size, attitude: NoopCoinTurn.standing(turned), open: open)
                    .id(turned)
                    .transition(.opacity)
            } else {
                NoopChipFace(chip: chip, metal: metal, size: size, attitude: landing?.attitude ?? turner.turn.attitude,
                             light: CGPoint(x: light.x + sweep, y: light.y), open: open)
            }
        }
        .overlay {
            if reduceMotion {
                Color.clear.contentShape(Circle()).onTapGesture {
                    touched()
                    withAnimation(NoopMotion.fade) { turned.toggle() }
                }
            } else {
                NoopTurnPad(turner: turner, on: landing == nil && !leaving)
            }
        }
        .onAppear {
            turner.change { $0.lie(on: turned) }
            turner.touched = touched
            NoopHaptics.prepare()
            if !still { follow() }
        }
        .onDisappear { tilt.stop(); turner.stop() }
        .onChange(of: turner.turn.backUp) { _, back in if back != turned { turned = back } }
        // Turned from outside: VoiceOver, or a chip that is shown its back up.
        .onChange(of: turned) { _, back in
            guard !leaving, turner.turn.backUp != back else { return }
            guard reduceMotion else { turner.change { $0.turnOver(to: back) }; return }
            NoopHaptics.turned(edge: false)
            turner.change { $0.lie(on: back) }
        }
        .onChange(of: leaving) { _, now in
            guard now else { return }
            tilt.stop()
            withAnimation(reduceMotion ? NoopMotion.fade : nil) { turned = false }
            turner.change { if reduceMotion { $0.lie(on: false) } else { $0.turnOver(to: false, push: 0) } }
            withAnimation(NoopMotion.shrink) { light = .zero }
        }
        .onChange(of: still) { _, now in if now { tilt.stop(); light = .zero } else { follow() } }
    }

    private func follow() {
        tilt.follow { light = CGPoint(x: CGFloat($0.x) * 2.6, y: CGFloat(-$0.y) * 2) }
    }
}
#endif
