import Foundation

/// The network operations that `ConnectivityChecker` depends on.
/// Tests supply their own implementation to simulate network conditions.
public protocol NetworkRequestProvider {
    /// Returns the default gateway IP address, if there is one
    func defaultGateway() -> String?

    /// Pings a host. Latency is in milliseconds.
    func ping(host: String, timeout: TimeInterval) -> (reachable: Bool, latency: Double?)

    /// Attempts a TCP connection
    func tcpConnect(host: String, port: Int, timeout: TimeInterval) -> Bool

    /// Resolves a domain name. Latency is in milliseconds.
    func resolveDNS(domain: String, timeout: TimeInterval) -> (resolved: Bool, latency: Double?)

    /// Performs an HTTP GET request
    func httpGet(url: String, timeout: TimeInterval) -> NetworkUtilities.HTTPResult
}

/// Default implementation using system network utilities
public struct SystemNetworkProvider: NetworkRequestProvider {
    public init() {}

    public func defaultGateway() -> String? {
        NetworkUtilities.getDefaultGateway()
    }

    public func ping(host: String, timeout: TimeInterval) -> (reachable: Bool, latency: Double?) {
        NetworkUtilities.ping(host, timeout: timeout)
    }

    public func tcpConnect(host: String, port: Int, timeout: TimeInterval) -> Bool {
        NetworkUtilities.tcpConnect(host: host, port: port, timeout: timeout)
    }

    public func resolveDNS(domain: String, timeout: TimeInterval) -> (resolved: Bool, latency: Double?) {
        NetworkUtilities.resolveDNS(domain, timeout: timeout)
    }

    public func httpGet(url: String, timeout: TimeInterval) -> NetworkUtilities.HTTPResult {
        NetworkUtilities.httpGet(url, timeout: timeout)
    }
}
