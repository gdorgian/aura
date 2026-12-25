#if os(iOS)
import CoreMotion
import Foundation

/// The phone's tilt since the card appeared, -1...1 on each axis, eased so the light glides. Read it once per
/// frame (`start`, `read`), so nothing runs between frames, or `follow` it where drawing stops while the phone lies still.
@MainActor
final class NoopTilt {
    /// Made on first use: a view that holds a `NoopTilt` in its state makes a spare one each time it is built.
    private lazy var manager = CMMotionManager()
    private var origin: SIMD2<Double>?
    private var eased = SIMD2<Float>(0, 0)
    private var told = SIMD2<Float>(0, 0)
    private var moved: (@MainActor (SIMD2<Float>) -> Void)?

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        origin = nil
        manager.deviceMotionUpdateInterval = 1.0 / 60.0
        manager.startDeviceMotionUpdates()
    }

    /// Calls `moved` with the tilt when it has changed enough to see, and only then. Nothing without a gyro (Simulator).
    func follow(_ moved: @escaping @MainActor (SIMD2<Float>) -> Void) {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        origin = nil
        self.moved = moved
        manager.deviceMotionUpdateInterval = 1.0 / 60.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let attitude = motion?.attitude else { return }
            let now = SIMD2(attitude.roll, attitude.pitch)
            MainActor.assumeIsolated { self?.take(now) }
        }
    }

    private func take(_ now: SIMD2<Double>) {
        eased += (target(now) - eased) * 0.18
        let change = eased - told
        guard abs(change.x) > 0.006 || abs(change.y) > 0.006 else { return }
        told = eased
        moved?(eased)
    }

    func stop() {
        if manager.isDeviceMotionActive { manager.stopDeviceMotionUpdates() }
        moved = nil
    }

    /// Half a radian (about 30°) of tilt sweeps the light across the whole card.
    private func target(_ now: SIMD2<Double>) -> SIMD2<Float> {
        if origin == nil { origin = now }
        let d = (now - origin!) / 0.5
        return SIMD2(Float(max(-1, min(1, d.x))), Float(max(-1, min(1, d.y))))
    }

    func read(at date: Date) -> SIMD2<Float> {
        var target = SIMD2<Float>(0, 0)
        if let a = manager.deviceMotion?.attitude {
            target = self.target(SIMD2(a.roll, a.pitch))
        } else if !manager.isDeviceMotionAvailable {
            let s = date.timeIntervalSinceReferenceDate
            target = SIMD2(Float(sin(s * 0.7) * 0.7), Float(cos(s * 0.5) * 0.4))
        }
        eased += (target - eased) * 0.18
        return eased
    }
}
#endif
