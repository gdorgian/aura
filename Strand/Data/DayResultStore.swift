import Foundation
import os

/// Finished results of one kind, one small file a day, so a page shows a day at once instead of scoring it
/// from raw samples each time it is opened (2 Dec 2026: the Stress page read 8 to 11 s of rows per day).
///
/// Each entry carries a token made from what the result was computed from. A reader shows the entry first,
/// then builds the token again away from the page and scores the day again only when the token moved.
/// A nil value is a day that was scored and had nothing to show.
///
/// Derived data: it lives in Caches, is never in a backup, and a lost or cleared file is scored again.
/// `version` is part of the folder name, so a change to how a kind is scored starts from nothing.
@MainActor
final class DayResultStore<Value: Codable & Sendable> {
    struct Entry: Codable, Sendable {
        let token: String
        let value: Value?
    }

    private let folder: URL
    private var held: [String: Entry] = [:]
    private var absent: Set<String> = []
    private var generation = DayResults.generation
    private let writes = DispatchQueue(label: "aura.dayresults.write", qos: .utility)

    init(name: String, version: Int) {
        folder = DayResults.root.appendingPathComponent("\(name)-v\(version)", isDirectory: true)
    }

    /// The entry kept under `key`: from memory, else its file. The file is a few kilobytes, read once.
    func entry(_ key: String) -> Entry? {
        forgetIfCleared()
        if let entry = held[key] { return entry }
        if absent.contains(key) { return nil }
        guard let entry = Self.read(file(key)) else {
            absent.insert(key)
            return nil
        }
        held[key] = entry
        return entry
    }

    /// The entry kept under `key` when it is already in memory; nil when it is not, with no read of its file.
    func inMemory(_ key: String) -> Entry? {
        forgetIfCleared()
        return held[key]
    }

    /// Reads the files of `keys` not yet in memory away from the main thread, so the `entry` calls that follow
    /// find them held. A page opening on a week read and decoded each day's file on the main thread (9 Dec 2026).
    func preload(_ keys: [String]) async {
        forgetIfCleared()
        let files = keys.filter { held[$0] == nil && !absent.contains($0) }.map { ($0, file($0)) }
        guard !files.isEmpty else { return }
        let started = DayResults.generation
        let found = await Task.detached(priority: .userInitiated) {
            files.map { key, url in (key, DayResultStore.read(url)) }
        }.value
        // A clear, or a keep, while the files were read wins over what was read.
        guard started == DayResults.generation else { return }
        for (key, entry) in found where held[key] == nil && !absent.contains(key) {
            if let entry { held[key] = entry } else { absent.insert(key) }
        }
    }

    func keep(_ key: String, token: String, value: Value?) {
        forgetIfCleared()
        let entry = Entry(token: token, value: value)
        held[key] = entry
        absent.remove(key)
        let url = file(key), folder = folder
        writes.async {
            guard let data = try? JSONEncoder().encode(entry) else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Drops this kind, in memory and on disk.
    func removeAll() {
        held = [:]
        absent = []
        let folder = folder
        writes.sync { try? FileManager.default.removeItem(at: folder) }
    }

    private func forgetIfCleared() {
        guard generation != DayResults.generation else { return }
        generation = DayResults.generation
        held = [:]
        absent = []
    }

    private func file(_ key: String) -> URL {
        folder.appendingPathComponent(key.replacingOccurrences(of: "/", with: "-") + ".json")
    }

    private nonisolated static func read(_ url: URL) -> Entry? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Entry.self, from: data)
    }
}

/// Every `DayResultStore` on this install.
@MainActor
enum DayResults {
    static let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("DayResults", isDirectory: true)
    fileprivate(set) static var generation = 0

    /// Drops every stored result, for a reset of the app's data.
    static func clearAll() {
        try? FileManager.default.removeItem(at: root)
        generation += 1
    }
}

/// Timing marks for Instruments (Points of Interest, in the Time Profiler template): how long each action
/// a wearer waits on takes, by name, in every build. A mark costs well under a microsecond when nothing
/// records.
enum NoopPerf {
    private static let signposter = OSSignposter(subsystem: "aura.perf", category: .pointsOfInterest)

    /// Times `work` as one interval named `name`.
    @MainActor
    static func time<T>(_ name: StaticString, _ work: () async -> T) async -> T {
        let state = signposter.beginInterval(name)
        defer { signposter.endInterval(name, state) }
        return await work()
    }

    static func begin(_ name: StaticString) -> OSSignpostIntervalState { signposter.beginInterval(name) }
    static func end(_ name: StaticString, _ state: OSSignpostIntervalState) { signposter.endInterval(name, state) }
    static func event(_ name: StaticString) { signposter.emitEvent(name) }
}
