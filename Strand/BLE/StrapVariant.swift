import Foundation
import WhoopProtocol
import WhoopStore

/// Whether a paired 5-series strap is a 5.0 or an MG, kept from the last connection that proved it, so its name
/// stays exact while it is away. Names only: what needs an MG still asks the live link (`LiveState.whoop5Variant`).
enum StrapVariant {
    /// Per Bluetooth peripheral, as `FirmwareAttribution.prefKey` is: a second strap never lends its answer.
    static func prefKey(peripheralId: String?) -> String? {
        guard let p = peripheralId?.trimmingCharacters(in: .whitespaces), !p.isEmpty else { return nil }
        return "noop.strapVariant.\(p.lowercased())"
    }

    /// An unproven variant never replaces a proven one.
    static func remember(_ variant: Whoop5Variant, peripheralId: String?, defaults: UserDefaults = .standard) {
        guard variant != .unknown, let key = prefKey(peripheralId: peripheralId) else { return }
        defaults.setIfChanged(variant.label, forKey: key)
    }

    /// The strap's name: the wearer's own, else the exact model once known, else "WHOOP 5.0 / MG".
    static func name(of device: PairedDevice, defaults: UserDefaults = .standard) -> String {
        device.nickname ?? modelName(of: device, defaults: defaults)
    }

    /// The exact model, never the wearer's own name: what You and Strap controls show beside the drawing of it.
    static func modelName(of device: PairedDevice, defaults: UserDefaults = .standard) -> String {
        var device = device
        device.nickname = nil
        guard device.model == WhoopModel.whoop5mg.displayName,
              let key = prefKey(peripheralId: device.peripheralId), let variant = defaults.string(forKey: key)
        else { return device.displayName }
        return "WHOOP \(variant)"
    }
}
