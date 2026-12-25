import Foundation
import Combine
import Security
import WhoopStore
import StrandAnalytics
import StrandImport
import StrandDesign

// Svea's chart and data tools. Split out of AICoach.swift (no behaviour change).

extension AICoachEngine {
    /// Handle a `plot_metric` tool call: build the chart and queue it, returning a text confirmation the
    /// model can reference. Returns a "no data" note (never a fabricated chart) when the metric is empty.
    func handlePlotMetric(metric: String, days: Int) async -> String {
        guard let art = await chartArtifact(metric: metric, days: days) else {
            return "No data available to plot \"\(metric)\"."
        }
        pendingCharts.append(art)
        return "Displayed a chart of \(art.title) over the last \(art.points.count) days for the user."
    }

    /// Append one empty assistant message per queued chart (the id links it to `chartsByMessage`), then
    /// clear the queue. Called after a reply completes so charts sit under the text. The chart is also
    /// snapshotted into the active conversation so it survives a relaunch.
    func flushPendingCharts() {
        for art in pendingCharts {
            let id = UUID()
            appendMessage(ChatMessage(id: id, role: .assistant, text: ""))
            chartsByMessage[id] = art
            // Re-find the active conversation AFTER the append: writing `messages` re-sorts the list, so
            // any index captured earlier would be stale.
            if let cid = activeConversationID,
               let idx = conversations.firstIndex(where: { $0.id == cid }) {
                conversations[idx].charts[id.uuidString] = CoachChartSnapshot(art)
            }
        }
        pendingCharts.removeAll()
    }

    /// Discard any queued charts (used when a turn errors out).
    func discardPendingCharts() { pendingCharts.removeAll() }

    /// Every weigh-in the phone knows. The iOS app adds Apple Health's through `extraWeightReadings`.
    var extraWeightReadings: (() async -> [(date: Date, kg: Double)])? {
        get { Self.weightHook }
        set { Self.weightHook = newValue }
    }
    private static var weightHook: (() async -> [(date: Date, kg: Double)])?

    func weightReadings() async -> [(date: Date, kg: Double)] {
        if let extra = extraWeightReadings { return await extra() }
        guard let store = await repo.storeHandle(),
              let rows = try? await store.bodyMeasurements(deviceId: repo.deviceId) else { return [] }
        return rows.filter { $0.kind == .weight }
            .map { (date: Date(timeIntervalSince1970: TimeInterval($0.ts)), kg: $0.value) }
    }

    /// Build a chart artifact from the user's own daily metrics. Reads the private store, so it lives on
    /// the engine rather than in the tool extension. Returns nil for too little data. The five hand-named
    /// metrics below read straight off `repo.days` (no store hit); anything else falls through to any
    /// metric key this user actually has data for (`Repository.availableKeys`/`series`), so `plot_metric`
    /// isn't limited to a hardcoded list of five.
    private func chartArtifact(metric rawMetric: String, days: Int) async -> CoachChartArtifact? {
        let n = max(7, min(days, 3_650))
        let recent = Array(repo.days.suffix(n))

        func series(_ extract: (DailyMetric) -> Double?) -> [TrendPoint] {
            recent.compactMap { d in
                guard let v = extract(d), let date = Self.parseDay(d.day) else { return nil }
                return TrendPoint(date: date, value: v)
            }
        }

        let title: String
        let points: [TrendPoint]
        let range: ClosedRange<Double>
        let kind: CoachChartArtifact.Kind

        switch rawMetric.lowercased() {
        case "weight", "body_weight", "weight_kg":
            let cutoff = Calendar.current.date(byAdding: .day, value: -n, to: Date()) ?? .distantPast
            let rows = await weightReadings().filter { $0.date >= cutoff }.sorted { $0.date < $1.date }
            title = "Weight"; kind = .weight
            points = rows.map { TrendPoint(date: $0.date, value: $0.kg) }
            range = Self.paddedRange(points.map(\.value), pad: 1)
        case "charge", "recovery", "readiness":
            title = "Charge (recovery)"; points = series { $0.recovery }; range = 0...100; kind = .charge
        case "effort", "strain":
            title = "Effort (strain)"; points = series { $0.strain }; range = 0...100; kind = .effort
        case "hrv":
            title = "HRV"; points = series { $0.avgHrv }; kind = .hrv
            range = Self.paddedRange(points.map(\.value), pad: 5)
        case "rhr", "resting", "restinghr":
            title = "Resting HR"; points = series { $0.restingHr.map(Double.init) }; kind = .rhr
            range = Self.paddedRange(points.map(\.value), pad: 5)
        case "sleep", "rest":
            title = "Sleep"; points = series { $0.totalSleepMin.map { $0 / 60 } }; range = 0...12; kind = .sleep
        default:
            guard await repo.availableKeys(source: Repository.whoopSource).contains(rawMetric) else { return nil }
            let rows = await repo.series(key: rawMetric, source: Repository.whoopSource, days: n)
            title = Self.humanizeMetricKey(rawMetric)
            points = rows.compactMap { row in Self.parseDay(row.day).map { TrendPoint(date: $0, value: row.value) } }
            let vals = points.map(\.value)
            let span = (vals.max() ?? 0) - (vals.min() ?? 0)
            range = Self.paddedRange(vals, pad: max(span * 0.1, 0.5))
            kind = .other
        }

        guard points.count >= 2 else { return nil }
        return CoachChartArtifact(title: title, points: points, valueRange: range, kind: kind)
    }

    /// "sleep_performance" → "Sleep Performance", for a chart title built from an arbitrary metric key
    /// the user has data for but that isn't one of the five hand-named metrics above.
    static func humanizeMetricKey(_ key: String) -> String {
        key.split(separator: "_")
            .map { $0.isEmpty ? "" : $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    /// A y-range padded around the data's min/max, guaranteeing lower < upper so the chart never gets a
    /// degenerate domain (used for HRV / RHR where a fixed 0–100 scale would be useless).
    private static func paddedRange(_ vals: [Double], pad: Double) -> ClosedRange<Double> {
        guard let lo = vals.min(), let hi = vals.max() else { return 0...100 }
        let a = lo - pad
        let b = hi + pad
        return a < b ? a...b : a...(a + 1)
    }

    /// Parse a "yyyy-MM-dd" day key (UTC) into a Date for charting.
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static func parseDay(_ s: String) -> Date? { dayFormatter.date(from: s) }

    // MARK: - Conversational logging + deep-data tools (NOOP AI)

    /// LOCAL "yyyy-MM-dd" formatter — journal/lab entries key on the user's local day (unlike the UTC
    /// chart parser above).
    private static let localDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// A model-supplied day string, validated. "today" and "yesterday" are read against the app's own day,
    /// which runs from waking to the next sleep (`NoopCycleDay`): after midnight, before bed, a log lands on
    /// the day Today still shows, not on the new calendar date. Anything absent or
    /// malformed is that same day.
    static func normalizedDay(_ raw: String?, today: String = NoopCycleDay.day(for: Date())) -> String {
        let word = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if word == "yesterday", let day = NoopCycleDay.date(today),
           let before = Calendar.current.date(byAdding: .day, value: -1, to: day) {
            return localDayFormatter.string(from: before)
        }
        // Read strictly: the formatter alone took 2026-02-30 and rolled it into March.
        if word.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil,
           NoopCycleDay.date(word) != nil {
            return word
        }
        return today
    }

    /// `log_caffeine`: write into the SAME shared store the Caffeine card observes, so the entry shows
    /// up in the UI immediately. mg stays optional (the store clamps garbage itself).
    func logCaffeineTool(mg: Double?, minutesAgo: Int) -> String {
        let mins = max(0, min(minutesAgo, 24 * 60))
        let at = Date().addingTimeInterval(-Double(mins) * 60)
        LogBook.$source.withValue(.svea) { CaffeineLogStore.shared.log(at: at, mg: mg) }
        let time = DateFormatter.localizedString(from: at, dateStyle: .none, timeStyle: .short)
        let amount = mg.map { "\(Int($0.rounded())) mg" } ?? "an unspecified amount of"
        return "Logged \(amount) caffeine at \(time). It appears in the app's Caffeine card, where the user can correct or remove it."
    }

    /// `log_fast`: start a fast, or end the started one, as the fasting card does. A fast read from the food log ends
    /// with the next food, so there is nothing to end by hand.
    func logFastTool(action: String, minutesAgo: Int) async -> String {
        let at = Date().addingTimeInterval(-Double(max(0, min(minutesAgo, 24 * 60))) * 60)
        let rule = NutritionGoals.load().fastRule
        let time = DateFormatter.localizedString(from: at, dateStyle: .none, timeStyle: .short)
        switch action.lowercased() {
        case "start":
            if let running = await repo.currentFast(rule: rule) {
                return "A fast is already running, \(Int(running.hours(now: Int(Date().timeIntervalSince1970)).rounded())) h so far. Nothing was started."
            }
            let started = await LogBook.$source.withValue(.svea) {
                await repo.startFast(day: NoopCycleDay.day(for: at), start: at, source: .svea)
            }
            return started == nil ? "The fast could not be started." : "Started a fast at \(time). It shows on the fasting card, where the user can change or end it."
        case "end":
            guard let running = await repo.currentFast(rule: rule) else { return "No fast is running. Nothing was ended." }
            guard let row = running.row else {
                return "This fast comes from the food log, so it ends with the next food they log; nothing to end by hand."
            }
            await LogBook.$source.withValue(.svea) { await repo.endFast(row, at: at) }
            return "Ended the fast at \(time), after \(Int((Double(Int(at.timeIntervalSince1970) - running.start) / 3600).rounded())) h."
        default:
            return "action must be start or end. Nothing was changed."
        }
    }

    /// `log_journal`: persist a yes/no or numeric behaviour for a day via the repository's journal
    /// store (SQLite), and register the behaviour in the catalog so it appears in the Journal UI
    /// (`addCustom` de-duplicates, so an existing question is untouched).
    func logJournalTool(behavior: String, answeredYes: Bool?, value: Double?, day rawDay: String?) async -> String {
        let name = behavior.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "No behaviour name given — nothing was logged." }
        let day = Self.normalizedDay(rawDay)
        if let value, value.isFinite {
            JournalCatalogStore().addCustom(name, kind: .numeric(unitLabel: nil))
            await LogBook.$source.withValue(.svea) { await repo.saveJournalNumeric(day: day, question: name, value: value) }
            return "Logged \(name) = \(value) for \(day) in the user's journal."
        }
        let yes = answeredYes ?? true
        // "I've got a headache" lands on the log's own Headache item, so insights see it;
        // only words no item names become a custom item.
        if let item = LogCatalog.resolve(name) {
            // "Noise woke me", told today, is about the night just slept.
            let kept = LogCatalog.nightEvents.contains(item.id) && day == Self.normalizedDay(nil) ? NoopCycleDay.evening() : day
            await LogBook.$source.withValue(.svea) { await repo.saveJournalAnswer(day: kept, question: item.question, answeredYes: yes) }
            return "Logged \(item.name): \(yes ? "yes" : "no") for \(kept) in the user's journal."
        }
        JournalCatalogStore().addCustom(name, kind: .bool)
        await LogBook.$source.withValue(.svea) { await repo.saveJournalAnswer(day: day, question: name, answeredYes: yes) }
        return "Logged \(name): \(yes ? "yes" : "no") for \(day) in the user's journal."
    }

    /// `log_lab_marker`: upsert one Lab Book row through the shared store (the same path the Lab Book
    /// UI and CSV import use), then refresh so it projects into Compare/Explore/Coach.
    func logLabMarkerTool(marker: String, value: Double?, unit: String, day rawDay: String?) async -> String {
        let name = marker.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let value, value.isFinite else {
            return "Need a marker name and a numeric value — nothing was logged."
        }
        guard let store = await repo.storeHandle() else { return "Couldn't open the local store." }
        let day = Self.normalizedDay(rawDay)
        let epoch = LabBookFormat.noonEpoch(day)
        // Stable-ish key: a lowercase slug of the name, so repeat logs of the same marker line up
        // into one series in the Lab Book / Explore.
        let key = name.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        let row = LabMarkerRow(
            id: "\(key)-\(epoch)-\(UUID().uuidString.prefix(8))",
            deviceId: repo.deviceId,
            markerKey: key,
            category: LabMarkerCategory.other.rawValue,
            day: day,
            takenAt: epoch,
            value: value,
            valueText: nil,
            unit: unit.trimmingCharacters(in: .whitespacesAndNewlines),
            source: "coach-chat",
            note: nil,
            referenceText: nil
        )
        do {
            _ = try await store.upsertLabMarkers([row])
            await repo.refresh()
            let unitPart = row.unit.isEmpty ? "" : " \(row.unit)"
            return "Logged \(name): \(value)\(unitPart) for \(day) in the user's Lab Book."
        } catch {
            return "Couldn't save the marker: \(error.localizedDescription)"
        }
    }

    /// The Lab Book as Svea reads it: the latest result per marker from the last `days` days, each as the
    /// lab printed it ("5.7 %", "0.0884 mmol/L", "<0.6 mg/L"), never rounded to the catalogue's decimals.
    /// A marker with only older results is listed apart with its date, as history, not as current.
    static func labBookLines(rows: [LabMarkerRow], days: Int, now: Date) -> String {
        let cutoff = localDayFormatter.string(from: now.addingTimeInterval(-Double(days) * 86_400))
        func printed(_ row: LabMarkerRow) -> String {
            guard let value = row.value else { return row.valueText ?? "—" }
            if let text = row.valueText, let first = text.first, "<>≤≥".contains(first) { return "\(text) \(row.unit)" }
            var number = String(format: "%.6f", value)
            while number.hasSuffix("0") { number.removeLast() }
            if number.hasSuffix(".") { number.removeLast() }
            return "\(number) \(row.unit)"
        }
        var recent: [String] = [], older: [String] = []
        for (key, kRows) in Dictionary(grouping: rows, by: { $0.markerKey }).sorted(by: { $0.key < $1.key }) {
            let sorted = kRows.sorted { $0.takenAt < $1.takenAt }
            let name = MarkerCatalog.definition(for: key)?.displayName ?? key
            if let latest = sorted.last(where: { $0.day >= cutoff }) {
                recent.append("  • \(name): \(printed(latest)) (\(latest.day))")
            } else if let latest = sorted.last {
                older.append("  • \(name): \(printed(latest)) (\(latest.day))")
            }
        }
        guard !recent.isEmpty || !older.isEmpty else { return "No Lab Book markers logged yet." }
        var text = "LAB BOOK (latest per marker in the last \(days) days — the user's own logged health numbers, "
            + "not medical advice):\n" + (recent.isEmpty ? "  none in this window" : recent.joined(separator: "\n"))
        if !older.isEmpty {
            text += "\nOLDER THAN \(days) DAYS (history only, name the date if you use one):\n" + older.joined(separator: "\n")
        }
        return text
    }

    /// `get_my_logs`: read back what the user has LOGGED, by kind. Closes the write-without-read
    /// asymmetry — the coach could log a coffee/journal/marker but never recall them — with ONE tool
    /// instead of five. Each kind reads the SAME store the corresponding log/UI writes. An unknown kind
    /// returns recoverable text (never throws), and `lab` refuses without the second on-device-signals
    /// opt-in, mirroring `get_personal_patterns`. Never a bare empty string: a blank tool result is what
    /// makes a model hallucinate, so an empty log says so in words.
    func myLogsTool(kind: String, days: Int, onlySensitive: Bool = false) async -> String {
        switch kind.lowercased() {
        case "caffeine":
            // The day log keeps every drink (the short list below forgets after two days), coffee and tea logged as
            // food included under the food's id. A cup the log has not caught up with yet comes from the short list.
            let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
            let from = Repository.localDayKey(cutoff), to = Repository.localDayKey(Date())
            let foods = await repo.foodDays(from: from, to: to).values.flatMap(LogBook.caffeineRows)
            let rows = (await repo.logEntries(from: from, to: to)).filter { LogCatalog.caffeineItems.contains($0.item) && $0.answer != false }
                + foods
            var recent: [(at: Date, amount: String)] = rows.compactMap { r in
                // An entry with no time stands at the start of its day.
                guard let at = r.start.map({ Date(timeIntervalSince1970: TimeInterval($0)) }) ?? Repository.dayKeyDate(r.day),
                      r.start == nil || at >= cutoff else { return nil }
                let amount = r.unit == "mg" ? r.amount.map { "\(Int($0.rounded())) mg" } : nil
                return (at, amount ?? "unspecified amount")
            }
            let ids = Set(rows.map(\.id))
            recent += CaffeineLogStore.shared.intakes.filter { $0.at >= cutoff && !ids.contains("caffeine-\($0.id.uuidString)") }
                .map { ($0.at, $0.mg.map { "\(Int($0.rounded())) mg" } ?? "unspecified amount") }
            recent.sort { $0.at > $1.at }
            let estimate = CaffeineLogStore.shared.estimate()
            guard !recent.isEmpty else { return "No caffeine logged in the last \(days) days." }
            var lines = ["CAFFEINE LOG (newest first, last \(days) days):"]
            for i in recent.prefix(30) {
                let when = DateFormatter.localizedString(from: i.at, dateStyle: .short, timeStyle: .short)
                lines.append("  • \(when): \(i.amount)")
            }
            if estimate.hasActive {
                let mg = estimate.totalRemainingMg.map { " (~\(Int($0.rounded())) mg)" } ?? ""
                lines.append("Still active now: \(estimate.activeIntakeCount) intake(s)\(mg).")
            } else {
                lines.append("Nothing estimated still active right now.")
            }
            return lines.joined(separator: "\n")

        case "journal":
            let cutoffDay = Repository.localDayKey(Date().addingTimeInterval(-Double(days) * 86_400))
            let entries = (await repo.journalEntries()).filter {
                $0.day >= cutoffDay
                    && (onlySensitive == CoachSensitiveJournalPolicy.isSensitive(label: $0.question))
            }
                .sorted { $0.day > $1.day }
            guard !entries.isEmpty else {
                return onlySensitive
                    ? "No sensitive journal entries are available in the last \(days) days."
                    : "No non-sensitive journal entries in the last \(days) days."
            }
            var lines = [onlySensitive
                         ? "SENSITIVE JOURNAL LOG (newest first, last \(days) days):"
                         : "JOURNAL LOG (newest first, last \(days) days):"]
            for e in entries.prefix(40) {
                let val = e.numericValue.map { " = \($0)" } ?? (e.answeredYes ? ": yes" : ": no")
                lines.append("  • \(e.day) — \(e.question)\(val)")
            }
            return lines.joined(separator: "\n")

        case "lab":
            guard dataConsent, SveaDataGrants.load().allows(.labs) else {
                return "The user hasn't shared their Lab Book, so this isn't available."
            }
            guard let store = await repo.storeHandle() else { return "Couldn't open the local store." }
            var rows: [LabMarkerRow] = []
            for category in LabMarkerCategory.allCases {
                rows += (try? await store.labMarkers(category: category.rawValue)) ?? []
            }
            return Self.labBookLines(rows: rows, days: days, now: Date())

        case "hydration":
            guard NoopHydration.on else { return "The user turned water tracking off in Aura. Do not ask about water or hydration." }
            // The water screen's own figures: drinks credited, Apple Health and food water, against each
            // day's need (base, workouts, heat).
            let history = await repo.hydrationHistory(days: days, sex: ProfileStore().sex)
            let logged = history.filter(\.logged)
            guard !logged.isEmpty else { return "No hydration logged in the last \(days) days." }
            var lines = ["HYDRATION LOG (ml per day counted toward water, against that day's goal; goal hit at 80%; last \(days) days):"]
            for d in logged.reversed() {
                lines.append("  • \(Repository.localDayKey(d.date)): \(Int(d.totalMl.rounded())) of \(d.needMl) ml\(d.hit ? " (hit)" : "")")
            }
            return lines.joined(separator: "\n")

        case "mood":
            let cutoffDay = Repository.localDayKey(Date().addingTimeInterval(-Double(days) * 86_400))
            let series = (await repo.moodSeries()).filter { $0.day >= cutoffDay }
            guard !series.isEmpty else { return "No mood check-ins in the last \(days) days." }
            var lines = ["MOOD LOG (daily 1–5 check-in, newest first, last \(days) days):"]
            for (day, value) in series.sorted(by: { $0.day > $1.day }).prefix(40) {
                let v = Int(value.rounded())
                lines.append("  • \(day): \(v)/5 (\(MoodStore.label(for: v)))")
            }
            return lines.joined(separator: "\n")

        default:
            return "Unknown log kind \"\(kind)\". Choose one of: caffeine, journal, lab, hydration, mood."
        }
    }

    /// `get_zone_minutes`: time-in-zone (Zone 1–5) minutes over the user's recent workout HR, so a "did
    /// I hit Zone 2?" question — and `propose_plan`'s own Zone-2 prescriptions — can be checked against
    /// what was actually done. Wraps `Repository.workoutZoneMinutes` over the profile's resolved bands.
    /// Nil (no HR/workout data) returns a plain "no zone data" line, never an empty string.
    ///
    /// The output STATES the band definitions in bpm, because "Zone 2" is not a shared constant: the user
    /// can move the boundaries (`ProfileStore.hrZoneSet`), and a coach prescribing "Zone 2" against the
    /// textbook 60–70 % when this user's Zone 2 starts at 65 % is prescribing a different session than
    /// the one they'll ride.
    func zoneMinutesTool(days: Int) async -> String {
        let now = Int(Date().timeIntervalSince1970)
        let from = now - days * 86_400
        let zoneSet = ProfileStore().hrZoneSet
        guard let minutes = await repo.workoutZoneMinutes(from: from, to: now, zoneSet: zoneSet),
              minutes.count == 5 else {
            return "No workout heart-rate data in the last \(days) days to compute zone minutes."
        }
        var lines = [Self.zoneBandsLine(zoneSet),
                     "TIME IN ZONE (minutes, last \(days) days — from workout HR):"]
        for (i, m) in minutes.enumerated() {
            lines.append(String(format: "  Zone %d: %.0f min", i + 1, m))
        }
        return lines.joined(separator: "\n")
    }

    /// `estimate_session_effort`: what a PLANNED session is worth, so the coach can quote a real figure
    /// instead of inventing one its own arithmetic contradicts. Computed against the wearer's own bands
    /// and recent resting HR, which is why the answer restates both — an estimate the wearer can't
    /// reconcile with their own zones is just another number to distrust.
    func estimateSessionEffortTool(zone: Int?, durationMin: Int?) async -> String {
        guard let zone, (1...5).contains(zone) else {
            return "Name the zone as a number from 1 to 5."
        }
        guard let durationMin, durationMin > 0 else {
            return "Name how long the session lasts, in minutes."
        }
        let minutes = Double(min(durationMin, 600))
        let zoneSet = ProfileStore().hrZoneSet
        let resting = await recentRestingHR()
        guard let range = EffortFeasibility.sessionEffortRange(
            zone: zone, minutes: minutes, zoneSet: zoneSet, restingHR: resting) else {
            return "Not enough profile data to estimate that session's Effort yet."
        }
        return [Self.zoneBandsLine(zoneSet),
                String(format: "Resting HR used: %.0f bpm.", resting),
                EffortFeasibility.sentence(zone: zone, minutes: minutes, range: range),
                "Use this figure when you talk about the session — do not round it to a nicer number."]
            .joined(separator: "\n")
    }

    /// One line naming THIS user's zone boundaries in both % of HRmax and bpm. Pure + static so the
    /// prescribing paths (`propose_plan`, `estimate_session_effort`) and the reporting path
    /// (`get_zone_minutes`) all describe the bands the same way, and so it's testable without a store.
    nonisolated static func zoneBandsLine(_ zoneSet: HRZoneSet) -> String {
        let bands = zoneSet.zones.map { z in
            String(format: "Z%d %.0f–%.0f%% (%.0f–%.0f bpm)",
                   z.number, z.lowerPct * 100, z.upperPct * 100, z.lower.rounded(), z.upper.rounded())
        }.joined(separator: ", ")
        // Prefix match, not equality: the source is "custom-percent" or "custom-bpm" (the wearer can
        // define bands either way). An `== "custom"` check silently reported every custom set as the
        // standard bands, which is the exact confusion this line exists to prevent.
        let origin = zoneSet.source.hasPrefix("custom")
            ? "the user's OWN custom bands — do not assume the textbook 50/60/70/80/90"
            : "the standard %HRmax bands"
        return String(format: "HR ZONES (%@, HRmax %.0f bpm): ", origin, zoneSet.maxHR) + bands
    }

    /// `get_sleep_detail`: per-night stages/efficiency from the daily roll-up plus the rolling
    /// 14-night sleep-debt ledger (`SleepDebt.ledger`). Summary text only, never raw samples.
    func sleepDetailTool(nights: Int, includeVitals: Bool = true) async -> String {
        let n = max(1, min(nights, 14))
        let all = repo.days
        let recent = Array(all.suffix(n))
        guard !recent.isEmpty else { return "No sleep data recorded yet." }

        // Stage minutes (`SleepStager.hypnogramMetrics`) stay out of this tool deliberately — bed/wake
        // consistency is the most actionable thing a coach has on sleep, not a third data source
        // bloating every call.
        let now = Int(Date().timeIntervalSince1970)
        let sessions = await repo.allSleepSessions(days: n + 2)
        let habitual = await repo.habitualMidsleepSec()
        var text = Self.formatSleepDetail(recentDays: recent, sessions: sessions,
                                          habitualMidsleepSec: habitual, includeVitals: includeVitals)

        // Rolling sleep-debt ledger over the last 30 nights (14-night window inside the engine).
        let ledgerSessions = await repo.allSleepSessions(days: 32)
        let napSleepMinByDay = SleepModel.napSleepMinutesByDay(navDays: SleepModel.navDays(navSessions: ledgerSessions),
                                                               habitualMidsleepSec: habitual)
        let ledger = SleepDebt.ledger(series: all.suffix(30).map { ($0.day, $0.totalSleepMin) },
                                      needHours: SleepModel.debtNeedMin(days: all) / 60,
                                      adjustMinByDay: SleepModel.nightAdjustments(days: all, napSleepMinByDay: napSleepMinByDay))
        if !ledger.nights.isEmpty {
            let bal = ledger.balanceMin / 60
            let need = ledger.needMin / 60
            text += "\n\n" + String(format: "Sleep debt (rolling %d nights vs a %.1fh baseline need, plus each day's strain, less naps): %+.1fh %@",
                                    ledger.nights.count, need, bal,
                                    bal < 0 ? "(deficit — behind on sleep)" : "(surplus)")
        }
        return text
    }

    /// Pure formatter for `sleepDetailTool`: bed/wake times (keyed by wake-day exactly as
    /// `Repository.mergeSleep.endDay` does, so a night's times line up with its `DailyMetric` row) plus a
    /// comparison of last night's sleep midpoint to the user's LEARNED habitual midsleep
    /// (`repo.habitualMidsleepSec()` — the same value the Sleep tab's main-night picker uses).
    /// Consistency is the lever a coach can actually act on; only surfaced once there's enough history to
    /// have learned a habit, and only when the shift is large enough to be worth a line. Kept free of
    /// `repo`/store reads so it's unit-testable without a database.
    nonisolated static func formatSleepDetail(recentDays: [DailyMetric], sessions: [CachedSleepSession],
                                              habitualMidsleepSec: Int?, includeVitals: Bool = true) -> String {
        guard !recentDays.isEmpty else { return "No sleep data recorded yet." }

        func wakeDay(_ s: CachedSleepSession) -> String {
            let offsetSec = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(s.endTs)))
            return AnalyticsEngine.dayString(s.endTs, offsetSec: offsetSec)
        }
        let sessionByDay = Dictionary(sessions.map { (wakeDay($0), $0) }, uniquingKeysWith: { _, latest in latest })
        let clockFmt = DateFormatter()
        clockFmt.dateFormat = "HH:mm"
        clockFmt.timeZone = .current
        func clock(_ ts: Int) -> String { clockFmt.string(from: Date(timeIntervalSince1970: TimeInterval(ts))) }

        var lines = [includeVitals
                     ? "SLEEP DETAIL (newest first) — bed→wake, asleep(h), efficiency(%), deep/REM/light(min), disturbances, RHR, HRV:"
                     : "SLEEP DETAIL (newest first) — bed→wake, asleep(h), efficiency(%), deep/REM/light(min), disturbances:"]
        for d in recentDays.reversed() {
            var parts = ["  \(d.day):"]
            if let s = sessionByDay[d.day] {
                parts.append("\(clock(s.effectiveStartTs))→\(clock(s.endTs))")
            } else {
                parts.append("bed/wake —")
            }
            parts.append("slept " + (d.totalSleepMin.map { String(format: "%.1fh", $0 / 60) } ?? "—"))
            parts.append("eff " + (d.efficiency.map { "\(Int(Self.efficiencyPercent($0).rounded()))%" } ?? "—"))
            parts.append("deep " + (d.deepMin.map { "\(Int($0.rounded()))m" } ?? "—"))
            parts.append("REM " + (d.remMin.map { "\(Int($0.rounded()))m" } ?? "—"))
            parts.append("light " + (d.lightMin.map { "\(Int($0.rounded()))m" } ?? "—"))
            parts.append("disturbances " + (d.disturbances.map { "\($0)" } ?? "—"))
            if includeVitals {
                parts.append("RHR " + (d.restingHr.map { "\($0)" } ?? "—"))
                parts.append("HRV " + (d.avgHrv.map { "\(Int($0.rounded()))ms" } ?? "—"))
            }
            lines.append(parts.joined(separator: ", "))
        }

        if let habitual = habitualMidsleepSec, let lastNight = sessions.max(by: { $0.endTs < $1.endTs }) {
            let offsetSec = TimeZone.current.secondsFromGMT(
                for: Date(timeIntervalSince1970: TimeInterval(lastNight.endTs)))
            let secondsPerDay = 86_400
            let mid = (lastNight.effectiveStartTs + lastNight.endTs) / 2
            let localMid = (((mid + offsetSec) % secondsPerDay) + secondsPerDay) % secondsPerDay
            var diff = localMid - habitual
            if diff > secondsPerDay / 2 { diff -= secondsPerDay }
            if diff < -secondsPerDay / 2 { diff += secondsPerDay }
            let deltaMin = abs(diff) / 60
            if deltaMin >= 20 {
                lines.append("")
                lines.append("Last night's sleep midpoint was ~\(deltaMin) min \(diff >= 0 ? "later" : "earlier") "
                             + "than the user's usual, learned midsleep.")
            }
        }

        return lines.joined(separator: "\n")
    }

    /// `get_range_report`: the same per-metric stats + headlines the Trends report screen shows,
    /// over an arbitrary 7–365-day window (reuses `TrendsReportData.metricMaps` + `RangeReportEngine`).
    func rangeReportTool(days: Int) async -> String {
        let n = max(7, min(days, 365))
        let window = Array(repo.days.suffix(n))
        guard window.count >= 3, let first = window.first, let last = window.last else {
            return "Not enough recorded days for a range report yet."
        }
        let stress = await repo.series(key: "stress", source: "my-whoop", days: n)
        let stressByDay = Dictionary(stress.map { ($0.day, $0.value) }, uniquingKeysWith: { a, _ in a })
        let report = RangeReportEngine.build(
            metrics: TrendsReportData.metricMaps(from: window, stressByDay: stressByDay),
            start: first.day, end: last.day)
        guard !report.isEmpty else { return "No data in that range." }

        var lines = ["RANGE REPORT \(report.start) → \(report.end) (\(report.totalDays) days):"]
        if !report.headlines.isEmpty {
            lines.append("Headlines:")
            for h in report.headlines { lines.append("  • \(h)") }
        }
        lines.append("Per metric — mean, first→second half, trend, latest:")
        for s in report.metrics {
            let fmt: (Double) -> String = s.metric.usesOneDecimal
                ? { String(format: "%.1f", $0) } : { "\(Int($0.rounded()))" }
            let unit = s.metric.unit.isEmpty ? "" : " \(s.metric.unit)"
            lines.append("  \(s.metric.label): mean \(fmt(s.mean))\(unit), "
                         + "\(fmt(s.firstHalfMean))→\(fmt(s.secondHalfMean)) (\(s.trend.rawValue)), "
                         + "latest \(fmt(s.latest.value)) on \(s.latest.day) (n=\(s.n))")
        }
        return lines.joined(separator: "\n")
    }

    /// `get_training_preferences`: local behavioural evidence from accepted, declined and skipped plan
    /// decisions. It does not write memory or alter a plan; the coach must ask before acting on it.
    func trainingPreferencesTool(days: Int) -> String {
        CoachTrainingPreferences.report(proposals: CoachPlanStore.shared.proposals, days: days)
    }

    /// The coach's automatic context uses all four fixed horizons. A tool call can still request one
    /// focused range, while the proactive model sees whether a pattern is new, persistent, or absent.
    func longitudinalTrainingPreferences() -> String {
        CoachTrainingPreferences.longitudinalReport(proposals: CoachPlanStore.shared.proposals)
    }

    /// `get_data_catalog`: metadata-only local discovery. This is the router's first step when it needs
    /// to know whether a long-running or imported metric exists, before asking for a compact analysis.
    func dataCatalogTool(query: String? = nil) async -> String {
        let grants = SveaDataGrants.load()
        let includesLabBook = grants.allows(.labs)
        let entries = CoachDataCatalog.entriesVisibleToCoach(await repo.metricCatalog(), includesLabBook: includesLabBook)
        var areas: [CoachDataCatalog.Area] = []
        if grants.allows(.effort) {
            let workouts = await repo.workoutRows(days: 4_000)
            if !workouts.isEmpty { areas.append(.init(name: "Workout history", summary: "\(workouts.count) recorded sessions")) }
        }
        if grants.allows(.journal) || grants.allows(.tender) || grants.allows(.labs) {
            let journalCount = (await repo.journalEntries()).filter {
                grants.allows(.tender)
                    || !CoachSensitiveJournalPolicy.isSensitive(label: $0.question)
            }.count
            let caffeineCount = CaffeineLogStore.shared.intakes.count
            let hydrationDays = NoopHydration.on ? (await repo.hydrationHistory(days: 4_000)).filter { $0.value > 0 }.count : 0
            let moodDays = (await repo.moodSeries()).count
            var parts: [String] = []
            if journalCount > 0 { parts.append("\(journalCount) journal entries") }
            if caffeineCount > 0 { parts.append("\(caffeineCount) caffeine entries") }
            if hydrationDays > 0 { parts.append("\(hydrationDays) hydration days") }
            if moodDays > 0 { parts.append("\(moodDays) mood check-ins") }
            if grants.allows(.labs), let store = await repo.storeHandle() {
                let markerTypes = (try? await store.markerKeysPresent().count) ?? 0
                if markerTypes > 0 { parts.append("\(markerTypes) Lab Book marker types") }
            }
            if !parts.isEmpty { areas.append(.init(name: "Personal logs", summary: parts.joined(separator: ", "))) }
        }
        return CoachDataCatalog.report(entries: entries, areas: areas, query: query)
    }

    /// `get_metric_history`: a deliberately compact long-range read. The source database remains local;
    /// even when the selected coach provider is remote, it receives aggregate evidence only.
    func metricHistoryTool(metric rawMetric: String, days: Int, source requestedSource: String?) async -> String {
        let metric = Self.normalizedHistoryMetric(rawMetric)
        guard !metric.isEmpty else { return "Choose a metric to analyse, for example weight or hrv." }
        let includesLabBook = SveaDataGrants.load().allows(.labs)
        let sourceRequest = requestedSource?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if ["lab-book", "lab book"].contains(sourceRequest), !includesLabBook {
            return "The user hasn't shared their Lab Book, so this history isn't available."
        }
        let window = max(7, min(days, 3_650))
        let candidates: [String]
        switch sourceRequest {
        case "my-whoop": candidates = [Repository.whoopSource]
        case "apple-health": candidates = [Repository.appleHealthSource]
        case "health-connect": candidates = [Repository.healthConnectSource]
        case "lab-book", "lab book": candidates = [WhoopStore.labBookSourceId]
        case "oura", "oura-import": candidates = ["oura-import", "oura-api"]
        case "garmin", "garmin-import": candidates = ["garmin-import"]
        case "fitbit", "fitbit-import": candidates = ["fitbit-import", Repository.fitbitHealthSource]
        default:
            // A source is NEVER named by the user for an ordinary long-range question. Resolve a
            // day-by-day timeline locally instead: Apple Health may cover the years before a strap was
            // paired, while WHOOP owns newer days. `resolvedSeries` applies the metric-specific source
            // precedence and records the winner on every day, so neither source is silently ignored.
            let timeline = await automaticMetricTimeline(metric: metric, days: window,
                                                         includesLabBook: includesLabBook)
            if timeline.points.count >= 2 {
                let source = CoachMetricHistory.sourceSummary(from: timeline.points,
                                                               label: Self.historySourceLabel)
                return CoachMetricHistory.report(metric: Self.humanizeMetricKey(metric),
                                                 source: source.isEmpty ? "local sources" : source,
                                                 unit: Self.historyUnit(for: metric),
                                                 points: timeline.points.map { .init(day: $0.day, value: Self.historyValue(metric, $0.value)) })
            }
            // Continue with an exact-source discovery fallback for custom imported metrics that have
            // no declared cross-source mapping yet.
            candidates = metric == "weight"
                ? [Repository.appleHealthSource, Repository.healthConnectSource, Repository.whoopSource]
                : [Repository.whoopSource, Repository.appleHealthSource, Repository.healthConnectSource]
        }
        // The store may contain sources from a CSV, a ring, a watch or a future importer. Preserve the
        // preferred order above, then append any discovered source that actually holds this metric.
        let discovered = await repo.metricSources(key: metric)
        let allCandidates = (candidates + discovered).reduce(into: [String]()) { result, source in
            if !result.contains(source) { result.append(source) }
        }.filter { CoachLocalSourceAccess.permits($0, includesLabBook: includesLabBook) }
        let cutoff = Calendar.current.date(byAdding: .day, value: -(window - 1), to: Date()) ?? Date()
        let cutoffDay = Repository.localDayKey(cutoff)

        var available: [CoachMetricHistory.SourceSeries] = []
        for candidate in allCandidates {
            let rows = candidate == Repository.whoopSource
                ? await repo.exploreSeries(key: metric, source: candidate, days: window)
                : await repo.series(key: metric, source: candidate, days: window)
            // `exploreSeries` can fill an otherwise missing stored series from the in-memory daily
            // cache. Filter here as well, so that fallback never makes a requested time window wider.
            let windowed = rows.filter { $0.day >= cutoffDay }
            if windowed.count >= 2 {
                available.append(.init(source: candidate,
                                       points: windowed.map { CoachMetricHistory.Point(day: $0.day, value: Self.historyValue(metric, $0.value)) }))
            }
        }
        if let selected = CoachMetricHistory.bestAvailableSeries(from: available) {
            return CoachMetricHistory.report(metric: Self.humanizeMetricKey(metric),
                                             source: Self.historySourceLabel(selected.source),
                                             unit: Self.historyUnit(for: metric), points: selected.points)
        }
        return "No usable local \(Self.humanizeMetricKey(metric)) history was found in the last \(window) days. "
            + "It may not have been imported or recorded yet."
    }

    /// Build the automatic, provenance-preserving history that powers ordinary questions such as
    /// "How did my weight change last year?". The user does not have to ask for an Apple-Health view:
    /// body/activity values start with Apple Health, while WHOOP-specific values start with WHOOP.
    /// The repository fills uncovered days from compatible sources and keeps the winning source on every
    /// point. A second resolution supplies the complementary source for metrics where Health is primary.
    private func automaticMetricTimeline(metric: String, days: Int,
                                         includesLabBook: Bool) async -> MetricSeriesResolution {
        let healthPrimary: Set<String> = [
            "weight", "body_fat", "lean_mass", "bmi", "steps", "active_kcal", "basal_kcal", "vo2max"
        ]
        let primary = healthPrimary.contains(metric) ? Repository.appleHealthSource : Repository.whoopSource
        let secondary = primary == Repository.appleHealthSource ? Repository.whoopSource : Repository.appleHealthSource
        let first = await repo.resolvedSeries(key: metric, source: primary, days: days)

        // `resolvedSeries` already provides Apple Health as a fallback for WHOOP-compatible vitals.
        // Health-primary body/activity series need the inverse fallback so an Apple gap still exposes an
        // otherwise valid WHOOP day. Keep the policy local and exclude Lab Book unless that separate
        // consent was granted.
        var byDay = Dictionary(first.points.map { ($0.day, $0) }, uniquingKeysWith: { existing, _ in existing })
        let second = await repo.resolvedSeries(key: metric, source: secondary, days: days)
        for point in second.points where byDay[point.day] == nil {
            guard CoachLocalSourceAccess.permits(point.source, includesLabBook: includesLabBook) else { continue }
            byDay[point.day] = point
        }
        let points = byDay.values.sorted { $0.day < $1.day }
        return MetricSeriesResolution(requestedSource: primary,
                                      candidates: first.candidates + second.candidates,
                                      points: points)
    }

    private static func normalizedHistoryMetric(_ raw: String) -> String {
        switch raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "weight", "body_weight", "body mass", "body_mass", "weight_kg": return "weight"
        case "resting hr", "resting-heart-rate", "resting_heart_rate", "rhr": return "resting_hr"
        case "sleep", "sleep_minutes", "asleep_min": return "sleep_total_min"
        default: return raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func historySourceLabel(_ source: String) -> String {
        CoachLocalSourceLabel.label(source)
    }

    private static func historyUnit(for metric: String) -> String? {
        switch metric {
        case "weight": return "kg"
        case "hrv": return "ms"
        case "resting_hr", "rhr", "avg_hr", "max_hr": return "bpm"
        case "sleep_total_min", "asleep_min", "sleep_deep_min", "sleep_rem_min", "sleep_light_min": return "min"
        case "steps": return "steps"
        case "active_kcal", "energy_kcal": return "kcal"
        case "spo2", "sleep_efficiency": return "%"
        default: return nil
        }
    }

    /// Sleep efficiency as a percent. The daily column keeps a 0–1 fraction, a WHOOP export's series keeps
    /// 0–100; a value of 1 or less is a fraction.
    nonisolated static func efficiencyPercent(_ value: Double) -> Double { value <= 1 ? value * 100 : value }

    /// A history point on one scale: sleep efficiency mixes the two scales above, so it is read as a percent.
    nonisolated static func historyValue(_ metric: String, _ value: Double) -> Double {
        metric == "sleep_efficiency" ? efficiencyPercent(value) : value
    }

    /// Proactively generate "Today's brief" the first time the Coach opens, readiness + a training
    /// prescription + one recovery tip, without the user typing. Requires a key + data consent.
    /// Start a fresh "Today's brief" if the active conversation doesn't have one for TODAY yet, and no
    /// brief has been generated anywhere today (`ai.lastBriefDay`, the logical day, rolls 04:00 — same
    /// semantics as the rest of the app). Fixes the old per-conversation-only gate: reopening a
    /// conversation whose last message predates today now gets caught up with a fresh brief instead of
    /// silently showing Monday's brief on Friday, while two conversations opened the same day don't each
    /// get their own.
    @discardableResult
    func startBriefIfNeeded() async -> Bool {
        guard CoachFeaturePrefs.isEnabled else { return false }
        let today = Repository.logicalDayKey(Date())
        guard CoachBriefStamp.lastBriefDay() != today else { return false }
        // A hand-corrected night invalidates the brief that was built on the old numbers. That re-run
        // has to get PAST the "this thread already has today's messages" gate below — the messages it
        // is replacing are exactly what would block it.
        let stale = CoachBriefStamp.isStale(today: today)
        if !stale, let last = messages.last, Repository.logicalDayKey(last.date) == today { return false }
        CoachBriefStamp.clearStale()

        // Don't plan a day on a night that hasn't settled. When the strap has not finished offloading,
        // the recorded wake is where the sync stopped rather than where the wearer woke, recovery is
        // scored on a truncated window, and a brief written now is confidently wrong. Staying silent
        // (and NOT stamping the day) means the brief happens for real once the data lands.
        if await unconfirmedWakeNeedingReview() != nil { return false }
        // Each day's brief lands in its OWN thread (#R8) so yesterday's can be archived out of the main
        // history list without disturbing the user's real chats. The gate above guarantees the active
        // thread is stale or empty here, so switching away from it is never disruptive.
        startBriefThread()
        let spoke = await runBriefCancellable()
        archiveStaleAutoThreads()
        return spoke
    }

    /// Give the day's brief its own thread (#R8). Reuse the active conversation only when it's already
    /// empty — otherwise the brief would append onto the user's last chat and could never be archived
    /// on its own. Mirrors `newConversation`'s summarise-on-leave and empty-reuse rules.
    private func startBriefThread() {
        if let cur = activeConversation, cur.messages.isEmpty { return }
        if let leaving = activeConversationID { maybeSummarize(leaving) }
        let fresh = CoachConversation(title: String(localized: "Today's brief"))
        conversations.insert(fresh, at: 0)
        activeConversationID = fresh.id
        chartsByMessage = [:]
        clearError()
    }

    /// Day-boundary sweep (#R8): archive auto-only threads — a brief or nudge the user never replied to —
    /// whose last activity predates today, moving them into the history's Archived section. Never touches
    /// the active thread, a thread the user actually took a turn in, or one already archived. Purely
    /// additive: nothing is deleted, and an archived thread stays findable and restorable.
    func archiveStaleAutoThreads() {
        var list = conversations
        if Self.archiveStale(&list, activeID: activeConversationID) { conversations = list }
    }

    /// The sweep on a plain list (also used by the first load of the history). True when it archived any.
    static func archiveStale(_ list: inout [CoachConversation], activeID: UUID?) -> Bool {
        let today = Repository.logicalDayKey(Date())
        var changed = false
        for idx in list.indices {
            let c = list[idx]
            guard !c.archived, c.id != activeID, c.isAutoOnly,
                  let last = c.messages.last,
                  Repository.logicalDayKey(last.date) != today else { continue }
            list[idx].archived = true
            changed = true
        }
        return changed
    }

    /// Run the brief as `sendTask` so the composer's Stop button actually cancels it — previously the
    /// button rendered during a brief but cancelled nothing. A cancelled brief doesn't stamp the day,
    /// so it is retried on the next open.
    @discardableResult
    func runBriefCancellable() async -> Bool {
        guard !sending else { return false }
        // `sendTask` must hold the REAL work, not a wrapper awaiting it: cancelling a task that merely
        // awaits another does not cancel that other one, and `stop()` cancels whatever is in `sendTask`.
        // So the outcome travels through `lastAutoTurnSpoke` rather than through the task's result type.
        lastAutoTurnSpoke = false
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            self.lastAutoTurnSpoke = await self.generateBrief()
        }
        sendTask = task
        await task.value
        if sendTask == task { sendTask = nil }
        return lastAutoTurnSpoke
    }

    /// The morning brief's instruction, split out so it's testable and so part (2) can require a
    /// structured proposal — but ONLY when the tool to make one is actually on the wire. When it isn't
    /// (a non-tool provider, consent off), it mirrors W1's honesty: name the session, don't pretend to
    /// have recorded it. Part (2) is where "the text should work that way too" lives — the brief names
    /// today's session concretely and says it's waiting on a yes (WHOOP's Daily-Outlook tone, NOOP's
    /// consent model).
    ///
    /// The two branches differ in their OPENING PREMISE, not just part (2). "Based on the data above" is
    /// only true on the non-tool path, where `buildFullContext()` really did put charge/HRV/rest/readiness
    /// in the message. On the tool path the brief runs on `toolModeContext` — a short note plus the plan
    /// block, no numbers at all — so a brief that opened the same way for both was asking the model to
    /// cite figures it had never been given. The tool-mode premise instead requires fetching them first.
    static func briefInstruction(toolsActive: Bool) -> String {
        guard toolsActive else {
            return """
            Based on the data above, give me TODAY'S coaching brief — kept tight, no preamble, three \
            short parts: \
            (1) my readiness in one line, citing charge, HRV and rest; \
            (2) how hard today should be, in one line — an easy day (a walk is plenty), a steady one, or a \
            good day to push — and what to avoid. Name the kind of day, not a specific session; \
            (3) one specific thing to improve my charge. Be punchy and motivating — not long.
            """
        }
        return """
        You have not been given any of my numbers yet. Before you write anything, call get_readiness and \
        get_biometric_summary; call get_charge_drivers too if my Charge is notably high or low, and \
        get_sleep_detail if sleep is the story. Once you have real numbers, give me TODAY'S coaching brief \
        — kept tight, no preamble, three short parts: \
        (1) my readiness in one line, citing the charge, HRV and rest you just fetched; \
        (2) how hard today should be, in one line — an easy day (a walk is plenty), a steady one, or a \
        good day to push — and what to avoid. Name the kind of day, not a specific session, and never \
        say you've recorded or scheduled anything; \
        (3) one specific thing to improve my charge, grounded in what get_charge_drivers showed. Be punchy \
        and motivating — not long.
        """
    }

    /// Shared brief generation: build today's context and ask the provider for the three-part brief.
    /// Gated on a key + data consent; `!sending` prevents overlapping a brief with an in-flight message.
    @discardableResult
    private func generateBrief() async -> Bool {
        var spoke = false
        guard isConfigured, dataConsent, !SveaDataGrants.load().allowed.isEmpty, !sending else { return spoke }
        guard let key = resolvedKey else { return spoke }
        clearError()
        memoryWrites = []
        sending = true
        defer { sending = false }

        // Same reason as in `send()`: on OpenRouter, whether tools are live is a per-model fact we may
        // not know yet, and the brief is exactly where a missing propose_plan hurts most.
        await ensureOpenRouterCapabilities()

        let context = toolCallingActive ? toolModeContext : await buildFullContext()
        // Empty context (tool path, nothing pending) → the instruction alone, no dangling "---" separator.
        // One near trophy may close the brief, at most once a week (trophies plan U2).
        let recovery = repo.days.last { $0.day == Repository.localDayKey(Date()) }?.recovery
        let mention = SveaProgress.weeklyMention(recovery: recovery, grants: SveaDataGrants.load())
        let instruction = Self.briefInstruction(toolsActive: toolCallingActive) + (mention.map { "\n\n" + $0 } ?? "")
        let briefContent = context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? instruction
            : context + "\n\n---\n\n" + instruction
        let wire: [(role: ChatMessage.Role, content: String)] = [(.user, briefContent)]
        do {
            let reply = try await callProvider(key: key, messages: wire)
            let clean = reply.ending == .empty ? "" : CoachFollowUps.split(reply.text).body
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                appendMessage(ChatMessage(role: .assistant, text: "Today's brief\n\n" + clean,
                                          toolsUsed: reply.toolsUsed, origin: .brief,
                                          memoryWrites: takeMemoryWrites()))
                // Stamp only on genuine success, so a network failure doesn't burn the day's slot — a
                // retry (reopening the conversation after a day boundary) can still land one.
                CoachBriefStamp.stamp(day: Repository.logicalDayKey(Date()))
                if mention != nil { SveaProgress.markMentioned() }
                spoke = true
            }
        } catch let e as AICoachError {
            setError(e)
        } catch {
            // A user-initiated Stop is not an error — and must not stamp the day (see above), so the
            // brief comes back on the next open instead of silently vanishing until tomorrow.
            if !Self.isCancellation(error) {
                setError(error)
            }
        }
        return spoke
    }
}
