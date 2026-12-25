import Foundation
import Network

// Publishes current network reachability so synchronization can defer offline work.

@MainActor
final class NetworkMonitor: ObservableObject {
    @Published var isOnline: Bool = true

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "resonance.network-monitor")

    /// Capture builds and tests set `isOnline` themselves.
    init(followsSystem: Bool = true) {
        guard followsSystem else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.isOnline = path.status == .satisfied
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}
