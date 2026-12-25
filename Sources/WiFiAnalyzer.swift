import Foundation
import CoreWLAN

/// Handles Wi-Fi diagnostics and channel analysis
public struct WiFiAnalyzer {

    public init() {}

    // MARK: - Wi-Fi Info

    /// Gets detailed information about the current Wi-Fi connection
    public func getWiFiInfo() -> WiFiInfo? {
        guard let interface = CWWiFiClient.shared().interface() else {
            return nil
        }

        let rssi = interface.rssiValue()
        let noise = interface.noiseMeasurement()
        let signalQuality = SignalQuality.from(rssi: rssi, thresholds: Preferences.shared)

        var channelBand = "Unknown"
        var channelNum = 0
        var channelWidth = 0

        if let channel = interface.wlanChannel() {
            channelNum = channel.channelNumber
            channelBand = bandString(from: channel.channelBand)
            channelWidth = widthValue(from: channel.channelWidth)
        }

        let phyMode = phyModeString(from: interface.activePHYMode())
        let security = securityString(from: interface.security())

        return WiFiInfo(
            ssid: interface.ssid(),
            bssid: interface.bssid(),
            rssi: rssi,
            noise: noise,
            channel: channelNum,
            channelBand: channelBand,
            channelWidth: channelWidth,
            transmitRate: interface.transmitRate(),
            phyMode: phyMode,
            security: security,
            signalQuality: signalQuality
        )
    }

    // MARK: - Channel Analysis

    public struct ChannelAnalysisResult {
        public let neighbors: [NeighboringNetwork]
        public let analysis2GHz: [ChannelAnalysis]
        public let recommended2GHz: Int?
        public let analysis5GHz: [ChannelAnalysis]
        public let recommended5GHz: Int?

        public init(
            neighbors: [NeighboringNetwork],
            analysis2GHz: [ChannelAnalysis],
            recommended2GHz: Int?,
            analysis5GHz: [ChannelAnalysis],
            recommended5GHz: Int?
        ) {
            self.neighbors = neighbors
            self.analysis2GHz = analysis2GHz
            self.recommended2GHz = recommended2GHz
            self.analysis5GHz = analysis5GHz
            self.recommended5GHz = recommended5GHz
        }
    }

    /// Scans for neighboring networks and analyzes channel congestion
    public func analyzeChannels() -> ChannelAnalysisResult {
        let interface = CWWiFiClient.shared().interface()
        let neighbors = interface.map(scanNeighbors) ?? []
        guard !neighbors.isEmpty else {
            return ChannelAnalysisResult(
                neighbors: [],
                analysis2GHz: [],
                recommended2GHz: nil,
                analysis5GHz: [],
                recommended5GHz: nil
            )
        }

        let current = interface?.wlanChannel()
        let result2GHz = ChannelAnalyzer.analyze24GHz(
            neighbors: neighbors,
            currentChannel: current?.channelBand == .band2GHz ? current?.channelNumber : nil
        )
        let result5GHz = ChannelAnalyzer.analyze5GHz(
            neighbors: neighbors,
            currentChannel: current?.channelBand == .band5GHz ? current?.channelNumber : nil
        )

        return ChannelAnalysisResult(
            neighbors: neighbors,
            analysis2GHz: result2GHz.channels,
            recommended2GHz: result2GHz.recommended,
            analysis5GHz: result5GHz.channels,
            recommended5GHz: result5GHz.recommended
        )
    }
}

// MARK: - CoreWLAN Conversions

extension WiFiAnalyzer {
    private func scanNeighbors(interface: CWInterface) -> [NeighboringNetwork] {
        do {
            let networks = try interface.scanForNetworks(withSSID: nil)
            return networks.map { network in
                var band = "Unknown"
                var channelNum = 0

                if let channel = network.wlanChannel {
                    channelNum = channel.channelNumber
                    band = bandString(from: channel.channelBand)
                }

                return NeighboringNetwork(
                    ssid: network.ssid ?? "(Hidden)",
                    bssid: network.bssid ?? "",
                    rssi: network.rssiValue,
                    channel: channelNum,
                    channelBand: band,
                    security: "Unknown"
                )
            }
        } catch {
            logWarning("WiFi network scan failed: \(error.localizedDescription)")
            return []
        }
    }

    // MARK: - String Conversions

    func bandString(from band: CWChannelBand) -> String {
        switch band {
        case .band2GHz: return "2.4 GHz"
        case .band5GHz: return "5 GHz"
        case .band6GHz: return "6 GHz"
        case .bandUnknown: return "Unknown"
        @unknown default: return "Unknown"
        }
    }

    func widthValue(from width: CWChannelWidth) -> Int {
        switch width {
        case .width20MHz: return 20
        case .width40MHz: return 40
        case .width80MHz: return 80
        case .width160MHz: return 160
        case .widthUnknown: return 0
        @unknown default: return 0
        }
    }

    func phyModeString(from mode: CWPHYMode) -> String {
        switch mode {
        case .mode11a: return "802.11a"
        case .mode11b: return "802.11b"
        case .mode11g: return "802.11g"
        case .mode11n: return "802.11n (Wi-Fi 4)"
        case .mode11ac: return "802.11ac (Wi-Fi 5)"
        case .mode11ax: return "802.11ax (Wi-Fi 6)"
        #if compiler(>=6.2)  // Not in the SDKs of earlier Xcode versions
        case .mode11be: return "802.11be (Wi-Fi 7)"
        #endif
        case .modeNone: return "None"
        @unknown default: return "Unknown"
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    func securityString(from security: CWSecurity) -> String {
        switch security {
        case .none: return "Open (No Security)"
        case .WEP: return "WEP (Insecure)"
        case .wpaPersonal: return "WPA Personal"
        case .wpaPersonalMixed: return "WPA/WPA2 Personal"
        case .wpaEnterprise: return "WPA Enterprise"
        case .wpaEnterpriseMixed: return "WPA/WPA2 Enterprise"
        case .wpa2Personal: return "WPA2 Personal"
        case .wpa2Enterprise: return "WPA2 Enterprise"
        case .wpa3Personal: return "WPA3 Personal"
        case .wpa3Enterprise: return "WPA3 Enterprise"
        case .wpa3Transition: return "WPA3 Transition"
        case .dynamicWEP: return "Dynamic WEP"
        case .personal: return "Personal"
        case .enterprise: return "Enterprise"
        case .OWE: return "OWE (Encrypted)"
        case .oweTransition: return "Open or OWE"
        case .unknown: return "Unknown"
        @unknown default: return "Unknown"
        }
    }
}
