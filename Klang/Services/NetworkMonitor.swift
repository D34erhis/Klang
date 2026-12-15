import Foundation
import Network
import Observation

/// Beobachtet die Netzwerkverbindung (für Offline-Hinweise und Mobilfunk-Regeln).
@MainActor
@Observable
final class NetworkMonitor {
    private(set) var isOnline = true
    private(set) var isExpensive = false
    /// Datensparmodus aktiv (iOS-Einstellung „Datensparmodus“ für WLAN oder Mobilfunk).
    private(set) var isConstrained = false

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "de.klang.network-monitor")

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let expensive = path.isExpensive
            let constrained = path.isConstrained
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.isOnline != online { self.isOnline = online }
                if self.isExpensive != expensive { self.isExpensive = expensive }
                if self.isConstrained != constrained { self.isConstrained = constrained }
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}
