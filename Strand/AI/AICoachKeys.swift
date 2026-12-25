import Foundation
import Combine
import Security
import WhoopStore
import StrandAnalytics
import StrandImport
import StrandDesign

// Svea's keys, model lists and connection checks. Split out of AICoach.swift (no behaviour change).

// MARK: - Secure key storage (Keychain)

/// Keychain Services wrapper for the user's API keys. One generic-password item per provider, so a key
/// is only ever read back for the provider it was saved under and switching provider loses nothing.
/// Keys never land in UserDefaults, a plist, or on disk in the clear on a device.
enum AIKeyStore {
    private static let service = "com.noop.aicoach"
    /// Older builds kept a single key here, with its provider recorded under `legacyOwnerKey`.
    private static let legacyAccount = "api-key"
    private static let legacyOwnerKey = "ai.keyProvider"
    #if targetEnvironment(simulator)
    private static let simulatorKey = "ai.simulatorKey"
    private static func simulatorKey(_ owner: String) -> String { "\(simulatorKey).\(owner)" }
    #endif

    private static func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private static func account(_ owner: String) -> String { "\(legacyAccount).\(owner)" }

    /// Store (or replace) the API key for `owner`. Empty/whitespace input is treated as a clear.
    /// Returns true once the key is stored (or was cleared); false if the Keychain write failed.
    @discardableResult
    static func save(_ key: String, owner: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { clear(owner: owner); return true }
        guard let data = trimmed.data(using: .utf8) else { return false }

        // Delete any existing item first so we always insert a single, fresh value.
        SecItemDelete(query(account: account(owner)) as CFDictionary)

        var attrs = query(account: account(owner))
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #if targetEnvironment(simulator)
        // Simulator builds signed differently see different keychains, or none at all, so the copy in
        // defaults is what survives a reinstall. Never reaches a phone.
        SecItemAdd(attrs as CFDictionary, nil)
        UserDefaults.standard.set(trimmed, forKey: simulatorKey(owner))
        return true
        #else
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
        #endif
    }

    /// Read the API key stored for `owner`, or nil if none is set.
    static func read(for owner: String) -> String? {
        if let key = readItem(account: account(owner)) { return key }
        #if targetEnvironment(simulator)
        if let key = UserDefaults.standard.string(forKey: simulatorKey(owner)), !key.isEmpty { return key }
        #endif
        return migrateLegacyKey(to: owner)
    }

    /// Remove the key stored for `owner`.
    static func clear(owner: String) {
        SecItemDelete(query(account: account(owner)) as CFDictionary)
        #if targetEnvironment(simulator)
        UserDefaults.standard.removeObject(forKey: simulatorKey(owner))
        #endif
    }

    /// Remove every stored API key, for every provider.
    static func clearAll() {
        // No account in the query: SecItemDelete then removes every item under this service.
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ] as CFDictionary)
        #if targetEnvironment(simulator)
        let defaults = UserDefaults.standard
        for name in defaults.dictionaryRepresentation().keys where name.hasPrefix(simulatorKey) {
            defaults.removeObject(forKey: name)
        }
        #endif
        UserDefaults.standard.removeObject(forKey: legacyOwnerKey)
    }

    private static func readItem(account: String) -> String? {
        var request = query(account: account)
        request[kSecReturnData as String] = kCFBooleanTrue
        request[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let str = String(data: data, encoding: .utf8),
              !str.isEmpty else { return nil }
        return str
    }

    /// Moves the old single key into `owner`'s slot if it belongs there. A key saved before providers
    /// were tracked goes to the first cloud provider asked for, never to the user-typed Custom URL.
    /// The old item is only removed once the new one is safely stored.
    private static func migrateLegacyKey(to owner: String) -> String? {
        let legacyOwner = UserDefaults.standard.string(forKey: legacyOwnerKey)
        guard legacyOwner == owner || (legacyOwner == nil && owner != AIProvider.custom.rawValue) else { return nil }
        #if targetEnvironment(simulator)
        let stored = readItem(account: legacyAccount) ?? UserDefaults.standard.string(forKey: simulatorKey)
        #else
        let stored = readItem(account: legacyAccount)
        #endif
        guard let legacy = stored, !legacy.isEmpty else { return nil }
        guard save(legacy, owner: owner) else { return legacy }
        SecItemDelete(query(account: legacyAccount) as CFDictionary)
        #if targetEnvironment(simulator)
        UserDefaults.standard.removeObject(forKey: simulatorKey)
        #endif
        UserDefaults.standard.removeObject(forKey: legacyOwnerKey)
        return legacy
    }
}

extension AICoachEngine {
    // MARK: Key management

    /// True when a key is stored for the currently selected provider. Each provider has its own, so
    /// switching to one that has none reads as "no key here yet", and switching back finds the old one.
    var hasKey: Bool {
        access(keyPath: \.hasKey)
        return AIKeyStore.read(for: provider.rawValue) != nil
    }

    /// True once the coach can actually send: a stored key for the cloud providers (and the user hasn't
    /// explicitly disconnected — #P4 4.2/4.3), or, for the Custom (local) provider, a committed base URL
    /// (a key is optional there, as local servers usually need none). Gates the setup card vs. the live chat.
    var isConfigured: Bool {
        switch provider {
        case .custom: return customConnected
        case .appleOnDevice: return AppleOnDeviceClient.isAvailable
        default: return hasKey && !explicitlyDisconnected
        }
    }

    /// The key to send with a request: the stored key, or an empty string for the keyless Custom
    /// provider. `nil` means "not configured", the caller surfaces `.noKey`. Deliberately does NOT check
    /// `explicitlyDisconnected` beyond what `isConfigured`/callers already gate on — `resolvedKey` is
    /// only ever reached once a send has been allowed to proceed.
    var resolvedKey: String? {
        if provider == .appleOnDevice { return "" }
        return AIKeyStore.read(for: provider.rawValue) ?? (provider == .custom ? "" : nil)
    }

    /// Commit the Custom (local) provider once the user has entered a server URL. Optionally stores a
    /// key first if they pasted one. Pulls the server's live model list so the picker isn't empty.
    func connectCustom() {
        let url = customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        clearError()
        customConnected = true
        // Pull the server's model list; if the user hasn't picked one yet, default to the first.
        Task {
            await refreshModels()
            if model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let first = availableModels.first {
                model = first
            }
        }
    }

    /// Disconnect: stop using the current provider WITHOUT touching the stored key (#P4 4.3 — disconnect
    /// and forgetting a key are different actions; only `clearKey()` deletes anything). For Custom this
    /// un-commits the base URL (kept so reconnecting pre-fills it); for a cloud provider this flips
    /// `explicitlyDisconnected`, so `isConfigured` goes false immediately and consistently (#P4 4.2) while
    /// the Keychain key survives for `setKey`/`reconnect()` to pick back up without re-entering it.
    func disconnect() {
        if provider == .custom {
            customConnected = false
        } else {
            explicitlyDisconnected = true
        }
    }

    /// Resume a cloud provider using the key ALREADY in the Keychain, without re-entering it — the
    /// counterpart to `disconnect()` when the user disconnected but never cleared the key. A no-op if
    /// there's no matching key to resume with (the UI only offers this when `hasKey` is already true).
    func reconnect() {
        explicitlyDisconnected = false
    }

    /// Store the user's pasted key securely. Clears any prior error. If the Keychain write fails the
    /// key is NOT saved, so surface that to the UI instead of silently proceeding (#872).
    func setKey(_ key: String) {
        let saved = withMutation(keyPath: \.hasKey) { AIKeyStore.save(key, owner: provider.rawValue) }
        guard saved else {
            setError(AICoachError.keySaveFailed)
            return
        }
        // Saving a (possibly new) key is an implicit reconnect — a user who disconnected, then pastes a
        // fresh key, obviously wants to use it rather than stay marked disconnected underneath (#P4 4.3).
        explicitlyDisconnected = false
        clearError()
        CoachModelWatch.resetBackoff()
        // #288: do NOT auto-fetch the provider's model list on key-save. For a cloud provider that GET
        // egresses to the provider the MOMENT a key is saved (IP + request timing + key-validity) — before
        // any send, in an app that is zero-network by default. The picker shows the curated models; the
        // LIVE list is pulled only when the user taps Refresh (an explicit action that is its own
        // consent), or — for OpenRouter, whose tool support is per-model — on the first send, via
        // `ensureOpenRouterCapabilities()`. Local Custom servers still refresh on Connect.
    }

    /// Forget every stored key.
    func clearKey() {
        withMutation(keyPath: \.hasKey) { AIKeyStore.clearAll() }
    }

    // MARK: Live model list

    /// Set a custom model id (any string). Adds it to the picker if it isn't already listed.
    func setCustomModel(_ id: String) {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !availableModels.contains(trimmed) {
            availableModels.insert(trimmed, at: 0)
        }
        model = trimmed
    }

    /// OpenRouter-only: `refreshModels()` needs BOTH the id list and per-model tool-support from the
    /// SAME `/models` response — `toolCallingActive` (`CoachTools.swift`) gates P9's tool path per model,
    /// not every model behind OpenRouter can take tool definitions.
    private func fetchOpenRouterModelDetails(key: String) async throws -> [OpenRouterModel] {
        #if DEBUG
        if let override = openRouterModelDetailsOverride { return try await override(key) }
        #endif
        return try await OpenRouterClient().fetchModelDetails(key: key, session: session)
    }

    /// One-shot, before an OpenRouter send: learn which models can take tools, if we don't know yet.
    ///
    /// Without this an OpenRouter user who never taps "Refresh models" has `toolCallingActive == false`
    /// forever — no `propose_plan`, no charts, no memory, and no hint that anything is missing.
    ///
    /// On #288 (don't egress on key-save): that concern was egress the user didn't ask for, at the
    /// moment a key is saved and before any send. This runs *as part of* a send the user just asked
    /// for, to an endpoint we are already talking to on the very same turn — it adds no new surface and
    /// no new party. The result is persisted, so in practice it runs once per install.
    ///
    /// Deliberately silent: it must NEVER write `errorText`. A failed capability probe is not the
    /// user's send failing — the send proceeds on the context path, exactly as it would have anyway.
    func ensureOpenRouterCapabilities() async {
        guard provider == .openRouter, openRouterToolCapableModels.isEmpty else { return }
        guard let key = resolvedKey, !key.isEmpty else { return }
        guard let details = try? await fetchOpenRouterModelDetails(key: key) else { return }
        // The user can switch providers while this is in flight (#873's concern, same shape): a set
        // fetched for OpenRouter is meaningless if they've moved on, and is only ever consulted for
        // OpenRouter anyway.
        guard provider == .openRouter else { return }
        let capable = Set(details.filter { $0.supportsTools }.map { $0.id })
        guard !capable.isEmpty else { return }
        openRouterToolCapableModels = capable
    }

    /// Best-effort: GET the chosen provider's models endpoint with the saved key and merge the
    /// returned ids into `availableModels`. Never crashes; failures land in `errorText` and leave
    /// the existing list intact. Requires a saved key.
    func refreshModels() async {
        guard let key = resolvedKey else {
            setError(AICoachError.noKey)
            return
        }
        clearError()

        // Snapshot the provider BEFORE the await. The Picker isn't disabled during a refresh, so the
        // user can switch providers mid-flight (#873). We fetch this provider's ids, then re-check on
        // resume that it's still the live one, and merge against THIS same snapshot, so the guard and
        // the merge always use one consistent provider, never a stale/mixed list for the wrong one.
        let capturedProvider = provider

        do {
            let ids: [String]
            // Carried past the #873 race guard below alongside `ids`, so a mid-flight provider switch
            // discards a stale capability set exactly the same way it already discards stale ids.
            var toolCapable: Set<String>?
            #if DEBUG
            if let override = fetchModelsOverride {
                ids = try await override(capturedProvider, key)
            } else if capturedProvider == .openRouter {
                let details = try await fetchOpenRouterModelDetails(key: key)
                ids = details.map { $0.id }
                toolCapable = Set(details.filter { $0.supportsTools }.map { $0.id })
            } else {
                ids = try await capturedProvider.client.fetchModels(key: key, session: session)
            }
            #else
            if capturedProvider == .openRouter {
                let details = try await fetchOpenRouterModelDetails(key: key)
                ids = details.map { $0.id }
                toolCapable = Set(details.filter { $0.supportsTools }.map { $0.id })
            } else {
                ids = try await capturedProvider.client.fetchModels(key: key, session: session)
            }
            #endif

            // The user switched providers while we were awaiting, so these ids belong to the old one.
            // Drop them rather than write a list for a provider that's no longer selected.
            guard provider == capturedProvider else { return }
            if let toolCapable { openRouterToolCapableModels = toolCapable }

            guard !ids.isEmpty else {
                setError(AICoachError.decode)
                return
            }

            // Merge: keep the captured provider's built-in options on top, append any newly-discovered
            // ids (sorted), and preserve a current custom selection if it isn't otherwise present.
            //
            // "Current selection" only counts when there IS one. The Custom provider's defaultModel is
            // empty by design (the user picks from the server's own list), so `model` is legitimately ""
            // right up until they choose — and inserting that emptiness would make it a selectable entry
            // AND the list's first, which `connectCustom()` then adopts as its default. The request
            // would go out with `"model": ""` and come back a 400 that looks like the user's fault.
            let builtin = capturedProvider.modelOptions
            let discovered = Set(ids).subtracting(builtin).sorted()
            var merged = builtin + discovered
            let current = model.trimmingCharacters(in: .whitespacesAndNewlines)
            if !current.isEmpty && !merged.contains(model) { merged.insert(model, at: 0) }
            availableModels = merged
        } catch {
            // A switch mid-flight makes any error moot for the old provider, so don't surface it.
            guard provider == capturedProvider else { return }
            setError(error)
            return
        }
    }

    /// Ask OpenRouter for this key's own balance (#A: cost transparency). Only meaningful for OpenRouter —
    /// the other providers' usage/cost APIs need an admin-scoped key this app never asks for, so there is
    /// nothing equivalent to call for them (see `OpenRouterClient.fetchKeyInfo`).
    func checkOpenRouterBalance() async {
        guard provider == .openRouter, let key = resolvedKey else {
            openRouterBalance = .failed(AICoachError.noKey.errorDescription ?? "")
            return
        }
        openRouterBalance = .checking
        do {
            let info = try await OpenRouterClient().fetchKeyInfo(key: key, session: session)
            openRouterBalance = .ok(info)
        } catch {
            let coachError = (error as? AICoachError) ?? coachTransportError(error)
            openRouterBalance = .failed(coachError.errorDescription ?? "")
        }
    }

    /// Send the smallest possible real request and report what came back.
    ///
    /// Until now a wrong key, a typo'd Custom URL or a model id the provider doesn't serve was only
    /// discovered by asking the coach a real question and getting an error instead of an answer — after
    /// the user had already left settings and composed something. This answers "did that work?" at the
    /// moment the key is pasted, which is when the user still has the context to fix it.
    ///
    /// Deliberately goes through the ORDINARY send path (`provider.client.send`) rather than pinging
    /// `/models`: fetching a model list can succeed with a key that the chat endpoint then rejects, and
    /// it says nothing about whether the SELECTED model is actually servable to this account.
    func testConnection() async {
        // `resolvedKey` already yields "" for Custom (a local server usually needs none), so nil here
        // genuinely means "no key for a provider that requires one".
        guard let key = resolvedKey else {
            connectionTest = .failed(AICoachError.noKey.errorDescription ?? "")
            return
        }
        guard !model.trimmingCharacters(in: .whitespaces).isEmpty else {
            connectionTest = .failed(AICoachError.noModel.errorDescription ?? "")
            return
        }

        connectionTest = .testing
        CoachUsageLog.shared.muted = true
        defer { CoachUsageLog.shared.muted = false }
        do {
            // Anthropic's actual coach path streams and, when the person granted data access,
            // attaches the permitted tool definitions.  A small non-streaming completion can prove
            // the key and model, yet miss a malformed tool request entirely.  Exercise the same
            // wire format here without reading any health data or allowing a diagnostic tool call.
            if let streamer = provider.client as? StreamingToolClient {
                let diagnosticTools = toolCallingActive ? coachTools(for: "ok") : []
                _ = try await streamer.streamWithTools(
                    key: key,
                    model: model,
                    systemPrompt: systemPrompt(toolsActive: !diagnosticTools.isEmpty),
                    messages: [(role: .user, content: "Reply with the single word: ok. Do not call tools.")],
                    tools: diagnosticTools,
                    runTool: { _, _ in "No tool is available during the connection test." },
                    onDelta: { _ in },
                    session: session
                )
            } else {
                _ = try await provider.client.send(
                    key: key,
                    model: model,
                    systemPrompt: "Reply with the single word: ok",
                    messages: [(role: .user, content: "ok")],
                    session: session
                )
            }
            connectionTest = .ok(model: model)
        } catch {
            // Same classification the chat uses, so "you're offline" reads identically in both places
            // rather than being a second, subtly different vocabulary for the same failures.
            let coachError = (error as? AICoachError) ?? coachTransportError(error)
            connectionTest = .failed(coachError.errorDescription ?? "")
        }
    }

    /// Drop a stale verdict — on provider/key/model change, the previous result no longer describes
    /// what would happen now, and a lingering green tick is worse than none.
    func resetConnectionTest() { connectionTest = .untested }
}
