import Foundation
import Observation
import StrandAnalytics
import UserNotifications
import WhoopProtocol
import WhoopStore

/// A one-week labelled activity study, run by the wearer on their own data. It records answers about
/// activities, never changes a workout or a score, and nothing leaves the phone until the wearer
/// shares the export. Sensor data already lives in the store; only the labels are kept here.
@MainActor
@Observable
final class NoopActivityStudy {
    enum EntryKind: String, Codable {
        /// A detected activity the wearer confirmed and saved as a workout.
        case offerConfirmed = "offer_confirmed"
        /// A detected activity the wearer said was not one.
        case offerRejected = "offer_rejected"
        /// Something the detector never offered.
        case missed
        /// Recorded on purpose, with the 100 Hz stream on.
        case recorded
    }

    struct Entry: Codable, Identifiable, Equatable {
        var id = UUID().uuidString
        let kind: EntryKind
        var label: String
        var startTs: Int
        var endTs: Int
        /// The window the detector proposed, before the wearer corrected it.
        var detectedStartTs: Int?
        var detectedEndTs: Int?
        var note = ""
        var createdTs = Int(Date().timeIntervalSince1970)
    }

    struct Recording: Codable, Equatable {
        let startTs: Int
    }

    struct State: Codable, Equatable {
        let id: String
        let deviceId: String
        let startedTs: Int
        var wearPosition: String
        /// Offers are switched on for the study; this restores the wearer's setting afterwards.
        let autoDetectBefore: Bool
        var endedTs: Int?
        var exportedTs: Int?
        var promptShown = false
        var entries: [Entry] = []
        var recording: Recording?

        var imuWindowId: String { "activity-study-\(id)" }
        var dueTs: Int { startedTs + ActivityStudyPlan.durationDays * 86_400 }
    }

    static let shared = NoopActivityStudy()
    static let wearPositions = ["Wrist", "Bicep", "Other"]
    /// A forgotten recording must not drain the strap for the rest of the day.
    static let recordingLimitSeconds = 3 * 3_600
    private static let notificationId = "noop.activityStudy.weekDone"

    private(set) var state: State?
    private let file: URL
    @ObservationIgnored private var autoStop: Task<Void, Never>?

    private init() {
        let fm = FileManager.default
        let base = (try? StorePaths.applicationSupport()) ?? fm.temporaryDirectory
        let directory = base.appendingPathComponent("OpenWhoop/ActivityStudy", isDirectory: true)
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appendingPathComponent("study.json")
        state = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(State.self, from: $0) }
    }

    var isRunning: Bool { state != nil && state?.endedTs == nil }
    var isDue: Bool {
        guard let state, state.endedTs == nil else { return false }
        return Int(Date().timeIntervalSince1970) >= state.dueTs
    }

    func start(deviceId: String, wearPosition: String) {
        guard state == nil else { return }
        let now = Date()
        let next = State(id: UUID().uuidString, deviceId: deviceId, startedTs: Int(now.timeIntervalSince1970),
                         wearPosition: wearPosition,
                         autoDetectBefore: PuffinExperiment.autoDetectWorkoutsEnabled)
        // Open for the whole study, so any 100 Hz data the strap sends later is kept with it.
        ImuSessionFileStore.shared.start(id: next.imuWindowId, deviceId: deviceId,
                                         fromMs: Int64(now.timeIntervalSince1970 * 1_000))
        UserDefaults.standard.set(true, forKey: PuffinExperiment.autoDetectWorkoutsKey)
        state = next
        persist()
        scheduleNotification(at: Date(timeIntervalSince1970: TimeInterval(next.dueTs)))
    }

    func add(_ entry: Entry) {
        guard isRunning else { return }
        state?.entries.append(entry)
        persist()
    }

    func update(_ entry: Entry) {
        guard let index = state?.entries.firstIndex(where: { $0.id == entry.id }) else { return }
        state?.entries[index] = entry
        persist()
    }

    func remove(_ entry: Entry) {
        state?.entries.removeAll { $0.id == entry.id }
        persist()
    }

    func markPromptShown() {
        state?.promptShown = true
        persist()
    }

    func markExported() {
        state?.exportedTs = Int(Date().timeIntervalSince1970)
        persist()
    }

    /// Turns the 100 Hz stream on. False when the strap is not ready or another capture owns the stream.
    func startRecording(ble: BLEManager, bonded: Bool) -> Bool {
        guard isRunning, state?.recording == nil, bonded, ble.isWhoop5,
              ble.startGroundTruthRawCapture(sessionId: state?.imuWindowId ?? "") else { return false }
        state?.recording = Recording(startTs: Int(Date().timeIntervalSince1970))
        persist()
        armAutoStop(ble: ble)
        return true
    }

    /// Turns the stream off and returns when it began, so the caller can ask what it was.
    @discardableResult
    func stopRecording(ble: BLEManager) async -> Recording? {
        guard let recording = state?.recording else { return nil }
        autoStop?.cancel()
        state?.recording = nil
        persist()
        await ble.stopGroundTruthRawCapture()
        return recording
    }

    /// Applies what a closed app could not: a recording past its limit stops; one still in time carries on.
    func resume(ble: BLEManager, bonded: Bool) async {
        guard let recording = state?.recording else { return }
        let now = Int(Date().timeIntervalSince1970)
        if now - recording.startTs >= Self.recordingLimitSeconds {
            add(Entry(kind: .recorded, label: "", startTs: recording.startTs,
                      endTs: recording.startTs + Self.recordingLimitSeconds))
            await stopRecording(ble: ble)
        } else {
            if bonded { _ = ble.startGroundTruthRawCapture(sessionId: state?.imuWindowId ?? "") }
            armAutoStop(ble: ble)
        }
    }

    /// Closes the study and hands the wearer's own offer setting back. The answers stay for export.
    func finish(ble: BLEManager) async {
        guard let current = state, current.endedTs == nil else { return }
        await stopRecording(ble: ble)
        let now = Date()
        ImuSessionFileStore.shared.complete(id: current.imuWindowId, toMs: Int64(now.timeIntervalSince1970 * 1_000))
        UserDefaults.standard.set(current.autoDetectBefore, forKey: PuffinExperiment.autoDetectWorkoutsKey)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationId])
        state?.endedTs = Int(now.timeIntervalSince1970)
        persist()
    }

    /// Deletes the answers and the study's 100 Hz files. False keeps the study so the wearer can retry.
    func delete(ble: BLEManager) async -> Bool {
        await finish(ble: ble)
        guard let current = state, ImuSessionFileStore.shared.deleteFiles(current.imuWindowId) else { return false }
        ImuSessionFileStore.shared.remove(id: current.imuWindowId)
        try? FileManager.default.removeItem(at: file)
        state = nil
        return true
    }

    private func armAutoStop(ble: BLEManager) {
        autoStop?.cancel()
        guard let recording = state?.recording else { return }
        let left = recording.startTs + Self.recordingLimitSeconds - Int(Date().timeIntervalSince1970)
        autoStop = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(left, 0)) * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.resume(ble: ble, bonded: false)
        }
    }

    private func scheduleNotification(at date: Date) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Your activity study is done")
        content.body = String(localized: "Open Aura to export your week.")
        content.sound = .default
        content.opens("fitness")
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        center.add(UNNotificationRequest(identifier: Self.notificationId, content: content,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
    }

    private func persist() {
        guard let state, let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: file, options: .atomic)
    }
}

extension DetectedWorkout: @retroactive Identifiable {
    public var id: Int { startSec }
}

/// Builds the study's ZIP. Holds no name, strap id or location. Timestamps are real, so this is for
/// the wearer's own analysis; a study shared by other people needs them shifted and the file encrypted.
@MainActor
enum NoopActivityStudyExport {
    private struct Label {
        let id, kind, label: String
        let start, end: Int
        var source: String?
        var detectedStart, detectedEnd: Int?
        var note = ""
    }

    struct Summary: Equatable {
        var labels = 0
        var controls = 0
        /// Seconds of 100 Hz data around activities nobody recorded on purpose. Above zero means the
        /// strap kept it unasked, which is the open question this study settles.
        var unrecordedImuSeconds = 0
        var recordedImuSeconds = 0
    }

    /// Writes the bundle and opens the share sheet. Nil when it could not be created or shared.
    static func run(study: NoopActivityStudy, model: AppModel, repo: Repository) async -> Summary? {
        guard let state = study.state, let store = await repo.storeHandle() else { return nil }
        let device = state.deviceId
        let endTs = state.endedTs ?? Int(Date().timeIntervalSince1970)
        let span = ActivityStudyPlan.Span(from: state.startedTs, to: endTs)

        var labels = state.entries.map {
            Label(id: $0.id, kind: $0.kind.rawValue, label: $0.label, start: $0.startTs, end: $0.endTs,
                  detectedStart: $0.detectedStartTs, detectedEnd: $0.detectedEndTs, note: $0.note)
        }
        // Every workout in the week is an answer too, however it was logged.
        let rows = await repo.workoutRows(days: 60).filter { $0.startTs <= endTs && $0.endTs >= state.startedTs }
        for row in rows where !state.entries.contains(where: { $0.startTs == row.startTs && $0.kind == .offerConfirmed }) {
            labels.append(Label(id: "workout-\(row.startTs)", kind: "workout", label: row.sport,
                                start: row.startTs, end: row.endTs, source: row.source))
        }
        labels.sort { $0.start < $1.start }

        let windows = labels.compactMap { label in
            ActivityStudyPlan.window(start: label.start, end: label.end).map { (label, $0) }
        }
        let sleeps = await repo.allSleepSessions(days: 60).map { ActivityStudyPlan.Span(from: $0.startTs, to: $0.endTs) }
        let controls = ActivityStudyPlan.controlWindows(study: span, excluded: windows.map(\.1) + sleeps,
                                                        seed: ActivityStudyPlan.seed(from: state.id))

        var entries: [FileExport.BundleEntry] = []
        var summary = Summary(labels: labels.count, controls: controls.count)
        var labelRows: [[String: Any]] = []
        for (label, window) in windows {
            let covered = ImuSessionFileStore.shared.stats(state.imuWindowId, from: window.from, to: window.to).coveredSeconds
            if label.kind == EntryKindName.recorded { summary.recordedImuSeconds += covered }
            else { summary.unrecordedImuSeconds += covered }
            var row: [String: Any] = ["id": label.id, "kind": label.kind, "label": label.label,
                                      "start_ts": label.start, "end_ts": label.end,
                                      "window_from_ts": window.from, "window_to_ts": window.to,
                                      "imu_100hz_seconds": covered, "note": label.note]
            if let value = label.source { row["source"] = value }
            if let value = label.detectedStart { row["detected_start_ts"] = value }
            if let value = label.detectedEnd { row["detected_end_ts"] = value }
            labelRows.append(row)
            entries += await windowEntries(folder: "windows/\(label.id)", window: window, store: store,
                                           device: device, model: model)
        }
        for (index, control) in controls.enumerated() {
            let id = "control-\(index + 1)"
            let covered = ImuSessionFileStore.shared.stats(state.imuWindowId, from: control.from, to: control.to).coveredSeconds
            summary.unrecordedImuSeconds += covered
            labelRows.append(["id": id, "kind": "control", "label": "", "start_ts": control.from, "end_ts": control.to,
                              "window_from_ts": control.from, "window_to_ts": control.to,
                              "imu_100hz_seconds": covered, "note": "Nothing was logged here. Not proof of no activity."])
            entries += await windowEntries(folder: "windows/\(id)", window: control, store: store,
                                           device: device, model: model)
        }
        let segments = ImuSessionFileStore.shared.exportSegments(state.imuWindowId, from: span.from, to: span.to)
        entries += segments.map { .init(name: "imu/\($0.name)", data: $0.data) }

        let info = Bundle.main.infoDictionary
        let profile = model.profile
        let meta: [String: Any] = [
            "schema_version": 1, "study_id": state.id, "started_ts": state.startedTs, "ended_ts": endTs,
            "finished": state.endedTs != nil,
            "timezone_offset_s": TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(state.startedTs))),
            "wear_position": state.wearPosition, "margin_s": ActivityStudyPlan.marginSeconds,
            "strap_family": model.ble.isWhoop5 ? "5/MG" : "other",
            "strap_firmware": model.live.strapFirmware ?? "",
            "app_version": info?["CFBundleShortVersionString"] as? String ?? "?",
            "app_build": info?["CFBundleVersion"] as? String ?? "?",
            "age_band": ageBand(profile.age), "sex": profile.sex,
            "unrecorded_imu_100hz_seconds": summary.unrecordedImuSeconds,
            "recorded_imu_100hz_seconds": summary.recordedImuSeconds,
            "imu_segments": segments.map { ["file": $0.name, "start_ts": $0.startTs, "end_ts": $0.endTs,
                                            "sample_count": $0.sampleCount] },
        ]
        entries.append(.init(name: "study.json", data: json(meta, pretty: true)))
        var lines = Data()
        for row in labelRows {
            lines.append(json(row, pretty: false))
            lines.append(0x0A)
        }
        entries.append(.init(name: "labels.jsonl", data: lines))

        guard await FileExport.exportBundle(entries: entries,
                                            suggestedName: "noop-activity-study-\(state.id.prefix(8)).zip") != nil
        else { return nil }
        study.markExported()
        return summary
    }

    private enum EntryKindName { static let recorded = NoopActivityStudy.EntryKind.recorded.rawValue }

    /// Every stream the store holds for one window, in the Raw Data Collector's own CSV plus the
    /// streams that CSV leaves out.
    private static func windowEntries(folder: String, window: ActivityStudyPlan.Span, store: WhoopStore,
                                      device: String, model: AppModel) async -> [FileExport.BundleEntry] {
        let limit = max(window.to - window.from + 1, 1) * 8
        var result = [FileExport.BundleEntry(name: "\(folder)/sensors.csv",
                                             data: await model.ble.groundTruthHistoryCSV(from: window.from, to: window.to))]
        func add<Row: Encodable>(_ name: String, _ rows: [Row]?) {
            guard let rows, !rows.isEmpty else { return }
            result.append(.init(name: "\(folder)/\(name).jsonl", data: jsonLines(rows)))
        }
        add("rr", try? await store.rrIntervals(deviceId: device, from: window.from, to: window.to, limit: limit))
        add("ppg_waveform", try? await store.ppgWaveformSamples(deviceId: device, from: window.from, to: window.to, limit: limit))
        add("v18_aux", try? await store.v18AuxSamples(deviceId: device, from: window.from, to: window.to, limit: limit))
        add("sleep_state", try? await store.sleepStateSamples(deviceId: device, from: window.from, to: window.to, limit: limit))
        return result
    }

    private static func ageBand(_ age: Int) -> String {
        let low = age / 10 * 10
        return "\(low)-\(low + 9)"
    }

    private static func json(_ object: Any, pretty: Bool) -> Data {
        let options: JSONSerialization.WritingOptions = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return (try? JSONSerialization.data(withJSONObject: object, options: options)) ?? Data()
    }

    private static func jsonLines<Row: Encodable>(_ rows: [Row]) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = Data()
        for row in rows {
            guard let line = try? encoder.encode(row) else { continue }
            data.append(line)
            data.append(0x0A)
        }
        return data
    }
}
