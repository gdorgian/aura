import Foundation
import SwiftUI
import UIKit
import UserNotifications
import PhotosUI
import AVFoundation
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: Manage straps

extension NoopAct5Screens {
    @ViewBuilder
    var devicesScreen: some View {
        liveDevicesScreen
    }

    // MARK: Manage straps, measured

    var liveDevices: [PairedDevice] { NoopStraps.paired(model.deviceRegistry?.devices ?? []) }

    var liveDevicesScreen: some View {
        let registry = model.deviceRegistry
        let relative = RelativeDateTimeFormatter()
        let devices = liveDevices
        return NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 13) {
                act5BackHeader("Strap controls") { navigation.back(or: .strap) }
                // A split window (the iPhone Duo open): Settings' pages before the fold, this page after it.
                settingsSidebar()
            } content: {
                pageCopy("Aura can hold several bands and remembers each one's nights. Only one is connected at a time.")
                    .padding(.bottom, 5)

                VStack(spacing: 10) {
                    ForEach(devices, id: \.id) { device in
                        let isActive = device.id == registry?.activeDeviceId
                        let connectedHere = isActive && live.connected
                        let meta = connectedHere
                            ? [battery.map { "\($0)%" }, live.encryptedBond ? String(localized: "encrypted") : nil].compactMap { $0 }.joined(separator: " \u{00B7} ")
                            : String(localized: "last seen \(relative.localizedString(for: Date(timeIntervalSince1970: TimeInterval(device.lastSeenAt)), relativeTo: Date()))")
                        liveDeviceCard(device, meta: meta, active: connectedHere, isActive: isActive,
                                       canMerge: DeviceRegistryStore.mergeTarget(for: device, in: devices) != nil)
                    }
                }

                if let deviceNotice {
                    Text(deviceNotice.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(Color(hex: 0x8FE3B4))
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Self.green.opacity(0.09), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous).stroke(Self.green.opacity(0.25), lineWidth: 0.5))
                }

                Button { navigation.push(.pair) } label: {
                    Label("Pair a new strap", systemImage: "plus")
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopActionFill(.blue, ink: true))
                        .frame(maxWidth: .infinity).frame(minHeight: 54)
                        .background(NoopActionFill(.blue), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: NoopAccent.page(.blue).fill.opacity(0.26), radius: 12, y: 8)
                }
                .buttonStyle(NoopHTMLPressStyle())

                Button { model.scan() } label: {
                    Label("Re-scan for straps", systemImage: "arrow.triangle.2.circlepath")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .frame(maxWidth: .infinity).frame(minHeight: 50)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous).stroke(Color.white.opacity(0.11), lineWidth: 0.5))
                }
                .buttonStyle(NoopHTMLPressStyle())

                Text("Forgetting a strap removes the pairing, not the nights. Its history stays in your record and stays in your export.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk()).lineSpacing(4).padding(.horizontal, 2)
            }
        }
        // aura#10: one strap listed twice (an old pairing beside a fresh one). Only the wearer knows they are
        // one band, so the merge asks first; the store refuses archived rows and other families.
        .confirmationDialog("Merge into one strap?", isPresented: Binding(get: { mergeAsk != nil },
                                                                         set: { if !$0 { mergeAsk = nil } }),
                            titleVisibility: .visible, presenting: mergeAsk) { device in
            Button("Merge") {
                mergeAsk = nil
                guard let target = DeviceRegistryStore.mergeTarget(for: device, in: liveDevices) else { return }
                Task {
                    await model.deviceRegistry?.merge(device.id, into: target.id)
                    deviceNotice = String(localized: "Merged. \(StrapVariant.name(of: target).noopLocalized) now holds all the nights of both rows.")
                }
            }
            Button("Cancel", role: .cancel) { mergeAsk = nil }
        } message: { device in
            let target = DeviceRegistryStore.mergeTarget(for: device, in: liveDevices)
            Text("Its recordings move onto \(target.map { StrapVariant.name(of: $0).noopLocalized } ?? "the other row"). This row is removed. Nothing is deleted.")
        }
    }

    func liveDeviceCard(_ device: PairedDevice, meta: String, active: Bool, isActive: Bool, canMerge: Bool) -> some View {
        let isWhoop4 = device.model.contains("4.0")
        // One rename for the button and the keyboard's Done key.
        let rename = {
            let value = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            model.ble.renameStrap(value)
            model.deviceRegistry?.rename(device.id, to: value)
            renameDraft = ""
            deviceNotice = String(localized: "Renamed to \(value). The strap is rebooting to apply it.")
        }
        return NoopHTMLCard(radius: 22, padding: 16, tint: active ? NoopHTMLColor.blue : nil) {
            VStack(alignment: .leading, spacing: 15) {
                HStack(spacing: 12) {
                    NoopCanonicalGlyph(name: .watch, size: 22, color: active ? NoopHTMLColor.blue : Color(hex: 0x7F8A85))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(StrapVariant.name(of: device).noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        if !meta.isEmpty {
                            Text(meta.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(Color(hex: 0x7F8A85))
                        }
                    }
                    // The name takes the room the pill leaves, and the pill stays on one line: sharing the row
                    // evenly left one Georgian letter alone under the pill's word (Duo review, 17 Dec 2026).
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Linked but not encrypted (a WHOOP 4.0 whose bond is refused) is not "Connected": nothing syncs.
                    NoopPill(text: active ? (live.encryptedBond ? "Connected" : "Not encrypted") : "Paired",
                             color: active ? (live.encryptedBond ? NoopHTMLColor.blueLight : NoopHTMLColor.amber) : NoopHTMLColor.copy)
                        .fixedSize()
                }
                HStack(spacing: 7) {
                    Button {
                        if active {
                            model.ble.disconnect()
                            deviceNotice = String(localized: "\(StrapVariant.name(of: device).noopLocalized) is disconnected. Its pairing and history remain.")
                        } else {
                            model.deviceRegistry?.setActive(device.id)
                            model.ble.reconnect()
                            deviceNotice = String(localized: "\(StrapVariant.name(of: device).noopLocalized) is now the connected strap.")
                        }
                    } label: {
                        Text(active ? "Disconnect" : "Switch to this")
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(active ? NoopHTMLColor.inkSoft : NoopHTMLColor.blueLight)
                            .frame(maxWidth: .infinity).frame(minHeight: 44)
                            .background(active ? Color.white.opacity(0.05) : NoopHTMLColor.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(active ? Color.white.opacity(0.11) : NoopHTMLColor.blue.opacity(0.34), lineWidth: 0.5))
                    }
                    .buttonStyle(NoopHTMLPressStyle())

                    Button {
                        // Archive, never `forget`: the registry's forget deletes the recorded nights,
                        // and the design promises the pairing goes while the history stays.
                        if isActive { model.ble.forgetDevice(device.peripheralId) }
                        model.deviceRegistry?.archive(device.id)
                        deviceNotice = "Pairing forgotten. Its history remains in your record and export."
                    } label: {
                        Text("Forget")
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xF3A472))
                            .padding(.horizontal, 18).frame(minHeight: 44)
                            .background(NoopHTMLColor.amber.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(NoopHTMLColor.amber.opacity(0.26), lineWidth: 0.5))
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                }
                if canMerge {
                    Button { mergeAsk = device } label: {
                        Text("Same strap? Merge")
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.inkSoft)
                            .frame(maxWidth: .infinity).frame(minHeight: 44)
                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.11), lineWidth: 0.5))
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                }
                if isWhoop4 && active {
                    HStack(spacing: 9) {
                        TextField("a name for this band", text: $renameDraft)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(NoopHTMLColor.inkSoft)
                            .padding(.horizontal, 13).frame(height: 40)
                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.1), lineWidth: 0.5))
                            .submitLabel(.done)
                            .onSubmit(rename)
                        Button("Rename", action: rename)
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.blueLight)
                        .padding(.horizontal, 15).frame(height: 40)
                        .background(NoopHTMLColor.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(NoopHTMLColor.blue.opacity(0.34), lineWidth: 0.5))
                    }
                    Text("A 4.0 can be renamed over Bluetooth — useful for a second-hand band still carrying its old owner's name. The strap reboots to apply it.")
                        .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk()).lineSpacing(3)
                }
            }
        }
    }

}
