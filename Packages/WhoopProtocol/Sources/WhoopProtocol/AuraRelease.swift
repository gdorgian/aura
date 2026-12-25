import Foundation

/// One published Noop Aura release, read from the fork's GitHub releases.
///
/// Aura ships many builds on one upstream version ("v12.0.0-aura.1206", then a beta
/// "v12.0.0-aura.1220"), so the version alone can never say a release is new: the build number does.
/// Comparing only the upstream version is how the bell stayed silent through every Aura beta.
public struct AuraRelease: Equatable, Sendable {

    public enum Kind: String, Equatable, Sendable {
        /// A pre-release: try it and report.
        case beta
        /// A new major version over the installed one (13.x over 12.x).
        case major
        /// Any other release.
        case release
    }

    public let version: String
    public let build: Int
    public let prerelease: Bool
    public let name: String
    public let url: URL
    public let notes: String
    /// The release's body as written, for `AuraReleaseNotes`.
    public let body: String
    /// The unsigned IPA attached to the release, when there is one.
    public let ipaURL: URL?
    public let ipaName: String?
    public let ipaSize: Int64
    /// The release's `aura-notes.json` asset (from 12.3.0): its notes in every language of the app.
    public let translationsURL: URL?
    /// That asset, once the app has read it. Nil until then, and for releases without one.
    public var translations: AuraReleaseNotes.Translations?

    /// The asset's name on GitHub; `Tools/aura-release.sh` uploads it with that name.
    public static let translationsAsset = "aura-notes.json"

    public init(version: String, build: Int, prerelease: Bool, name: String, url: URL, notes: String,
                body: String = "", ipaURL: URL? = nil, ipaName: String? = nil, ipaSize: Int64 = 0,
                translationsURL: URL? = nil) {
        self.version = version
        self.build = build
        self.prerelease = prerelease
        self.name = name
        self.url = url
        self.notes = notes
        self.body = body
        self.ipaURL = ipaURL
        self.ipaName = ipaName
        self.ipaSize = ipaSize
        self.translationsURL = translationsURL
    }

    /// One release from GitHub's JSON. Nil for a draft, a tag that is not Aura's, or a malformed entry.
    public init?(gitHub json: [String: Any], cleanNotes: (String) -> String = { $0 }) {
        let assets = json["assets"] as? [[String: Any]] ?? []
        let ipa = assets.first { ($0["name"] as? String)?.hasSuffix(".ipa") == true }
        guard json["draft"] as? Bool != true,
              let tag = json["tag_name"] as? String,
              let parsed = Self.parseTag(tag) ?? Self.parsePlainTag(tag, ipaName: ipa?["name"] as? String),
              let page = (json["html_url"] as? String).flatMap(URL.init(string:)) else { return nil }
        let body = json["body"] as? String ?? ""
        // Only GitHub's own download host: this is a file the wearer will go on to sign and install.
        func gitHubLink(_ asset: [String: Any]?) -> URL? {
            (asset?["browser_download_url"] as? String).flatMap(URL.init(string:))
                .flatMap { $0.scheme == "https" && $0.host == "github.com" ? $0 : nil }
        }
        let link = gitHubLink(ipa)
        self.init(version: parsed.version, build: parsed.build,
                  prerelease: json["prerelease"] as? Bool ?? false,
                  name: json["name"] as? String ?? "",
                  url: page, notes: cleanNotes(body), body: body,
                  ipaURL: link, ipaName: link == nil ? nil : ipa?["name"] as? String,
                  ipaSize: (ipa?["size"] as? NSNumber)?.int64Value ?? 0,
                  translationsURL: gitHubLink(assets.first { $0["name"] as? String == Self.translationsAsset }))
    }

    /// The releases this wearer's channel gets: full releases, and betas only when asked for.
    public static func onChannel(_ releases: [AuraRelease], betas: Bool) -> [AuraRelease] {
        betas ? releases : releases.filter { !$0.prerelease }
    }

    /// "v12.0.0-aura.1220" → ("12.0.0", 1220). Nil for any tag that is not an Aura one.
    public static func parseTag(_ tag: String) -> (version: String, build: Int)? {
        var t = Substring(tag.trimmingCharacters(in: .whitespaces))
        if t.first == "v" || t.first == "V" { t = t.dropFirst() }
        let parts = t.components(separatedBy: "-aura.")
        guard parts.count == 2, !parts[0].isEmpty, let build = Int(parts[1]) else { return nil }
        return (parts[0], build)
    }

    /// From 12.1.0 a release is tagged by its version alone ("v12.1.0", "v12.1.1"), and its build rides the
    /// IPA's name ("Noop-Aura-iOS-unsigned-v12.1.0-aura.1238.ipa"). Nil without both.
    public static func parsePlainTag(_ tag: String, ipaName: String?) -> (version: String, build: Int)? {
        var t = Substring(tag.trimmingCharacters(in: .whitespaces))
        if t.first == "v" || t.first == "V" { t = t.dropFirst() }
        let parts = t.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              let name = ipaName, name.hasSuffix(".ipa"),
              let marker = name.range(of: "-aura.", options: .backwards),
              let build = Int(name[marker.upperBound...].dropLast(4)) else { return nil }
        return (String(t), build)
    }

    /// How this release stands against what is installed.
    public func kind(installedVersion: String) -> Kind {
        if prerelease { return .beta }
        let mine = VersionCheck.segments(installedVersion).first ?? 0
        let theirs = VersionCheck.segments(version).first ?? 0
        return theirs > mine ? .major : .release
    }

    /// What the bell should announce: the newest full release past the installed build, and the newest
    /// beta past both, newest first. One row per channel, so a run of betas reads as one, not five.
    public static func announcements(_ releases: [AuraRelease], installedBuild: Int) -> [AuraRelease] {
        let newer = releases.filter { $0.build > installedBuild }.sorted { $0.build > $1.build }
        let stable = newer.first { !$0.prerelease }
        let beta = newer.first { $0.prerelease && $0.build > (stable?.build ?? installedBuild) }
        return [beta, stable].compactMap { $0 }
    }
}
