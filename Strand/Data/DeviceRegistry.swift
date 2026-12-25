import Foundation
import Combine
import WhoopStore

// MARK: - DeviceRegistry
//
// Observable @MainActor cache over the synchronous `DeviceRegistryStore` (device-foundation
// Task 5). The UI observes this for the paired-device list + the currently active device; the
// app's `deviceId` is sourced from `activeDeviceId` so it's "the active device's id" rather than
// the hardcoded "my-whoop" literal. Behaviour is unchanged today — migration v15 seeds a single
// 'my-whoop' row as `.active`, so the active id is still "my-whoop".
//
// `DeviceRegistryStore` is synchronous (its own GRDB queue, internally serialized), so the reads
// here are plain synchronous calls; we keep failures non-fatal and fall back to the seeded defaults.
@MainActor
final class DeviceRegistry: ObservableObject {
    /// All paired devices (any status), oldest-added first — the store's `all()` ordering.
    @Published private(set) var devices: [PairedDevice] = []
    /// The active device's id. Defaults to "my-whoop" so callers have a safe value before the
    /// first `reload()` and if the registry can't be read.
    @Published private(set) var activeDeviceId: String = "my-whoop"

    private let store: DeviceRegistryStore

    init(store: DeviceRegistryStore) {
        self.store = store
    }

    /// Load the device list and active id from the store. Best-effort: on any error the published
    /// values are left untouched (keeping the safe "my-whoop" fallback), never crashing.
    func reload() {
        guard let rows = try? store.all() else { return }
        devices = rows
        if let active = rows.first(where: { $0.status == .active })?.id {
            activeDeviceId = active
        }
    }

    // MARK: - UI mutations (Devices screen)
    //
    // Each op delegates to the synchronous store, then `reload()`s so the published `devices` /
    // `activeDeviceId` reflect the change and the UI updates. Best-effort: a store failure leaves the
    // published state untouched (we never crash the UI on a write error).

    /// Add or upsert a paired device (the Add wizard's chosen strap). Refreshes the published list.
    /// Returns the id the device lives under: a strap the registry already knows folds onto its row.
    @discardableResult
    func add(_ device: PairedDevice) -> String {
        let id = (try? store.add(device)) ?? device.id
        reload()
        return id
    }

    /// Make `id` the single active device. The store demotes whatever was active in the same
    /// transaction (invariant I1); changing `activeDeviceId` drives the `SourceCoordinator` to run the
    /// right live source.
    func setActive(_ id: String) {
        try? store.setActive(id)
        reload()
    }

    /// Archive (remove) a device: NOOP stops connecting to it, but its recorded data is kept. If the
    /// archived device was the active one, `activeDeviceId` is left as-is here — the caller decides the
    /// next active device (or leaves none active) and calls `setActive` explicitly.
    func archive(_ id: String) {
        try? store.archive(id)
        reload()
    }

    /// The wearer said `id` and `target` are one strap: move `id`'s recordings onto it and remove the
    /// duplicate row (aura#10, see `DeviceRegistryStore.merge`). Off the main thread, because the move
    /// re-keys every recording; then refreshes the published list. Best-effort.
    func merge(_ id: String, into target: String) async {
        let store = self.store
        let kept = await Task.detached { try? store.merge(id, into: target) }.value
        if let kept = kept ?? nil { StrapSteps.merge(id, into: target, kept: kept) }
        reload()
    }

    /// Rename a device. `name` nil/empty clears the nickname so it falls back to brand+model.
    func rename(_ id: String, to name: String?) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        try? store.rename(id, nickname: (trimmed?.isEmpty == false) ? trimmed : nil)
        reload()
    }

    /// Permanently FORGET a device: wipe all of its recorded data AND remove its registry entry, so a
    /// duplicate/stale strap disappears from the Devices list entirely. Today an archived ("Removed")
    /// row can only be re-activated or have its data wiped — never purged — so a duplicate strap lingers
    /// forever (issue #1193). Routes the heavy multi-table sample wipe through the `WhoopStore` actor
    /// (off-main, like `deleteDeviceData`), then removes the small `pairedDevice`/`device` registry rows
    /// and refreshes the published list. Best-effort: if the data wipe fails the registry row is left in
    /// place (we never leave orphaned recordings behind a removed row).
    func forget(_ id: String, store: WhoopStore) async {
        guard ImuSessionFileStore.shared.deleteDevice(id) else { return }
        do {
            try await store.deleteAllData(deviceId: id)
        } catch {
            return
        }
        IntelligenceEngine.forgetAnalyzeWatermark()
        try? self.store.remove(id)
        reload()
    }

    /// Adopt (or clear, when nil) the stable BLE identity for a device — the
    /// CBPeripheral.identifier.uuidString on iOS/Mac. Lets NOOP tell physical straps apart and map a
    /// connected peripheral back to its registry row. Refreshes the published list. Best-effort.
    /// A row that stamps a strap another row already holds folds onto it (see `DeviceRegistryStore.add`).
    func setPeripheralId(_ id: String, peripheralId: String?) {
        try? store.setPeripheralId(id, peripheralId: peripheralId)
        reload()
    }

    /// Stamp a device as seen right now — a real connect or disconnect, not every inbound packet, which
    /// would be a write per second for no more truth. Refreshes the published list. Best-effort. (#1527)
    func touchLastSeen(_ id: String, at ts: Int = Int(Date().timeIntervalSince1970)) {
        try? store.touchLastSeen(id, at: ts)
        reload()
    }

    /// Find the paired device that has adopted a given BLE peripheral, if any. A plain read of the
    /// store (no reload) — returns nil on any error or when no row has adopted that peripheral yet.
    func device(forPeripheralId peripheralId: String) -> PairedDevice? {
        (try? store.device(forPeripheralId: peripheralId)) ?? nil
    }
}
