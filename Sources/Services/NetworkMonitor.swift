import Foundation
import Network
import Observation

@Observable
@MainActor
final class NetworkMonitor {
    static let shared = NetworkMonitor()

    private(set) var isConnected: Bool = true
    var forceOfflineMode: Bool {
        didSet {
            UserDefaults.standard.set(forceOfflineMode, forKey: Self.forceOfflineKey)
            if !forceOfflineMode && isConnected {
                onReconnect?()
            }
        }
    }

    var isOffline: Bool {
        forceOfflineMode || !isConnected
    }

    var onReconnect: (() -> Void)?

    private static let forceOfflineKey = "koma_force_offline_mode"
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.koma.network.monitor")

    private init() {
        self.forceOfflineMode = UserDefaults.standard.bool(forKey: Self.forceOfflineKey)
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasOffline = !self.isConnected
                self.isConnected = connected
                if wasOffline && connected && !self.forceOfflineMode {
                    self.onReconnect?()
                }
            }
        }
        monitor.start(queue: queue)
    }
}
