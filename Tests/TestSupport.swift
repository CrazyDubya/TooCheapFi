import Foundation
@testable import TooCheapFiCore

final class MockTimeProvider: TimeProvider {
    var now = Date(timeIntervalSince1970: 1_700_000_000)

    func advance(by interval: TimeInterval) {
        now = now.addingTimeInterval(interval)
    }
}

/// Simulates a network. Everything is unreachable until configured otherwise.
final class MockNetworkProvider: NetworkRequestProvider {
    var gateway: String?
    /// Latency of each host that answers pings
    var pingLatency: [String: Double] = [:]
    /// "host:port" of each open port
    var openPorts: Set<String> = []
    /// Resolution time of each domain that resolves
    var dnsLatency: [String: Double] = [:]
    var httpResult = NetworkUtilities.HTTPResult(success: false, statusCode: nil, body: nil, redirectURL: nil)
    private(set) var requestedURLs: [String] = []

    func defaultGateway() -> String? { gateway }

    func ping(host: String, timeout: TimeInterval) -> (reachable: Bool, latency: Double?) {
        (pingLatency[host] != nil, pingLatency[host])
    }

    func tcpConnect(host: String, port: Int, timeout: TimeInterval) -> Bool {
        openPorts.contains("\(host):\(port)")
    }

    func resolveDNS(domain: String, timeout: TimeInterval) -> (resolved: Bool, latency: Double?) {
        (dnsLatency[domain] != nil, dnsLatency[domain])
    }

    func httpGet(url: String, timeout: TimeInterval) -> NetworkUtilities.HTTPResult {
        requestedURLs.append(url)
        return httpResult
    }
}

extension NetworkStatus {
    /// Ethernet with every layer working
    static var online: NetworkStatus {
        var status = NetworkStatus.unknown
        status.interfaceType = .ethernet
        status.gatewayReachable = true
        status.internetReachable = true
        status.dnsWorking = true
        status.httpWorking = true
        return status
    }

    static func onWiFi(_ wifi: WiFiInfo) -> NetworkStatus {
        var status = NetworkStatus.online
        status.interfaceType = .wifi
        status.wifiInfo = wifi
        return status
    }

    /// Returns a copy with changes applied
    func with(_ change: (inout NetworkStatus) -> Void) -> NetworkStatus {
        var copy = self
        change(&copy)
        return copy
    }
}

extension WiFiInfo {
    /// A connection with nothing wrong with it, unless parameters say otherwise
    static func sample(
        rssi: Int = -45,
        noise: Int = -90,
        channel: Int = 36,
        band: String = "5 GHz",
        rate: Double = 300,
        security: String = "WPA2 Personal"
    ) -> WiFiInfo {
        WiFiInfo(
            ssid: "Home",
            bssid: nil,
            rssi: rssi,
            noise: noise,
            channel: channel,
            channelBand: band,
            channelWidth: 80,
            transmitRate: rate,
            phyMode: "802.11ac (Wi-Fi 5)",
            security: security,
            signalQuality: .from(rssi: rssi)
        )
    }
}
