import Foundation
import WhoopProtocol

/// "Check for updates": one call to the project's PUBLIC releases API (GitHub), reading the latest
/// version number and comparing it to the installed one. Nothing about the user is sent, and it never
/// installs anything — on iOS no API permits that for a sideloaded app.
/// On iOS, an app not in English also reads the newest releases' `aura-notes.json` asset (translated notes).
///
/// Its callers are the Versions page and `UpdateWatch`, the automatic check, which runs after onboarding
/// and the Terms gate. It is ON by default and switching it off in Settings stops the request entirely.
///
/// This header previously said the read happened ONLY on a tap. That stopped being true the moment the
/// automatic caller was added, and a false claim here is worse than none: it is the file someone opens to
/// answer "does this app poll?". Documented for real in docs/PRIVACY_SECURITY.md §1.1c.
///
/// (Uses the network-client entitlement, which is otherwise only for the opt-in, off-by-default AI Coach.)
@MainActor
final class UpdateChecker {

    /// Noop Aura is released from its own fork; asking upstream would offer an Aura wearer plain NOOP.
    private static let endpoint = URL(string: "https://api.github.com/repos/gdorgian/aura/releases/latest")!

    /// One release read. Shared by the button and the automatic check (#1659) so there is exactly one
    /// copy of the endpoint, the headers and the parsing — a second copy is how the two would drift into
    /// disagreeing about what "latest" means.
    struct Release: Equatable {
        let version: String
        let url: URL
        let notes: String
    }

    static func fetchLatest() async -> Release? {
        do {
            var req = URLRequest(url: Self.endpoint, timeoutInterval: 12)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String,
                  let urlString = json["html_url"] as? String,
                  let url = URL(string: urlString) else { return nil }
            let bare = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            // Aura tags carry their build after the upstream version ("12.0.0-aura.1200"); the version
            // compared is the upstream one the release tracks.
            let latest = bare.components(separatedBy: "-").first ?? bare
            return Release(version: latest, url: url, notes: cleanNotes(json["body"] as? String ?? ""))
        } catch {
            return nil
        }
    }

    #if os(iOS)
    /// Every recent Aura release, betas included. `releases/latest` skips pre-releases, and Aura's
    /// betas are exactly the builds a wearer most needs to hear about.
    static func fetchAuraReleases() async -> [AuraRelease] {
        guard let url = URL(string: "https://api.github.com/repos/gdorgian/aura/releases?per_page=30") else { return [] }
        do {
            var req = URLRequest(url: url, timeoutInterval: 12)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
            return await withTranslations(list.compactMap { AuraRelease(gitHub: $0, cleanNotes: cleanNotes) })
        } catch {
            return []
        }
    }

    /// Each release's `aura-notes.json` (from 12.3.0), read once per run. Only an app not in English reads
    /// it, since the body holds the English notes, and only for the newest few releases.
    private static var translations: [URL: AuraReleaseNotes.Translations] = [:]

    private static func withTranslations(_ releases: [AuraRelease]) async -> [AuraRelease] {
        guard Bundle.main.preferredLocalizations.first?.hasPrefix("en") == false else { return releases }
        let wanted = releases.sorted { $0.build > $1.build }.prefix(5)
            .compactMap(\.translationsURL).filter { translations[$0] == nil }
        if !wanted.isEmpty {
            let fetched = await withTaskGroup(of: (URL, AuraReleaseNotes.Translations?).self) { group in
                for url in wanted { group.addTask { (url, await fetchTranslations(url)) } }
                var out: [URL: AuraReleaseNotes.Translations] = [:]
                for await (url, read) in group { if let read { out[url] = read } }
                return out
            }
            translations.merge(fetched) { $1 }
        }
        return releases.map { release in
            var release = release
            release.translations = release.translationsURL.flatMap { translations[$0] }
            return release
        }
    }

    /// Off the main actor: the download and the JSON decode.
    private nonisolated static func fetchTranslations(_ url: URL) async -> AuraReleaseNotes.Translations? {
        let req = URLRequest(url: url, timeoutInterval: 12)
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return AuraReleaseNotes.Translations(json: data)
    }
    #endif

    /// Turn a GitHub release body into a short, readable "what's new" for an inline preview: drop the
    /// "Downloads"/footer boilerplate, strip the heaviest markdown markers, and cap the length.
    static func cleanNotes(_ body: String) -> String {
        var s = body.components(separatedBy: "Downloads").first ?? body
        for marker in ["**", "## ", "# "] { s = s.replacingOccurrences(of: marker, with: "") }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count > 700 { s = String(s.prefix(700)).trimmingCharacters(in: .whitespacesAndNewlines) + "…" }
        return s
    }
}
