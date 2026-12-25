#if os(iOS)
import SwiftUI
import UIKit
import StrandAnalytics
import WhoopStore

@MainActor
@Observable
final class NoopInstrumentLiveStore {
    private(set) var data = NoopInstrumentData.empty
    private(set) var isLoading = false
    private(set) var state: NoopInstrumentLoadState = .waiting

    @ObservationIgnored private var loadedRefreshSequence: Int?
    @ObservationIgnored private var loadedDeviceId: String?
    private var loadingDeviceId: String?
    @ObservationIgnored private var requestId = UUID()

    func data(for deviceId: String) -> NoopInstrumentData { loadingDeviceId == deviceId ? data : .empty }
    func state(for deviceId: String) -> NoopInstrumentLoadState { loadingDeviceId == deviceId ? state : .waiting }

    func load(from repo: Repository, force: Bool = false) async {
        let deviceId = repo.deviceId
        if loadingDeviceId != deviceId {
            requestId = UUID()
            data = .empty
            loadingDeviceId = deviceId
            isLoading = false
        }
        guard repo.loaded else { state = .waiting; return }
        let sequence = repo.refreshSeq
        guard force || loadedDeviceId != deviceId || loadedRefreshSequence != sequence else { return }
        let request = UUID()
        requestId = request
        if loadingDeviceId != deviceId { data = .empty }
        loadingDeviceId = deviceId
        isLoading = true
        state = .loading
        let storeAvailable = await repo.storeHandle() != nil
        guard requestId == request, repo.deviceId == deviceId else { return }
        guard storeAvailable else { state = .unavailable; isLoading = false; return }
        let loaded = await NoopInstrumentData.load(from: repo)
        // A superseded request must not publish another device's history or end its loading state.
        guard requestId == request else { return }
        defer { isLoading = false }
        guard !Task.isCancelled, repo.deviceId == deviceId, repo.refreshSeq == sequence else { return }
        if loaded.hadReadFailure {
            if loaded.historyCount > 0 { data = loaded }
            state = data.historyCount > 0 ? .partial : .unavailable
            return
        }
        data = loaded
        state = loaded.historyCount > 0 ? .ready : .empty
        loadedDeviceId = deviceId
        loadedRefreshSequence = sequence
    }
}
#endif
