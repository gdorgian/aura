import XCTest
@testable import WhoopStore

final class HealthBodySamplesTests: XCTestCase {
    private let device = "apple-health"
    private let day = "2026-10-01"

    private func weighIn(_ value: Double, _ id: UUID = UUID()) -> HealthBodySample {
        HealthBodySample(id: id, key: "weight", day: day, value: value)
    }
    private func holding(_ kg: Double) async throws -> WhoopStore {
        let store = try await WhoopStore.inMemory()
        try await store.upsertAppleDaily([AppleDaily(day: day, steps: 9000, activeKcal: nil, basalKcal: nil, vo2max: nil,
                                                     avgHr: nil, maxHr: nil, walkingHr: nil, weightKg: kg)], deviceId: device)
        try await store.upsertMetricSeries([MetricPoint(day: day, key: "weight", value: kg)], deviceId: device)
        return store
    }
    private func weight(_ store: WhoopStore) async throws -> (point: Double?, row: AppleDaily?) {
        let p = try await store.metricSeries(deviceId: device, key: "weight", from: day, to: day)
        let r = try await store.appleDaily(deviceId: device, from: day, to: day)
        return (p.first?.value, r.first)
    }

    func testAWeighInDeletedInHealthGoes() async throws {
        let store = try await holding(80.4), sample = weighIn(80.4)
        try await store.noteHealthBodySamples(came: [sample], went: [], fromStart: true, deviceId: device)
        let taken = try await store.noteHealthBodySamples(came: [], went: [sample.id], fromStart: false, deviceId: device)
        let now = try await weight(store)
        XCTAssertEqual(taken, 1)
        XCTAssertNil(now.point); XCTAssertNil(now.row?.weightKg)
        XCTAssertEqual(now.row?.steps, 9000)
    }

    func testADeletionAuraCannotPlaceChangesNothing() async throws {
        let store = try await holding(80.4)
        // An id never noted, and then a noted one whose value is not the one stored.
        let other = weighIn(79)
        try await store.noteHealthBodySamples(came: [other], went: [], fromStart: true, deviceId: device)
        let taken = try await store.noteHealthBodySamples(came: [], went: [UUID(), other.id], fromStart: false, deviceId: device)
        let now = try await weight(store)
        XCTAssertEqual(taken, 0)
        XCTAssertEqual(now.point, 80.4); XCTAssertEqual(now.row?.weightKg, 80.4)
    }

    func testAnotherWeighInOfTheDayKeepsIt() async throws {
        let store = try await holding(80.4), sample = weighIn(80.4)
        try await store.noteHealthBodySamples(came: [sample, weighIn(80.9)], went: [], fromStart: true, deviceId: device)
        // An app that saves its weigh-in anew deletes the old one in the same step.
        let taken = try await store.noteHealthBodySamples(came: [weighIn(80.4)], went: [sample.id], fromStart: false,
                                                          deviceId: device)
        let now = try await weight(store)
        XCTAssertEqual(taken, 0)
        XCTAssertEqual(now.point, 80.4)
    }

    func testReadingHealthFromTheStartTakesNothingBack() async throws {
        let store = try await holding(80.4), sample = weighIn(80.4)
        try await store.noteHealthBodySamples(came: [sample], went: [], fromStart: true, deviceId: device)
        // Health shows nothing any more: deleted, or no longer allowed. That is not known, so the weight stays.
        try await store.noteHealthBodySamples(came: [], went: [], fromStart: true, deviceId: device)
        let taken = try await store.noteHealthBodySamples(came: [], went: [sample.id], fromStart: false, deviceId: device)
        let now = try await weight(store)
        XCTAssertEqual(taken, 0)
        XCTAssertEqual(now.point, 80.4)
    }

    func testAWeightTypedInAuraStays() async throws {
        let store = try await holding(80.4), sample = weighIn(80.4)
        let typed = BodyMeasurementRow(id: "typed", deviceId: "my-whoop", ts: 1_790_000_000, kind: .weight, value: 80.4)
        try await store.upsertBodyMeasurements([typed])
        try await store.noteHealthBodySamples(came: [sample], went: [], fromStart: true, deviceId: device)
        try await store.noteHealthBodySamples(came: [], went: [sample.id], fromStart: false, deviceId: device)
        let rows = try await store.bodyMeasurements(deviceId: "my-whoop")
        XCTAssertEqual(rows.map(\.id), ["typed"])
    }
}
