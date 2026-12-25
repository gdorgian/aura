#if os(iOS)
import SwiftUI

// MARK: - Placing a card on a photo
//
// Full screen, the photo edge to edge in its story shape and the card floating over it. One finger
// drags the card, two pinch it; it springs back inside the frame if let go too far out, and snaps to
// the centre line with a light tick. The placement is kept on the sheet, so every card swiped to
// afterwards lands in the same spot.

struct AuraSharePhotoEditor: View {
    let template: AuraShareTemplate
    let subject: AuraShareSubject
    let photo: UIImage?
    let showMark: Bool
    /// The strap's live pulse, when it is connected: offered as a chip on the photo.
    let liveBPM: Int?
    let ringStyle: NoopRingStyle
    @Binding var offset: CGSize
    @Binding var scale: CGFloat
    /// Whether the live pulse is stamped on the photo.
    @Binding var showsLive: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var dragStart: CGSize?
    @State private var pinchStart: CGFloat?
    @State private var snapped = false

    private static let scaleRange: ClosedRange<CGFloat> = 0.55...1.6

    var body: some View {
        GeometryReader { geo in
            let canvas = AuraShareCanvas.size(.story)
            let k = min(geo.size.width / canvas.width, (geo.size.height - 120) / canvas.height)
            VStack(spacing: NoopSpace.m) {
                ZStack {
                    AuraShareCardView(template: template, subject: subject, backdrop: .photo, format: .story,
                                      photo: photo, showMark: showMark, overlayOffset: offset, overlayScale: scale,
                                      liveBPM: showsLive ? liveBPM : nil, ringStyle: ringStyle)
                        .scaleEffect(k)
                        .frame(width: canvas.width * k, height: canvas.height * k)
                    // The centre guide shows only while the card is held there.
                    Rectangle().fill(NoopHTMLColor.ink.opacity(0.5)).frame(width: 1)
                        .opacity(snapped && dragStart != nil ? 1 : 0)
                        .accessibilityHidden(true)
                }
                .frame(width: canvas.width * k, height: canvas.height * k)
                .clipShape(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
                .contentShape(Rectangle())
                .gesture(drag(k: k, canvas: canvas).simultaneously(with: pinch))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(template.name) card on your photo")
                .accessibilityAdjustableAction { direction in
                    noopWithAnimation(NoopMotion.pop) {
                        scale = clampScale(scale + (direction == .increment ? 0.1 : -0.1))
                    }
                }

                HStack(spacing: NoopSpace.s) {
                    NoopActionButton(title: "Reset", systemImage: "arrow.counterclockwise", variant: .secondary,
                                     size: .medium, fullWidth: false) {
                        noopWithAnimation(NoopMotion.glide) { offset = .zero; scale = 1 }
                    }
                    if let liveBPM {
                        NoopChip(title: String(localized: "\(liveBPM) bpm"), systemImage: "heart.fill", isOn: showsLive, size: .medium) {
                            noopWithAnimation(NoopMotion.toggle) { showsLive.toggle() }
                        }
                        .accessibilityLabel(showsLive ? String(localized: "Remove live heart rate") : String(localized: "Add live heart rate, \(liveBPM) beats per minute"))
                    }
                    Spacer()
                    NoopActionButton(title: "Done", size: .medium, fullWidth: false) { dismiss() }
                }
                .padding(.horizontal, NoopSpace.l)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.vertical, NoopSpace.l)
        .background(Color.black.ignoresSafeArea())
        .sensoryFeedback(.impact(weight: .light), trigger: snapped) { _, now in now }
        .overlay(alignment: .top) {
            Text("Drag to move · pinch to resize")
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                .padding(.top, NoopSpace.xxs)
                .opacity(dragStart == nil && pinchStart == nil ? 1 : 0)
                .noopAnimation(NoopMotion.fade, value: dragStart == nil)
        }
    }

    // The finger moves the card in screen points; the card lives in canvas points, so divide by k.
    private func drag(k: CGFloat, canvas: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                let start = dragStart ?? offset
                if dragStart == nil { dragStart = offset }
                var x = start.width + v.translation.width / k
                let y = start.height + v.translation.height / k
                let near = abs(x) < 6
                if near { x = 0 }
                if near != snapped { snapped = near }
                offset = CGSize(width: x, height: y)
            }
            .onEnded { v in
                dragStart = nil
                snapped = false
                // Thrown or dropped past the edge: back inside, keeping some of the throw.
                let limitX = canvas.width * 0.42, limitY = canvas.height * 0.42
                let projected = CGSize(width: offset.width + (v.predictedEndTranslation.width - v.translation.width) / k * 0.2,
                                       height: offset.height + (v.predictedEndTranslation.height - v.translation.height) / k * 0.2)
                let target = CGSize(width: min(limitX, max(-limitX, projected.width)),
                                    height: min(limitY, max(-limitY, projected.height)))
                if target != offset { noopWithAnimation(NoopMotion.glide) { offset = target } }
            }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                let start = pinchStart ?? scale
                if pinchStart == nil { pinchStart = scale }
                // Past the range it resists instead of stopping dead.
                let raw = start * v.magnification
                let lo = Self.scaleRange.lowerBound, hi = Self.scaleRange.upperBound
                scale = raw < lo ? lo - (lo - raw) * 0.25 : raw > hi ? hi + (raw - hi) * 0.25 : raw
            }
            .onEnded { _ in
                pinchStart = nil
                let clamped = clampScale(scale)
                if clamped != scale { noopWithAnimation(NoopMotion.glide) { scale = clamped } }
            }
    }

    private func clampScale(_ s: CGFloat) -> CGFloat { min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, s)) }
}
#endif
