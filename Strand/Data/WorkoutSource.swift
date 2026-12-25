import Foundation
import WhoopStore
import StrandAnalytics   // WorkoutsTrace: the dedup-decision line formatter for the Workouts test mode

/// Origin of a workout row, classified from its stored `source` column. The macOS read model
/// (`WorkoutRow`) carries no `deviceId`, so the row's origin has to be recovered from `source`.
/// Stored values today:
///   - "whoop"        — WhoopImporter (imported WHOOP session)
///   - "apple_health" / "apple-health" — AppleHealthImport
///   - "manual"       — AppModel.endWorkout (v1.67 live session) AND the retro add/edit sheet
///   - "my-whoop-noop"— legacy IntelligenceEngine detected bouts (source == the computed deviceId,
///                       i.e. it ends in "-noop"). These remain readable/editable but are no longer
///                       created or reconciled by `analyzeRecent`.
///
/// Classification order matters: "-noop" is checked BEFORE "whoop" because the computed id
/// "my-whoop-noop" also contains the substring "whoop".
enum WorkoutSource: Equatable {
    case whoop, apple, detected, manual, lifting, activityFile

    /// Canonical Apple Health source id written by new imports. The early rows used the underscore
    /// spelling, so reads must accept both — see `isAppleHealth`.
    static let appleHealthSource = "apple-health"
    /// Namespace and source of activities read from the wearer's Strava account (`StravaSync`). They behave as
    /// an imported activity file: read-only here, changed on Strava.
    static let stravaSource = "strava"
    private static let legacyAppleHealthSource = "apple_health"

    static func classify(_ source: String) -> WorkoutSource {
        let s = source.lowercased()
        if s.hasSuffix("-noop") { return .detected }   // BEFORE whoop: "my-whoop-noop" contains "whoop"
        if s == "manual" { return .manual }
        if s == "lifting" { return .lifting }          // imported Hevy / Liftosaur strength session
        if s == "activity-file" { return .activityFile } // imported GPX / TCX / FIT activity file
        if s == stravaSource { return .activityFile }    // read from Strava: a GPS activity, read-only like a file
        if isAppleHealth(s) { return .apple }          // both spellings → Apple Health
        if s.contains("whoop") { return .whoop }
        return .apple
    }

    /// The sessions the day's energy reads at the bout's gate: every row the wearer started, logged, imported or
    /// confirmed, which is every row but a detected one (the rule the day's Effort uses). `rows` come from
    /// `Repository.workoutRows`, which already leaves out dismissed and removed rows and joins cross-source
    /// twins. The session's own calories ride along only where their meaning is known: a hand-logged or
    /// recorded session holds Aura's gross figure (resting included), a Health import holds active energy.
    /// A strength session also carries its MET value, unless its calories are the wearer's own (typed by hand,
    /// or measured and imported from Health): those stand as they are.
    static func energySpans(_ rows: [WorkoutRow]) -> [Calories.WorkoutSpan] {
        rows.compactMap { row in
            guard classify(row.source) != .detected, row.endTs > row.startTs else { return nil }
            // A merged session's calories mean what they mean in the copy they came from.
            let kind = classify(energySource(row))
            let known = kind == .manual || kind == .apple
            let kcal = known ? row.energyKcal.flatMap { $0 > 0 ? $0 : nil } : nil
            let ownFigure = kcal != nil && (row.kcalTyped == true || kind == .apple)
            return Calories.WorkoutSpan(start: row.startTs, end: row.endTs, kcal: kcal,
                                        kcalIsGross: kind == .manual,
                                        met: ownFigure ? nil : Calories.sessionMET(sport: row.sport))
        }
    }

    /// The source a row's calories came from: its own, or the copy that gave them.
    static func energySource(_ row: WorkoutRow) -> String {
        row.merged.flatMap { m in m.energy.map { m.members[$0].source } } ?? row.source
    }

    /// The source a row's heart rate came from.
    static func heartSource(_ row: WorkoutRow) -> String {
        row.merged.flatMap { m in m.heart.map { m.members[$0].source } } ?? row.source
    }

    /// The calories a workout row sends to Health as active energy: Aura's own gross figure (a recorded,
    /// hand-logged or detected session) less the resting energy of its time; any other source as it came.
    static func healthActiveEnergyKcal(_ row: WorkoutRow, profile: UserProfile) -> Double? {
        guard let kcal = row.energyKcal else { return nil }
        switch classify(energySource(row)) {
        case .manual, .detected:
            return Calories.netWorkoutKcal(grossKcal: kcal, seconds: Double(row.endTs - row.startTs), profile: profile)
        default:
            return kcal
        }
    }

    /// A stable text of the spans that touch `[lo, hi)`, for the day caches' keys. Empty when none do, so a day
    /// without sessions keeps the key it had.
    static func energySpanWitness(_ spans: [Calories.WorkoutSpan], from lo: Int, to hi: Int) -> String {
        spans.filter { $0.start < hi && lo < $0.end }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
            .map { "\($0.start)-\($0.end):\($0.kcal.map { "\($0)" } ?? "nil"):\($0.kcalIsGross ? "g" : "n")"
                + ($0.met.map { ":met\($0)" } ?? "") }
            .joined(separator: ",")
    }

    /// True for an Apple Health workout row regardless of which spelling it was stored under —
    /// the canonical `apple-health` or the legacy `apple_health`. Case-insensitive. Counts that
    /// filter Apple-logged workouts (Today, the Apple Health page) MUST go through this so existing
    /// underscore rows still tally.
    static func isAppleHealth(_ source: String) -> Bool {
        let s = source.lowercased()
        return s == appleHealthSource || s == legacyAppleHealthSource
    }

    /// Sport-cell text. The detector stores the machine token "detected"; show it as a neutral
    /// "Activity" (we don't claim a sport we didn't actually classify). WHOOP sport names arrive as
    /// concatenated camelCase (e.g. "TraditionalStrengthTraining"), which reads as one long
    /// unbreakable word and truncates badly — split it into words on the lower→Upper boundary so it
    /// renders "Traditional Strength Training". Already-spaced labels (manual/edited) pass through. (#175)
    static func displaySport(_ sport: String) -> String {
        if sport == "detected" { return String(localized: "Activity") }
        return splitCamelCase(sport)
    }

    /// The camelCase splitter shared by the display and KEY paths. Deliberately NOT localized: the
    /// key path below must be locale-stable.
    private static func splitCamelCase(_ sport: String) -> String {
        if sport.isEmpty || sport.contains(" ") { return sport }
        var out = ""
        var prev: Character?
        for ch in sport {
            if let p = prev, ch.isUppercase, !p.isUppercase { out.append(" ") }
            out.append(ch)
            prev = ch
        }
        return out
    }

    /// The locale-stable editable form: what an edit field should SEED so a save round-trips a stable
    /// token ("Activity", never a translated word that would split cross-source dedup per language).
    static func editableSport(_ sport: String) -> String {
        sport == "detected" ? "Activity" : splitCamelCase(sport)
    }

    // MARK: - Dismissed legacy detected bouts
    //
    // Before #2187 the engine wiped + re-derived "detected" rows every run, so the durable "this isn't a
    // workout" record had to be a list of dismissed spans in UserDefaults. New passes preserve history
    // and create no such rows, but the tombstones remain load-bearing for existing databases and suppress
    // a matching confirmation candidate during the transition. (#107/#2187)

    /// UserDefaults key holding the dismissed spans as "startTs:endTs" strings.
    static let dismissedDefaultsKey = "workouts.dismissedDetected"

    /// Parse "startTs:endTs" spans (UserDefaults string array). Malformed / non-positive-width
    /// entries are dropped so a corrupt value can never hide everything.
    static func parseDismissedSpans(_ raw: [String]) -> [(start: Int, end: Int)] {
        raw.compactMap { s in
            let parts = s.split(separator: ":")
            guard parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]), b > a else { return nil }
            return (a, b)
        }
    }

    /// The "startTs:endTs" token persisted for a dismissed row (caller appends it to the defaults list).
    static func dismissedToken(for row: WorkoutRow) -> String { "\(row.startTs):\(row.endTs)" }

    /// Read-time filter: a legacy DETECTED row overlapping any dismissed span is hidden. Imported/manual
    /// rows are never auto-hidden. Half-open overlap test: `row.start < span.end && span.start < row.end`.
    static func isDismissed(_ row: WorkoutRow, spans: [(start: Int, end: Int)]) -> Bool {
        classify(row.source) == .detected
            && spans.contains { row.startTs < $0.end && $0.start < row.endTs }
    }

    // MARK: - Cross-source dedup (#687)
    //
    // The SAME activity can land twice: once live, Bluetooth-tracked under the strap (rich — real HR
    // trace, strain, zones, route), and once imported from Health Connect / Apple Health for the same
    // window (thin — usually just duration + calories). They sit under different deviceIds/sources, so
    // the workout list shows both as separate sessions. Collapse a pair that is clearly the same bout
    // (overlapping time window + same sport) to a single richer entry.
    //
    // Pure + deterministic so both platforms and the unit test share one rule. Run AFTER the dismissed
    // filter, BEFORE the final sort, on the combined multi-source list.

    /// Normalised sport key for cross-source matching. Folds the WHOOP camelCase token and a
    /// human-readable import label to the same key ("TraditionalStrengthTraining" and
    /// "Traditional Strength Training" → "traditionalstrengthtraining"), case- and space-insensitive,
    /// so the same activity matches across sources. "detected"/"Activity" both fold to "activity".
    /// LOCALE-STABLE by construction: computed from the raw token, never the localized display (a
    /// localized word here would vary the dedup key and the trace allowlist per user language).
    static func sportKey(_ sport: String) -> String {
        editableSport(sport).lowercased().filter { !$0.isWhitespace }
    }

    /// The set of `sportKey`s for the named catalogue (Running, Cycling, … Padel, Other), computed once.
    /// Used ONLY by the TRACE path to decide whether a key is a known, non-PII catalogue sport.
    private static let catalogSportKeys: Set<String> =
        Set(WorkoutCatalog.all.map { sportKey($0.name) })

    /// PRIVACY (TRACE PATH ONLY): a redaction-safe sport key for the Workouts test-mode trace. `sportKey`
    /// returns a free-typed name verbatim (folded), so a user-named sport like "Johns Birthday 5k" would
    /// otherwise surface as `sport=johnsbirthday5k` in the export, which `redactPii` cannot catch. Here we
    /// emit the key ONLY when it matches the known named catalogue; any off-catalogue / free-text sport
    /// folds to the generic "custom" so genuine user text can never enter a shared bundle. The user-facing
    /// `displaySport` is unchanged - this is purely the diagnostic-line token. "detected"/"Activity" fold to
    /// "activity" via `sportKey` and that IS a catalogue-independent known token, so it is allowed through.
    static func traceSportKey(_ sport: String) -> String {
        let key = sportKey(sport)
        if key == "activity" { return key }   // the detector's neutral token, never user text
        return catalogSportKeys.contains(key) ? key : "custom"
    }

    /// How many "rich" captured signals a row carries — the tiebreak for which duplicate to keep.
    /// A live-tracked strap session scores high (HR trace, peak, strain, zones, distance); a thin
    /// import scores low. Energy is the most commonly-present import field so it is weighted lowest.
    static func richness(_ row: WorkoutRow) -> Int { WorkoutFusion.richness(row) }

    /// True when two rows are the SAME activity from different sources: same normalised sport AND their
    /// time windows overlap by more than half of the shorter session. The >50%-of-shorter test (not bare
    /// touching) keeps two genuinely back-to-back same-sport sessions distinct while still catching the
    /// small start/end drift between a live capture and its import.
    static func sameActivity(_ a: WorkoutRow, _ b: WorkoutRow) -> Bool {
        sportKey(a.sport) == sportKey(b.sport) && WorkoutFusion.overlaps(a, b)
    }

    /// What `WorkoutFusion` needs to know from the app: what a source is, where the maps are, and which pairs the
    /// wearer said are separate.
    static func fusionRules(separate: Set<String> = []) -> WorkoutFusion.Rules {
        WorkoutFusion.Rules(
            kind: { row in
                switch classify(row.source) {
                case .whoop, .detected, .manual: return .own
                case .apple: return .healthStore
                case .lifting: return .lifting
                case .activityFile: return .activityFile
                }
            },
            sportKey: sportKey,
            hasRoute: { RouteStore.hasRoute(startTs: $0.startTs, sport: $0.sport) },
            separate: separate.isEmpty ? { _, _ in false } : { separate.contains(pairToken($0, $1)) })
    }

    // MARK: - "These are separate"

    /// Pairs the wearer took apart after Aura joined them, as `pairToken`s. Only the link is stored: the rows
    /// themselves are never touched.
    static let separateKey = "noop.workouts.separate.v1"
    static func rowToken(_ row: WorkoutRow) -> String { "\(row.source)|\(row.startTs)|\(row.sport)" }
    static func pairToken(_ a: WorkoutRow, _ b: WorkoutRow) -> String { [rowToken(a), rowToken(b)].sorted().joined(separator: "\n") }

    static func separatePairs(_ defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: separateKey) ?? [])
    }

    /// Takes `part` out of the entry `members` make: it stays apart from every one of them.
    static func separate(_ part: WorkoutRow, from members: [WorkoutRow], in defaults: UserDefaults = .standard) {
        let pairs = members.filter { rowToken($0) != rowToken(part) }.map { pairToken($0, part) }
        defaults.setIfChanged(Array(separatePairs(defaults).union(pairs)).sorted(), forKey: separateKey)
    }

    /// Whether the wearer took this session out of another one.
    static func isSeparated(_ row: WorkoutRow, in defaults: UserDefaults = .standard) -> Bool {
        let token = rowToken(row)
        return separatePairs(defaults).contains { $0.components(separatedBy: "\n").contains(token) }
    }

    /// Lets this session join its copies again.
    static func combineAgain(_ row: WorkoutRow, in defaults: UserDefaults = .standard) {
        let tokens = Set((row.merged?.members ?? [row]).map(rowToken))
        let left = separatePairs(defaults).filter { tokens.isDisjoint(with: $0.components(separatedBy: "\n")) }
        defaults.setIfChanged(left.sorted(), forKey: separateKey)
    }

    /// An edit that moves a session's start or renames it keeps what the wearer said about it.
    static func carrySeparations(from old: WorkoutRow, to new: WorkoutRow, in defaults: UserDefaults = .standard) {
        let before = rowToken(old), after = rowToken(new)
        let pairs = separatePairs(defaults)
        guard before != after, !pairs.isEmpty else { return }
        let moved = pairs.map { pair in
            let parts = pair.components(separatedBy: "\n")
            return parts.contains(before) ? parts.map { $0 == before ? after : $0 }.sorted().joined(separator: "\n") : pair
        }
        defaults.setIfChanged(moved.sorted(), forKey: separateKey)
    }

    // MARK: - Detected-vs-real overlap collapse (#975)
    //
    // Grandfathered generic detections can overlap a real workout logged later. `sameActivity` cannot collapse
    // that pair because their SPORTS differ ("detected" vs the user's sport), so the wider generic row would
    // otherwise remain beside the real one indefinitely. This read-time guard hides a DETECTED row when its
    // window overlaps a REAL (non-detected) session by more than half of the shorter of the two. The
    // >50%-of-shorter test (not bare touching) keeps a genuinely separate back-to-back session distinct,
    // matching `sameActivity`'s overlap rule. It runs BEFORE same-sport cross-source dedup.

    /// True when `detected` (a detected bout) is a redundant shadow of `real` (a logged session of any source
    /// other than detected): their windows overlap by more than half of the shorter session. Order matters ,
    /// `detected` must be the detected row and `real` a non-detected row; the caller enforces that.
    static func detectedShadowsReal(_ detected: WorkoutRow, _ real: WorkoutRow) -> Bool {
        let overlap = min(detected.endTs, real.endTs) - max(detected.startTs, real.startTs)
        guard overlap > 0 else { return false }
        let shorter = max(1, min(detected.endTs - detected.startTs, real.endTs - real.startTs))
        return Double(overlap) > 0.5 * Double(shorter)
    }

    /// Drop every DETECTED row whose window shadows a REAL (non-detected) session in the same list (#975), so
    /// the live/manual session and its detected twin never both show. Order-stable; a list with no detected
    /// row, or no real row, passes through unchanged. Runs before `dedupCrossSource`.
    static func dropDetectedShadows(_ rows: [WorkoutRow]) -> [WorkoutRow] {
        let reals = rows.enumerated()
            .filter { classify($0.element.source) != .detected }
            .sorted { lhs, rhs in
                lhs.element.startTs == rhs.element.startTs
                    ? lhs.offset < rhs.offset
                    : lhs.element.startTs < rhs.element.startTs
            }
        guard !reals.isEmpty else { return rows }
        var dropped = Set<Int>()
        var nextReal = 0
        var active: [(offset: Int, element: WorkoutRow)] = []
        for detected in rows.enumerated()
            .filter({ classify($0.element.source) == .detected })
            .sorted(by: { lhs, rhs in
                lhs.element.startTs == rhs.element.startTs
                    ? lhs.offset < rhs.offset
                    : lhs.element.startTs < rhs.element.startTs
            }) {
            while nextReal < reals.count, reals[nextReal].element.startTs < detected.element.endTs {
                active.append(reals[nextReal])
                nextReal += 1
            }
            active.removeAll { $0.element.endTs <= detected.element.startTs }
            if active.contains(where: { detectedShadowsReal(detected.element, $0.element) }) {
                dropped.insert(detected.offset)
            }
        }
        return rows.enumerated().compactMap { dropped.contains($0.offset) ? nil : $0.element }
    }

    /// Leaves out a Fitbit workout read from Google when another source holds the same time: a session of the
    /// wearer's own, or Apple Health's copy of this very workout. Their names do not count, since a Fitbit names what
    /// it noticed by itself (a lift can be a "Walking"); they must share 60 % of the longer one. A detected bout does
    /// not count either: the Fitbit's session is the better of those two (`dropDetectedShadows`).
    static func dropFitbitCopies(_ rows: [WorkoutRow], separate: Set<String> = []) -> [WorkoutRow] {
        let fitbit = Repository.fitbitHealthSource
        guard rows.contains(where: { $0.source == fitbit }) else { return rows }
        let others = rows.filter { $0.source != fitbit && classify($0.source) != .detected }.sorted { $0.startTs < $1.startTs }
        return rows.filter { row in
            guard row.source == fitbit else { return true }
            for other in others {
                if other.startTs >= row.endTs { break }
                let shared = min(row.endTs, other.endTs) - max(row.startTs, other.startTs)
                let longer = max(1, row.endTs - row.startTs, other.endTs - other.startTs)
                if Double(shared) >= 0.6 * Double(longer), !separate.contains(pairToken(row, other)) { return false }
            }
            return true
        }
    }

    /// Every session once (`WorkoutFusion`): copies from several sources become one row that takes each figure
    /// from the best of them. Order-stable, and a list without copies passes through unchanged.
    /// #975: a DETECTED bout that shadows a real logged session is dropped FIRST so the transient
    /// live+detected duplicate never shows and can't pollute the Effort/HR read-out.
    static func dedupCrossSource(_ rows: [WorkoutRow], separate: Set<String> = []) -> [WorkoutRow] {
        WorkoutFusion.fused(dropDetectedShadows(dropFitbitCopies(rows, separate: separate)), rules: fusionRules(separate: separate))
    }

    /// A short, source-only descriptor of a row for the Workouts test-mode dedup trace ("strap" / "apple" /
    /// "detected" / "manual" / "lifting" / "activityFile"). No timestamps or free text.
    static func sourceLabel(_ row: WorkoutRow) -> String {
        switch classify(row.source) {
        case .whoop:        return "strap"
        case .apple:        return "apple"
        case .detected:     return "detected"
        case .manual:       return "manual"
        case .lifting:      return "lifting"
        case .activityFile: return "activityFile"
        }
    }

    /// Diagnostic twin of `dedupCrossSource(...)` for the Workouts & GPS test mode: returns the BYTE-IDENTICAL
    /// kept list (the SAME pass) plus a trace line per collapsed pair naming the
    /// kept vs dropped source and their richness. The kept output equals `dedupCrossSource(...)` exactly, so
    /// the trace can never diverge from the list the screen shows. Only called when the mode is on.
    /// #975: it FIRST drops any detected shadow of a real session (the SAME `dropDetectedShadows` step the
    /// plain path runs) and emits one `detectedBout verdict=droppedShadow` line per drop, so the export shows
    /// exactly which detected twin was suppressed to keep the live/manual session single.
    static func dedupCrossSourceTrace(_ rows: [WorkoutRow]) -> (kept: [WorkoutRow], trace: [String]) {
        var lines: [String] = []
        let rows = dropFitbitCopies(rows, separate: separatePairs())
        // Detected-shadow drop first (byte-identical to dedupCrossSource's `dropDetectedShadows`), tracing each.
        let reals = rows.filter { classify($0.source) != .detected }
        var input: [WorkoutRow] = []
        input.reserveCapacity(rows.count)
        for row in rows {
            if classify(row.source) == .detected,
               let hit = reals.first(where: { detectedShadowsReal(row, $0) }) {
                let durMin = max(0, (row.endTs - row.startTs) / 60)
                lines.append(WorkoutsTrace.detectedBoutLine(
                    verdict: "droppedShadow", durMin: durMin, avgBpm: row.avgHr ?? 0,
                    overlapSource: sourceLabel(hit)))
                continue
            }
            input.append(row)
        }
        // The plain path's own pass, so the kept list can never diverge from what the screen shows; the
        // callback records one dedup line per folded copy.
        let record: (WorkoutRow, WorkoutRow) -> Void = { winner, loser in
            lines.append(WorkoutsTrace.dedupLine(
                sportKey: traceSportKey(winner.sport),   // PRIVACY: catalogue key or "custom", never free text
                keptSource: sourceLabel(winner), droppedSource: sourceLabel(loser),
                keptRichness: richness(winner), droppedRichness: richness(loser)))
        }
        let kept = WorkoutFusion.fused(input, rules: fusionRules(separate: separatePairs()), onMerge: record)
        return (kept, lines)
    }

    // MARK: - Building / preserving rows

    /// Carry the captured fields the add/edit sheet does NOT expose (maxHr, strain, zonesJSON, notes,
    /// steps) over from the row being edited. A v1.67 live-tracked session has real captured
    /// strain/maxHr; rebuilding the row from the sheet's inputs alone would silently wipe them on an
    /// edit. No-op for a fresh add (`old == nil`). `distanceM` is NOW a sheet field (#1195), so it comes
    /// from the freshly built `row` (the sheet pre-fills it from the edited row, so an untouched field
    /// preserves the captured GPS distance and a cleared one clears it) rather than being force-carried
    /// from `old`. `steps` (#1058) has no sheet field at all, so it is carried like the others (#1444).
    static func preservingCaptured(_ row: WorkoutRow, from old: WorkoutRow?) -> WorkoutRow {
        guard let old else { return row }
        return WorkoutRow(startTs: row.startTs, endTs: row.endTs, sport: row.sport,
                          source: row.source, durationS: row.durationS,
                          energyKcal: row.energyKcal, avgHr: row.avgHr,
                          maxHr: old.maxHr, strain: old.strain, distanceM: row.distanceM,
                          zonesJSON: old.zonesJSON, notes: old.notes, steps: old.steps, kcalTyped: row.kcalTyped, avgHrTyped: row.avgHrTyped)
    }

    /// The span cap a manual workout may cover, shared by both builders and the sheet's binding.
    static let maxManualSpanSeconds = 24 * 60 * 60

    /// Shortest manual session worth keeping, matching the live-session floor in `AppModel.endWorkout`.
    ///
    /// The duration-shaped front door already enforced this by accident, since it counts whole minutes and
    /// rejects zero. The SPAN-shaped door did not, and that is the one the Add/Edit sheet uses, so a
    /// start and end thirty seconds apart made a row the live path would have discarded.
    ///
    /// Enforcing it here rather than at the sheet means the Save button disables itself and the sheet's
    /// existing validation note explains why, with no new UI and no new string.
    static let minManualSpanSeconds = 60

    /// The end a given duration implies. The sheet uses this when the user types a duration, so a typed
    /// duration and a picked end produce identical rows.
    static func endForDuration(start: Date, durationMin: Int) -> Date {
        Date(timeIntervalSince1970: start.timeIntervalSince1970 + TimeInterval(durationMin * 60))
    }

    /// Whole minutes in a span, for the duration field's DISPLAY.
    ///
    /// Rounds, so a stored 45m17s bout reads as "45". That rounding is display-only now: the sheet keeps
    /// the exact end as its state of record and saves that, where it previously round-tripped the span
    /// through this number and wrote the rounded end back. Editing a detected workout's sport therefore
    /// no longer shortens it by up to 30 seconds.
    static func spanDurationMin(start: Date, end: Date) -> Int {
        // .rounded() is half-away-from-zero, matching Kotlin's Math.round on the positive spans this
        // sees, so the two platforms show the same minute for the same stored row.
        Int(((end.timeIntervalSince1970 - start.timeIntervalSince1970) / 60).rounded())
    }

    /// Where the end lands when the START moves.
    ///
    /// Moving the start keeps the workout the same LENGTH rather than pinning the end, which is what a
    /// user correcting "this began an hour earlier than I said" means. Pinning the end instead would
    /// silently restretch the duration on every start correction.
    static func endAfterStartMove(oldStart: Date, oldEnd: Date, newStart: Date) -> Date {
        Date(timeIntervalSince1970: newStart.timeIntervalSince1970
             + (oldEnd.timeIntervalSince1970 - oldStart.timeIntervalSince1970))
    }

    /// Build a retroactive manual workout from an explicit SPAN (source "manual", persisted under the strap
    /// deviceId by the caller). Returns nil when the input can't make an honest row. strain/zones stay nil: with
    /// no captured HR window an APPROXIMATE strain is never fabricated.
    ///
    /// The row has always been stored as `startTs`/`endTs`, so this is the shape the storage already
    /// speaks (#2034): an end time makes no lossy round trip through whole minutes.
    ///
    /// A span must be positive, at most `maxManualSpanSeconds`, and must not end in the future. Twin of Android
    /// `WorkoutEditing.buildManualRowFromSpan`.
    static func buildManualRowFromSpan(start: Date, end: Date, sport: String,
                                       avgHr: Int?, energyKcal: Double?, distanceM: Double? = nil,
                                       kcalTyped: Bool? = nil, avgHrTyped: Bool? = nil,
                                       now: Date = Date()) -> WorkoutRow? {
        let trimmed = sport.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, start <= now else { return nil }
        let s = Int(start.timeIntervalSince1970)
        let e = Int(end.timeIntervalSince1970)
        guard s > 0, e > s else { return nil }
        let spanSeconds = e - s
        guard spanSeconds >= minManualSpanSeconds else { return nil }
        guard spanSeconds <= maxManualSpanSeconds else { return nil }
        guard e <= Int(now.timeIntervalSince1970) else { return nil }
        if let hr = avgHr, !(25...250).contains(hr) { return nil }
        if let k = energyKcal, k < 0 || k > 20_000 { return nil }
        // Distance 0-1000 km (#1195): rejects a negative or absurd manual entry. 1000 km comfortably
        // covers any single session (an Ironman bike is 180 km, an ultra 160 km).
        if let d = distanceM, d < 0 || d > 1_000_000 { return nil }
        return WorkoutRow(startTs: s, endTs: e, sport: trimmed, source: "manual",
                          durationS: Double(spanSeconds), energyKcal: energyKcal,
                          avgHr: avgHr, maxHr: nil, strain: nil, distanceM: distanceM,
                          zonesJSON: nil, notes: nil, steps: nil, kcalTyped: kcalTyped, avgHrTyped: avgHrTyped)
    }
}

// MARK: - Filter predicate (#64)
//
// The Workouts list filters beyond the time range: a SPORT filter (a specific displayed sport, or all)
// and a SOURCE filter (Whoop / Apple / Detected / Manual / Lifting / File, or all), plus a free-text
// SEARCH over the displayed sport name. All three are pure and compose with the time-range window the
// screen already computes, so the whole screen (hero, tiles, breakdown, zones, list) reads one filtered
// set. Kept alongside `WorkoutSource` so both platforms share one rule and the unit test pins it.

// MARK: - Merge (#64)
//
// Merge two or more overlapping / adjacent MANUAL or DETECTED sessions into one, keeping the richer
// captured signals. Imported history (whoop / apple / lifting / activityFile) is read-only and is NEVER
// merged — the eligibility gate below enforces it, and the persistence path (Repository.mergeWorkouts)
// only ever writes through the manual-row path. Pure + deterministic so both platforms and the unit test
// share one rule; the persistence sequence lives in the repository.
