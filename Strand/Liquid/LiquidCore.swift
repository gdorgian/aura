//  LiquidCore.swift
//  NOOP · Liquid design language (experimental redesign)
//
//  The physics + motion foundation shared by every liquid element. Ported from the
//  HTML design prototype: a spring-damped surface that stays level with the world
//  as the device tilts, layered travelling waves, suspended metal flake, and splash
//  droplets. Pure value maths in a reference type so a SwiftUI Canvas can step it
//  each frame without writing @State during a view update.
//
//  Locked material: liquid glass carrying metal flake. Translucent colour, flake
//  that drifts and re-catches the light, a reflection that follows the tilt.

import SwiftUI
import StrandDesign   // NoopMotionState / QuietMotionPrefs — the shared quiet-motion gate
#if canImport(UIKit)
import UIKit
#endif
#if canImport(CoreMotion)
import CoreMotion
#endif

// MARK: - Motion: a single shared tilt source (no per-frame publishing)

/// One accelerometer/attitude source for the whole liquid layer. Reads are plain
/// property reads (NOT @Published) so the per-frame Canvas redraw — driven by
/// TimelineView — is what advances the picture, never a publish storm. Device
/// motion via CMMotionManager needs no permission prompt.
final class LiquidMotion {
    static let shared = LiquidMotion()

    /// Smoothed world tilt in radians, clamped. Mouse fallback is unused on device;
    /// on Mac Catalyst / simulator it simply stays flat, which reads fine.
    private(set) var tilt: Double = 0

    #if os(iOS)   // CMMotionManager is iOS/Catalyst only; CoreMotion imports on macOS but the class is unavailable there
    private let manager = CMMotionManager()
    /// Device-motion callbacks land here, OFF the main thread, so 60Hz sensor updates don't contend with
    /// the scroll + Canvas redraws on main. `tilt` is a single 8-byte Double (atomic read/write on ARM64),
    /// read from the Canvas draw on main — a one-frame-stale value is harmless for a decorative slosh.
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.noop.liquid.motion"
        q.qualityOfService = .userInteractive
        q.maxConcurrentOperationCount = 1
        return q
    }()
    #endif
    private var started = false
    private var refCount = 0

    private init() {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        // Stop at the app boundary. `onDisappear` is NOT called when the app is backgrounded, and
        // NOOP declares `bluetooth-central` + `location` background modes, so it keeps RUNNING
        // behind the lock screen while a strap is connected — which meant a decorative 60 Hz
        // accelerometer+gyro fusion kept being delivered all day for a picture nobody could see.
        // That is the always-on half of this cost; posing the Canvas still never touched it.
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                       object: nil, queue: .main) { [weak self] _ in self?.stop() }
        nc.addObserver(forName: UIApplication.willEnterForegroundNotification,
                       object: nil, queue: .main) { [weak self] _ in self?.startIfWanted() }
        // Live response to all three quiet signals, so flipping Low Power Mode / Reduce Motion /
        // the in-app toggle stops the sensor immediately rather than at the next screen change.
        nc.addObserver(forName: .NSProcessInfoPowerStateDidChange,
                       object: nil, queue: .main) { [weak self] _ in self?.syncToPolicy() }
        nc.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification,
                       object: nil, queue: .main) { [weak self] _ in self?.syncToPolicy() }
        nc.addObserver(forName: UserDefaults.didChangeNotification,
                       object: UserDefaults.standard, queue: .main) { [weak self] _ in self?.syncToPolicy() }
        #endif
    }

    /// The three signals that mean "no decorative motion", read imperatively. Views read
    /// `NoopMotionState` instead (it publishes, so they invalidate); this is the sensor's own read,
    /// off the same underlying facts, so the two can never disagree.
    static var quietNow: Bool {
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return true }
        if UserDefaults.standard.bool(forKey: QuietMotionPrefs.enabledKey) { return true }
        #if canImport(UIKit) && !os(watchOS)
        if UIAccessibility.isReduceMotionEnabled { return true }
        #endif
        return false
    }

    /// Ref-counted start/stop so the sensor only runs while a liquid screen is visible.
    ///
    /// The gate is checked HERE and not only at the view branch: a posed vessel renders from the
    /// static path and never calls this, but a future call site that forgets would otherwise
    /// re-arm a 60 Hz sensor the user has explicitly asked to be rid of.
    func acquire() {
        refCount += 1
        startIfWanted()
    }

    private func startIfWanted() {
        guard !started, refCount > 0, !LiquidMotion.quietNow else { return }
        started = true
        #if os(iOS) && !targetEnvironment(macCatalyst)
        guard manager.isDeviceMotionAvailable else { started = false; return }
        manager.deviceMotionUpdateInterval = 1.0 / 60.0
        manager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, _ in
            guard let self, let m = motion else { return }
            // roll ≈ side-to-side tilt of the phone held upright
            // #1004: scale the response by uprightness. `m.gravity` is the unit gravity vector in DEVICE
            // coords, so -gravity.y = dot(world-up, screen-up): 1 held upright, ~0 flat on a table or lying
            // down. Near flat, attitude roll is large-but-meaningless (the roll axis approaches the gravity
            // axis), which used to pin the liquid sideways in bed; attenuated, it settles LEVEL instead.
            let upright = LiquidMotion.uprightAttenuation(-m.gravity.y)
            let raw = max(-0.62, min(0.62, m.attitude.roll)) * upright
            self.tilt += (raw - self.tilt) * 0.18   // light smoothing
        }
        #endif
    }

    /// #1004 — pure uprightness → tilt-response attenuation, mirrored bit-for-bit on Android
    /// (LiquidMotion.kt `liquidUprightAttenuation`; golden vectors locked in LiquidUprightTest.kt).
    /// `uprightness` = how aligned screen-up is with world-up, in [-1, 1]: 1 upright portrait, 0 flat /
    /// landscape / lying sideways, -1 upside down. Smoothstep ramp over 0.25→0.65 so a normal handheld
    /// posture (phone reclined toward the face) keeps the full slosh and the response fades smoothly to
    /// level as the device approaches flat — no hard snap at a threshold. (The explicit follow-tilt on/off
    /// toggle stays on the roadmap; this is the always-on physical fix for near-flat use.)
    static func uprightAttenuation(_ uprightness: Double) -> Double {
        let t = max(0, min(1, (uprightness - 0.25) / 0.40))
        return t * t * (3 - 2 * t)
    }

    func release() {
        refCount = max(0, refCount - 1)
        guard refCount == 0 else { return }
        stop()
    }

    /// Stop the sensor but KEEP `refCount` — the screen is still mounted, we simply don't want the
    /// hardware running (backgrounded, or the user asked for quiet). `startIfWanted` resumes it.
    private func stop() {
        guard started else { return }
        started = false
        #if os(iOS) && !targetEnvironment(macCatalyst)
        manager.stopDeviceMotionUpdates()
        #endif
        tilt = 0
    }

    /// Re-evaluate after a Low Power Mode / Reduce Motion / in-app-toggle change.
    private func syncToPolicy() {
        if LiquidMotion.quietNow { stop() } else { startIfWanted() }
    }
}
