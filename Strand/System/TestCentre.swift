import Foundation
import StrandAnalytics

/// The read side of the retired Test Centre's per-domain switches. Nothing in the app sets them any more,
/// and launch removes the `testcentre.*` keys older builds wrote, so `active(_:)` reads false. It remains
/// only as the guard of the two BLE probes in `BLEManager` (`probeFeatureFlags`, `probeDeviceConfigValues`).
public enum TestCentre {

    private static let activePrefix = "testcentre.active."          // + domain.id  -> Bool

    private static let master = TestDomain.master

    /// The zero-cost gate. `if TestCentre.active(.sleep) { live.append(log:domain:) }`. `nonisolated`
    /// plus a single Bool read so an emitter on any actor pays almost nothing when the mode is off.
    public nonisolated static func active(_ d: TestDomain) -> Bool {
        if d == .universal { return anyActive }      // universal rides whatever mode is on
        if UserDefaults.standard.bool(forKey: activePrefix + master.id) { return true }  // master = all on
        return UserDefaults.standard.bool(forKey: activePrefix + d.id)
    }

    /// True when ANY non-universal mode is on (drives the "testing on" banner plus the universal traces).
    public nonisolated static var anyActive: Bool {
        TestDomain.allCases.contains {
            $0 != .universal && UserDefaults.standard.bool(forKey: activePrefix + $0.id)
        }
    }
}
