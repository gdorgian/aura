import XCTest
import Observation
@testable import NOOP_Staging

/// The bell is a recent local history for events that actually fired. These checks pin the persistence
/// semantics independently of operating-system notification permission or delivery.
@MainActor
final class UpdateInboxAlertTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UpdateStore.shared.clearAll()
    }

    override func tearDown() {
        UpdateStore.shared.clearAll()
        super.tearDown()
    }

    func testSameAlertKeyRefreshesOneRowAndRearmsUnread() throws {
        let store = UpdateStore.shared
        let first = Date(timeIntervalSinceReferenceDate: 900_000_000)
        let expiry = first.addingTimeInterval(24 * 60 * 60)

        store.postOrRefreshAlert(
            key: "battery-low:2028-07-10", title: "Low battery", message: "20% remaining",
            deepLink: NavRouter.Destination.devices.rawValue, expiresAt: expiry, now: first
        )
        let id = try XCTUnwrap(store.items.first?.id)
        store.markRead(id)

        let refreshed = first.addingTimeInterval(60)
        store.postOrRefreshAlert(
            key: "battery-low:2028-07-10", title: "Low battery", message: "15% remaining",
            deepLink: NavRouter.Destination.devices.rawValue,
            expiresAt: refreshed.addingTimeInterval(24 * 60 * 60), now: refreshed
        )

        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.id, id)
        XCTAssertEqual(store.items.first?.message, "15% remaining")
        XCTAssertEqual(store.items.first?.deepLink, NavRouter.Destination.devices.rawValue)
        XCTAssertFalse(store.items.first?.read ?? true)
    }

    func testExpiredAlertsArePrunedButOrdinaryUpdatesRemain() {
        let store = UpdateStore.shared
        let now = Date(timeIntervalSinceReferenceDate: 900_000_000)
        store.post(UpdateItem(kind: .whatsNew, title: "Release", message: "Still here", date: now))
        store.postOrRefreshAlert(
            key: "inactivity:2028-07-10", title: "Time to move", message: "A short walk helps.",
            expiresAt: now.addingTimeInterval(60), now: now
        )

        store.pruneExpired(now: now.addingTimeInterval(60))

        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.kind, .whatsNew)
    }

    func testDistinctDayScopedKeysRemainDistinctAlerts() {
        let store = UpdateStore.shared
        let now = Date(timeIntervalSinceReferenceDate: 900_000_000)
        for day in ["2028-07-10", "2028-07-11"] {
            store.postOrRefreshAlert(
                key: "smart-alarm:\(day)", title: "Smart alarm", message: "Good morning.",
                expiresAt: now.addingTimeInterval(24 * 60 * 60), now: now
            )
        }
        XCTAssertEqual(store.items.count, 2)
        XCTAssertTrue(store.items.allSatisfy { $0.kind == .strapAlert && $0.deepLink == nil })
    }

    func testFindingLeavesTodayReadAndStaysUntilKept() throws {
        let store = UpdateStore.shared
        let now = Date(timeIntervalSinceReferenceDate: 900_000_000)
        store.postOrRefreshAlert(
            key: "illness:2028-07-10", title: "Early warning", message: "Take it easy.",
            expiresAt: now.addingTimeInterval(60), keptUntil: now.addingTimeInterval(600), now: now
        )

        store.pruneExpired(now: now.addingTimeInterval(120))
        let kept = try XCTUnwrap(store.items.first)
        XCTAssertTrue(kept.read, "an expired finding leaves Today")

        store.pruneExpired(now: now.addingTimeInterval(600))
        XCTAssertTrue(store.items.isEmpty, "gone once its keep ends")
    }

    /// Each `items` assignment redraws Today and saves to the standard defaults, so an alert must change `items`,
    /// and a repeat that changes nothing must leave it alone.
    func testOneAlertPublishesOnce() {
        let store = UpdateStore.shared
        let now = Date(timeIntervalSinceReferenceDate: 900_000_000)

        let added = changesItems(store) {
            store.postOrRefreshAlert(
                key: "battery-low:2028-07-10", title: "Low battery", message: "20% remaining",
                expiresAt: now.addingTimeInterval(60), now: now
            )
        }
        XCTAssertTrue(added, "a new alert")

        let later = now.addingTimeInterval(30)
        let refreshed = changesItems(store) {
            store.postOrRefreshAlert(
                key: "battery-low:2028-07-10", title: "Low battery", message: "15% remaining",
                expiresAt: later.addingTimeInterval(60), now: later
            )
        }
        XCTAssertTrue(refreshed, "a refresh of the same alert")

        let repeated = changesItems(store) {
            store.postOrRefreshAlert(
                key: "battery-low:2028-07-10", title: "Low battery", message: "15% remaining",
                expiresAt: later.addingTimeInterval(60), now: later
            )
        }
        XCTAssertFalse(repeated, "an identical repeat changes nothing")
    }

    /// Whether `body` writes `items`. Observation tells a tracker about the first write only, so this cannot count them.
    private func changesItems(_ store: UpdateStore, _ body: () -> Void) -> Bool {
        let flag = ChangeFlag()
        withObservationTracking { _ = store.items } onChange: { flag.raised = true }
        body()
        return flag.raised
    }

    func testQuietFindingIsFiledRead() {
        let store = UpdateStore.shared
        let now = Date(timeIntervalSinceReferenceDate: 900_000_000)
        store.postOrRefreshAlert(
            key: "best:2028-07-10", title: "Highest HRV", message: "80 ms.",
            expiresAt: now.addingTimeInterval(60), keptUntil: now.addingTimeInterval(600), read: true, now: now
        )
        XCTAssertEqual(store.unreadCount, 0)
    }
}

/// Set from an Observation `onChange`, which runs inside the write, on the writer's thread.
private final class ChangeFlag: @unchecked Sendable {
    var raised = false
}
