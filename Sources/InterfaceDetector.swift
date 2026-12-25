import CoreWLAN
import Foundation

/// Finds the active network interface
struct InterfaceDetector {
    struct Result {
        var type: InterfaceType = .none
        var name: String?
        var localIP: String?
        var hasIPv6 = false
    }

    func detect() -> Result {
        var result = Result()

        // Check Wi-Fi using CoreWLAN
        if let wifi = CWWiFiClient.shared().interface(), wifi.ssid() != nil {
            result.type = .wifi
            result.name = wifi.interfaceName
        }

        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let first = addresses else { return Result() }
        defer { freeifaddrs(addresses) }

        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            add(entry.pointee, to: &result)
        }
        return result
    }

    private func add(_ interface: ifaddrs, to result: inout Result) {
        let name = String(cString: interface.ifa_name)
        let isActive = Int32(interface.ifa_flags) & (IFF_UP | IFF_RUNNING) == (IFF_UP | IFF_RUNNING)
        guard name != "lo0", isActive, let address = interface.ifa_addr else { return }

        switch Int32(address.pointee.sa_family) {
        case AF_INET:
            // 169.254.x.x is self-assigned, which means the interface has no real connection
            guard let ip = numericHost(address), !ip.hasPrefix("169.254.") else { return }
            if result.localIP == nil {
                result.localIP = ip
            }
            if result.type == .none {
                result.type = InterfaceDetector.classify(name)
                result.name = name
            }
        case AF_INET6:
            result.hasIPv6 = true
        default:
            break
        }
    }

    private func numericHost(_ address: UnsafeMutablePointer<sockaddr>) -> String? {
        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let status = getnameinfo(
            address,
            socklen_t(address.pointee.sa_len),
            &hostname,
            socklen_t(hostname.count),
            nil,
            0,
            NI_NUMERICHOST
        )
        return status == 0 ? String(cString: hostname) : nil
    }

    /// Guesses the interface type from its BSD name. Wi-Fi is detected separately, as it is also named "en".
    static func classify(_ name: String) -> InterfaceType {
        if name.hasPrefix("en") { return .ethernet }
        if name.hasPrefix("utun") || name.hasPrefix("ipsec") { return .vpn }
        if name.hasPrefix("pdp_ip") { return .cellular }
        return .other
    }
}
