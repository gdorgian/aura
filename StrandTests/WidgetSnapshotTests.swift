import XCTest
@testable import NOOP_Staging

final class WidgetSnapshotTests: XCTestCase {
    func testAltStoreProvisionedGroupWinsOverBuildTimeIdentifier() {
        let configured = "group.com.noopapp.noop.staging"
        let remapped = configured + ".TEAM123456"

        XCTAssertEqual(
            WidgetSnapshot.resolveSuiteName(infoDictionary: [
                "AppGroupIdentifier": configured,
                "ALTAppGroups": [remapped]
            ]),
            remapped
        )
    }

    func testXcodeBuildFallsBackToConfiguredGroup() {
        XCTAssertEqual(
            WidgetSnapshot.resolveSuiteName(infoDictionary: [
                "AppGroupIdentifier": "group.example.noop"
            ]),
            "group.example.noop"
        )
    }

    func testUnrelatedAltStoreGroupsDoNotOverrideConfiguredGroup() {
        XCTAssertEqual(
            WidgetSnapshot.resolveSuiteName(infoDictionary: [
                "AppGroupIdentifier": "group.example.noop",
                "ALTAppGroups": [
                    "group.example.first",
                    "group.example.second"
                ]
            ]),
            "group.example.noop"
        )
    }

    func testSingleProvisionedGroupIsUsableWithoutConfiguredIdentifier() {
        XCTAssertEqual(
            WidgetSnapshot.resolveSuiteName(infoDictionary: [
                "ALTAppGroups": ["group.example.noop.TEAM123456"]
            ]),
            "group.example.noop.TEAM123456"
        )
    }

    func testSideStoreProfileWorksWithoutAltAppGroupsMetadata() throws {
        let groups = ["group.example.noop.TEAM123456"]
        let plist: [String: Any] = ["Entitlements": ["com.apple.security.application-groups": groups]]
        var cms = Data([0x30, 0x82, 0x00, 0x00])
        cms.append(try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0))
        cms.append(Data([0x00, 0xFF]))
        let extracted = WidgetSnapshot.applicationGroups(inProfile: cms)
        XCTAssertEqual(extracted, groups)
        XCTAssertEqual(WidgetSnapshot.resolveSuiteName(
            infoDictionary: ["AppGroupIdentifier": "group.example.noop"], provisionedGroups: extracted
        ), groups[0])
    }

    func testProfileWinsOverStaleAltStoreMetadata() {
        XCTAssertEqual(WidgetSnapshot.resolveSuiteName(
            infoDictionary: ["AppGroupIdentifier": "group.example.noop",
                             "ALTAppGroups": ["group.example.noop.OLDTEAM"]],
            provisionedGroups: ["group.example.noop.NEWTEAM"]
        ), "group.example.noop.NEWTEAM")
    }

    func testHostAndWidgetSelectSameGroupWithDifferentProfileOrdering() {
        let shared = "group.example.noop.TEAM123456"
        let info: [String: Any] = ["AppGroupIdentifier": "group.example.noop"]
        XCTAssertEqual(WidgetSnapshot.resolveSuiteName(infoDictionary: info,
            provisionedGroups: ["group.other.service", shared]), shared)
        XCTAssertEqual(WidgetSnapshot.resolveSuiteName(infoDictionary: info,
            provisionedGroups: [shared]), shared)
    }

    func testProfilePrefersExactGroupOverPrefixMatches() {
        XCTAssertEqual(WidgetSnapshot.resolveSuiteName(
            infoDictionary: ["AppGroupIdentifier": "group.example.noop"],
            provisionedGroups: ["group.example.noop.TEAM", "group.example.noop"]
        ), "group.example.noop")
    }

    func testAmbiguousProfileDoesNotTrustStaleSignerMetadata() {
        XCTAssertEqual(WidgetSnapshot.resolveSuiteName(
            infoDictionary: ["AppGroupIdentifier": "group.example.noop",
                             "ALTAppGroups": ["group.example.noop.OLDTEAM"]],
            provisionedGroups: ["group.example.noop.TEAM1", "group.example.noop.TEAM2"]
        ), "group.example.noop")
    }

    func testGrantedProbeKeepsNamedPickWhenItIsGranted() {
        XCTAssertEqual(WidgetSnapshot.resolveSuiteName(
            infoDictionary: ["AppGroupIdentifier": "group.example.noop"],
            provisionedGroups: ["group.example.noop.TEAM"],
            isGranted: { _ in true }
        ), "group.example.noop.TEAM")
    }

    func testGrantedProbeRescuesAmbiguousProfile() {
        // The name-based pick gives up on two remappings and falls back to the configured name;
        // the signature only grants one of them, so that one is the shared container.
        XCTAssertEqual(WidgetSnapshot.resolveSuiteName(
            infoDictionary: ["AppGroupIdentifier": "group.example.noop"],
            provisionedGroups: ["group.example.noop.TEAM1", "group.example.noop.TEAM2"],
            isGranted: { $0 == "group.example.noop.TEAM2" }
        ), "group.example.noop.TEAM2")
    }

    func testGrantedProbeFallsBackToSignerMetadataWhenProfileIsWrong() {
        XCTAssertEqual(WidgetSnapshot.resolveSuiteName(
            infoDictionary: ["AppGroupIdentifier": "group.example.noop",
                             "ALTAppGroups": ["group.example.noop.TEAM"]],
            provisionedGroups: ["group.unrelated.one", "group.unrelated.two"],
            isGranted: { $0 == "group.example.noop.TEAM" }
        ), "group.example.noop.TEAM")
    }

    func testGrantedProbeAppAndWidgetAgreeWhenSeveralAreGranted() {
        let info: [String: Any] = ["AppGroupIdentifier": "group.example.noop"]
        let granted: Set = ["group.example.noop.B", "group.example.noop.A"]
        let app = WidgetSnapshot.resolveSuiteName(infoDictionary: info,
            provisionedGroups: ["group.example.noop.B", "group.example.noop.A"], isGranted: granted.contains)
        let widget = WidgetSnapshot.resolveSuiteName(infoDictionary: info,
            provisionedGroups: ["group.example.noop.A", "group.example.noop.B"], isGranted: granted.contains)
        XCTAssertEqual(app, widget)
    }

    func testGrantedProbeKeepsNamedPickWhenNothingIsGranted() {
        XCTAssertEqual(WidgetSnapshot.resolveSuiteName(
            infoDictionary: ["AppGroupIdentifier": "group.example.noop"],
            provisionedGroups: nil,
            isGranted: { _ in false }
        ), "group.example.noop")
    }

    func testStorageStatusReportsEachCase() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WidgetSnapshotTests.status"))
        defaults.removePersistentDomain(forName: "WidgetSnapshotTests.status")
        XCTAssertEqual(WidgetSnapshot.storageStatus(defaults: defaults, granted: false), .notShared)
        XCTAssertEqual(WidgetSnapshot.storageStatus(defaults: defaults, granted: true), .noWidgetRead)

        let now = Date(timeIntervalSince1970: 1_000_000)
        WidgetSnapshot.noteWidgetRead(defaults, now: now, isWidget: false)
        XCTAssertEqual(WidgetSnapshot.storageStatus(defaults: defaults, granted: true), .noWidgetRead)
        WidgetSnapshot.noteWidgetRead(defaults, now: now, isWidget: true)
        XCTAssertEqual(WidgetSnapshot.storageStatus(defaults: defaults, granted: true), .connected(lastRead: now))
        WidgetSnapshot.noteWidgetRead(defaults, now: now.addingTimeInterval(30), isWidget: true)
        XCTAssertEqual(WidgetSnapshot.storageStatus(defaults: defaults, granted: true), .connected(lastRead: now))
        defaults.removePersistentDomain(forName: "WidgetSnapshotTests.status")
    }

    func testMissingOrMalformedProfilePreservesMetadataFallback() {
        XCTAssertNil(WidgetSnapshot.applicationGroups(inProfile: nil))
        XCTAssertNil(WidgetSnapshot.applicationGroups(inProfile: Data("not a profile".utf8)))
        XCTAssertNil(WidgetSnapshot.applicationGroups(inProfile: Data("<?xml broken </plist>".utf8)))
    }

    func testRuntimeUnavailableSnapshotContainsNoDemoValues() {
        let snapshot = WidgetSnapshot.unavailable

        XCTAssertNil(snapshot.recovery)
        XCTAssertNil(snapshot.bpm)
        XCTAssertNil(snapshot.batteryPct)
        XCTAssertFalse(snapshot.bonded)
    }

    func testLegacyRecoveryIsMaskedWithoutErasingOtherWidgetMeasurements() throws {
        // This is the old on-disk shape: `recovery` held morning Recovery while the widget called it
        // Charge. Upgrading must not display the number, but must preserve the independent fields.
        let legacy = """
        {"recovery":72,"bpm":58,"batteryPct":84,"bonded":true,"updated":0,
         "effort":38,"rest":81,"hrv":64,"restingHr":52}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(WidgetSnapshot.self, from: legacy)
        let display = decoded.verifiedForDisplay()

        XCTAssertNil(display.recovery)
        XCTAssertEqual(display.bpm, 58)
        XCTAssertEqual(display.batteryPct, 84)
        XCTAssertEqual(display.effort, 38)
        XCTAssertEqual(display.rest, 81)
        XCTAssertEqual(display.hrv, 64)
        XCTAssertEqual(display.restingHr, 52)
        XCTAssertTrue(display.bonded)
    }

    func testOnlyIntradayLedgerSourceMayDisplayCharge() {
        var snapshot = renderedSnapshot()
        XCTAssertNil(snapshot.verifiedForDisplay().recovery)

        snapshot.chargeSource = "morning-recovery"
        XCTAssertNil(snapshot.verifiedForDisplay().recovery)

        snapshot.chargeSource = WidgetSnapshot.morningRecoverySource
        XCTAssertEqual(snapshot.verifiedForDisplay().recovery, 72)

        snapshot.chargeSource = WidgetSnapshot.intradayChargeSource
        XCTAssertEqual(snapshot.verifiedForDisplay().recovery, 72)
    }

    private func renderedSnapshot(updated: Date = Date(timeIntervalSince1970: 1_700_000_000)) -> WidgetSnapshot {
        WidgetSnapshot(recovery: 72, bpm: 58, batteryPct: 84, bonded: true, updated: updated,
                       effort: 38, rest: 81, hrv: 64, restingHr: 52,
                       effortDisplay: "38", effortWhoop: false)
    }

    // MARK: Which kinds reload

    /// Every stored property is either a rendered field (`WidgetSnapshot.Field`) or one of the two that every publish
    /// moves. A new property that is neither fails here: put it in `Field`, compare it in `changedFields`, and add it
    /// to `fieldsReadByKind` for every listed kind whose view reads it. Read from `Mirror`, not from an encode, which
    /// leaves out nil optionals.
    func testEverySnapshotPropertyIsARenderedFieldOrAPublishStamp() {
        let labels = Set(Mirror(reflecting: renderedSnapshot()).children.compactMap(\.label))
        let stamps: Set<String> = ["updated", "hrSeries"]
        XCTAssertEqual(labels, Set(WidgetSnapshot.Field.allCases.map(\.rawValue)).union(stamps))
    }

    /// `changedFields` compares every field, each on its own.
    func testEachFieldChangeIsSeenAlone() {
        let base = renderedSnapshot()
        for field in WidgetSnapshot.Field.allCases {
            var next = base
            switch field {
            case .recovery: next.recovery = 73
            case .chargeSource: next.chargeSource = WidgetSnapshot.morningRecoverySource
            case .bpm: next.bpm = 59
            case .batteryPct: next.batteryPct = 83
            case .bonded: next.bonded = false
            case .effort: next.effort = 39
            case .rest: next.rest = 82
            case .hrv: next.hrv = 65
            case .restingHr: next.restingHr = 53
            case .restingHrWeek: next.restingHrWeek = [52, nil, 51, 50, 52, 53, 52]
            case .energy: next.energy = NoopWidgetEnergySnapshot(totalBurnedSoFar: 1_200, profileConfirmed: true)
            case .effortDisplay: next.effortDisplay = "39"
            case .effortWhoop: next.effortWhoop = true
            case .stressSeries: next.stressSeries = [StressPoint(ts: 1_700_000_000, level: 1.2)]
            case .stressDay: next.stressDay = 19_675
            }
            XCTAssertEqual(WidgetSnapshot.changedFields(from: base, to: next), [field], field.rawValue)
        }
    }

    /// The listed kinds are kinds that read the snapshot.
    func testListedKindsReadTheSnapshot() {
        XCTAssertTrue(Set(WidgetSnapshot.fieldsReadByKind.keys).isSubset(of: Set(WidgetSnapshot.kinds)))
    }

    /// A stress-only change reloads every kind that shows the publish time, and leaves Rings and Energy alone.
    func testAStressOnlyChangeSkipsTheKindsThatDoNotReadIt() {
        let previous = renderedSnapshot()
        var next = previous
        next.updated = previous.updated.addingTimeInterval(180)
        next.stressSeries = [StressPoint(ts: 1_700_000_000, level: 1.4)]
        next.stressDay = 19_675
        let rings = NoopWidgetFamilyRegistry.family(.rings).configurationKind
        let energy = NoopWidgetFamilyRegistry.family(.energy).configurationKind
        XCTAssertEqual(Set(WidgetSnapshot.kindsToReload(from: previous, to: next)),
                       Set(WidgetSnapshot.kinds).subtracting([rings, energy]))
    }

    func testKindsToReload() {
        let previous = renderedSnapshot()
        let rings = NoopWidgetFamilyRegistry.family(.rings).configurationKind
        let energy = NoopWidgetFamilyRegistry.family(.energy).configurationKind
        // First publish: every kind.
        XCTAssertEqual(WidgetSnapshot.kindsToReload(from: nil, to: previous), WidgetSnapshot.kinds)
        // Only the time moved: none.
        var next = previous
        next.updated = previous.updated.addingTimeInterval(900)
        XCTAssertEqual(WidgetSnapshot.kindsToReload(from: previous, to: next), [])
        // A Rest change reaches Rings, not Energy.
        next.rest = 82
        XCTAssertTrue(WidgetSnapshot.kindsToReload(from: previous, to: next).contains(rings))
        XCTAssertFalse(WidgetSnapshot.kindsToReload(from: previous, to: next).contains(energy))
        // An Energy change reaches Energy, not Rings.
        next = previous
        next.energy = NoopWidgetEnergySnapshot(totalBurnedSoFar: 1_200, profileConfirmed: true)
        XCTAssertTrue(WidgetSnapshot.kindsToReload(from: previous, to: next).contains(energy))
        XCTAssertFalse(WidgetSnapshot.kindsToReload(from: previous, to: next).contains(rings))
        // The source that gates Recovery reaches Rings.
        next = previous
        next.chargeSource = WidgetSnapshot.morningRecoverySource
        XCTAssertTrue(WidgetSnapshot.kindsToReload(from: previous, to: next).contains(rings))
    }

    func testRenderedContentFirstPublishAlwaysChanges() {
        XCTAssertTrue(WidgetSnapshot.renderedContentChanged(from: nil, to: renderedSnapshot()))
    }

    func testRenderedContentIgnoresTimestampOnlyChange() {
        let previous = renderedSnapshot()
        let next = renderedSnapshot(updated: previous.updated.addingTimeInterval(900))

        XCTAssertFalse(WidgetSnapshot.renderedContentChanged(from: previous, to: next))
    }

    func testRenderedContentDetectsLiveFieldChange() {
        let previous = renderedSnapshot()
        var next = previous
        next.bpm = 59

        XCTAssertTrue(WidgetSnapshot.renderedContentChanged(from: previous, to: next))
    }

    func testRenderedContentDetectsScoreFieldChange() {
        let previous = renderedSnapshot()
        var next = previous
        next.rest = 82

        XCTAssertTrue(WidgetSnapshot.renderedContentChanged(from: previous, to: next))
    }

    func testLiveUpdateReusesSnapshotWithinSameLocalDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let previous = renderedSnapshot(updated: Date(timeIntervalSince1970: 1_700_000_000))
        let oneHourLater = previous.updated.addingTimeInterval(3_600)

        XCTAssertFalse(WidgetSnapshot.liveUpdateRequiresFullBuild(
            previous: previous, now: oneHourLater, calendar: calendar))
    }

    func testLiveUpdateRequiresFullBuildAfterLocalDayRollover() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let previous = renderedSnapshot(updated: Date(timeIntervalSince1970: 1_700_000_000))
        let nextDay = previous.updated.addingTimeInterval(86_400)

        XCTAssertTrue(WidgetSnapshot.liveUpdateRequiresFullBuild(
            previous: previous, now: nextDay, calendar: calendar))
        XCTAssertTrue(WidgetSnapshot.liveUpdateRequiresFullBuild(
            previous: nil, now: nextDay, calendar: calendar))
    }

    /// A re-signer that grants a group under its own name, listed nowhere but the signature (4 Nov 2026).
    func testSignedGroupWinsWhenNothingElseIsGranted() {
        let info: [String: Any] = ["AppGroupIdentifier": "group.com.noopapp.noop.staging"]
        let granted: Set<String> = ["group.com.kravasign.ABC123.noop"]
        XCTAssertEqual(WidgetSnapshot.resolveSuiteName(infoDictionary: info, provisionedGroups: nil,
                                                       signedGroups: ["group.com.kravasign.ABC123.noop"],
                                                       isGranted: { granted.contains($0) }),
                       "group.com.kravasign.ABC123.noop")
        // The configured name, when the signature grants it, still comes first.
        let both: Set<String> = ["group.com.noopapp.noop.staging", "group.other"]
        XCTAssertEqual(WidgetSnapshot.resolveSuiteName(infoDictionary: info, provisionedGroups: nil,
                                                       signedGroups: ["group.other", "group.com.noopapp.noop.staging"],
                                                       isGranted: { both.contains($0) }),
                       "group.com.noopapp.noop.staging")
    }
}
