import Network
import Observation
import SerafinCore

/// Watches the device's network: whether it's connected at all, through what, and whether the connection costs money
/// by the byte.
@Observable @MainActor final class NetworkWatcher {
    /// What the device is connected through. It changes when the device joins or leaves a network, such as Wi-Fi at
    /// home, which may bring a server back within reach.
    struct Connection: Equatable {
        /// Whether the device can send anything at all.
        var isOnline: Bool
        /// The kinds of network it can send on, such as Wi-Fi and cellular.
        var interfaces: Set<NWInterface.InterfaceType>
        /// Tells one network from another of the same kind, such as home Wi-Fi from a friend's: the routers it goes
        /// through. Empty until known.
        var fingerprint = ""

        /// Whether a server's home addresses come before its remote ones: on Wi-Fi or a wired network, and whenever
        /// the network isn't known to be cellular alone. A home network can't be reached over cellular.
        var prefersLocalAddresses: Bool {
            interfaces.contains(.wifi) || interfaces.contains(.wiredEthernet) || !interfaces.contains(.cellular)
        }
    }

    /// The watcher the app shares, started when first used.
    static let shared = NetworkWatcher()

    /// What the device is connected through. Until the first answer from the system, it reads as online through
    /// nothing in particular, so nothing reports the device offline before knowing.
    private(set) var connection = Connection(isOnline: true, interfaces: [])

    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let interfaces = Set(path.availableInterfaces.map(\.type))
            let fingerprint =
                interfaces.map { "\($0)" }.sorted().joined(separator: "+") + "|"
                + path.gateways.map { "\($0)" }.sorted().joined(separator: ",")
            let connection = Connection(
                isOnline: path.status == .satisfied, interfaces: interfaces, fingerprint: fingerprint)
            NetworkConditions.shared.update(
                isOnline: path.status == .satisfied, isExpensive: path.isExpensive, isConstrained: path.isConstrained)
            MainActor.assumeIsolated {
                if self?.connection != connection {
                    self?.connection = connection
                }
            }
        }
        // Updates are rare, so they arrive on the main queue, where screens read them.
        monitor.start(queue: .main)
    }

    /// Whether the current connection costs money by the byte, as cellular and personal hotspots do.
    var isExpensive: Bool {
        monitor.currentPath.isExpensive
    }

    /// Whether the user has asked the current connection to save data, with Low Data Mode.
    var isConstrained: Bool {
        monitor.currentPath.isConstrained
    }
}
