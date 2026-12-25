#if os(iOS)
import SwiftUI
import StrandFitness
import StrandAnalytics
import UniformTypeIdentifiers
import Security
import WhoopStore
import StrandImport
import StrandTraining

// MARK: - Shared Act 10 pieces

/// Act 10's HTML header is 34 pt tall at y=56, with an 18 pt outer inset. The
/// general back header adds top and bottom spacing for older acts, which moves
/// every Lift title and card down even when the screen's own inset is correct.
struct NoopLiftBackHeader: View {
    let label: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            NoopBackButton(action: action)

            NoopBackTitle(label)
            Spacer()
        }
        .padding(.horizontal, -2)
        // The enclosing 14 pt stack gap and this 2 pt make the HTML's
        // header-bottom 8 + content-top 8, without changing later card gaps.
        .padding(.bottom, 2)
    }
}

struct NoopLiftTitle: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.noopLocalized)
                .font(NoopHTMLFont.outfit(NoopType.title2, weight: .regular))
                .tracking(-0.625)
                .foregroundStyle(NoopHTMLColor.ink)
            Text(subtitle.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct NoopLiftSheetHeader: View {
    let label: String
    let trailing: String?
    let back: () -> Void
    var body: some View {
        HStack {
            Button(action: back) {
                Text(label.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.blueLight)
                    .frame(minHeight: 36)
                    .padding(.horizontal, 4)
            }
            .buttonStyle(NoopPlainHitStyle())
            Spacer()
            if let trailing {
                Text(trailing.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.blueLight)
            }
        }
    }
}

struct NoopLiftActionButton: View {
    let title: String
    var accent = true
    var warm = false
    var disabled = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(warm ? AnyShapeStyle(Color(hex: 0xF3C888)) : accent ? AnyShapeStyle(NoopActionFill(.blue, ink: true)) : AnyShapeStyle(NoopHTMLColor.inkSoft))
                .frame(maxWidth: .infinity)
                .frame(minHeight: 48)
                .background(
                    RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                        .fill(warm ? AnyShapeStyle(NoopHTMLColor.warm.opacity(0.10)) : accent ? AnyShapeStyle(NoopActionFill(.blue)) : AnyShapeStyle(Color.white.opacity(0.05)))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                        .strokeBorder(warm ? AnyShapeStyle(NoopHTMLColor.warm.opacity(0.34)) : accent ? AnyShapeStyle(NoopActionFill(.blue).opacity(0.50)) : AnyShapeStyle(Color.white.opacity(0.12)), lineWidth: 0.5)
                )
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.42 : 1)
    }
}

func liftClock(_ seconds: Int, long: Bool = false) -> String {
    let safe = max(0, seconds)
    if long { return String(format: "%d:%02d:%02d", safe / 3600, (safe / 60) % 60, safe % 60) }
    return String(format: "%d:%02d", safe / 60, safe % 60)
}

func liftWeight(_ kilograms: Double?, system: UnitSystem) -> String? {
    guard let kilograms else { return nil }
    let value = LiftFormat.shown(LiftFormat.display(fromKilograms: kilograms, system: system))
    return "\(value) \(LiftFormat.weightUnit(system))"
}

extension Date {
    var noopLiftDay: String { formatted(.dateTime.locale(AppLanguage.activeLocale).day().month(.abbreviated)) }
    var noopLiftTime: String { formatted(date: .omitted, time: .shortened) }
}

/// The lifting-import key is separate from Svea's provider key. It is device-only and the UI keeps
/// only the final four characters in memory; no preference or log receives the secret.
enum NoopHevyKeyStore {
    // Read at runtime: the signing bundle id lives only in the untracked secrets xcconfig and must
    // never appear in this public tree. It resolves to the same service name the key was saved under.
    private static let service = (Bundle.main.bundleIdentifier ?? "com.noopapp.noop") + ".hevy"
    private static let account = "read-only-api-key"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
    static func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func save(_ value: String) -> Bool {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let data = clean.data(using: .utf8) else { return false }
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }
    static func clear() { SecItemDelete(query as CFDictionary) }
}
#endif
