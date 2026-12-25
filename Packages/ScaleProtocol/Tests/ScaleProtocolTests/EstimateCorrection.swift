@testable import ScaleProtocol

/// The recordings hold the shared estimate from before two corrections of 25 Dec 2026: its bone share is now the cited
/// 5.6 % for everyone instead of 5.7 % (men) and 5.0 % (women), and a litre of body water counts as one kilogram
/// instead of 0.99513. Readings whose bone does not have the old share are no estimates and stay.
func correctedEstimate(_ recorded: [String: Any], male: Bool) -> [String: Any] {
    guard let lean = recorded["fatFreeMassKg"] as? Double, let bone = recorded["boneKg"] as? Double,
          let water = recorded["waterPercent"] as? Double, abs(bone - lean * (male ? 0.057 : 0.05)) < 1e-4 else { return recorded }
    var corrected = recorded
    corrected["boneKg"] = 0.056 * lean
    corrected["waterPercent"] = water / 0.99513
    return corrected
}
