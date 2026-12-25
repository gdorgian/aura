#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// The finger on Biscuit. SwiftUI's own drag loses to the scroll view or sheet around it, so the page moved under
/// the finger; this one takes the touch as it lands, and every pan under it waits.
struct BiscuitPress: UIViewRepresentable {
    enum Phase { case began, moved, ended, cancelled }
    /// Where the finger is and how far it has gone, both in Biscuit's own space.
    let onChange: (Phase, CGPoint, CGSize) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        view.addGestureRecognizer(BiscuitPressRecognizer())
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        (view.gestureRecognizers?.first as? BiscuitPressRecognizer)?.onChange = onChange
    }
}

final class BiscuitPressRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var onChange: ((BiscuitPress.Phase, CGPoint, CGSize) -> Void)?
    private var start = CGPoint.zero
    private var last = CGPoint.zero
    private weak var finger: UITouch?

    init() {
        super.init(target: nil, action: nil)
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard finger == nil, let touch = touches.first else {
            touches.forEach { ignore($0, for: event) }
            return
        }
        finger = touch
        start = touch.location(in: view); last = start
        state = .began
        onChange?(.began, start, .zero)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        last = finger.location(in: view)
        state = .changed
        onChange?(.moved, last, travel)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        finish(.ended)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        finish(.cancelled)
    }

    /// Also when the system ends it without a touch: Biscuit is always let go of.
    override func reset() {
        super.reset()
        if finger != nil { finger = nil; onChange?(.cancelled, last, travel) }
    }

    private var travel: CGSize { CGSize(width: last.x - start.x, height: last.y - start.y) }

    private func finish(_ phase: BiscuitPress.Phase) {
        finger = nil
        state = phase == .ended ? .ended : .cancelled
        onChange?(phase, last, travel)
    }

    func gestureRecognizer(_ own: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer
    }

    func gestureRecognizer(_ own: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { false }
}
#endif
