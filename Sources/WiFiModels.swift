import Foundation

// MARK: - Signal Quality

public enum SignalQuality: String {
    case excellent = "Excellent"
    case good = "Good"
    case fair = "Fair"
    case weak = "Weak"
    case veryWeak = "Very Weak"
    case none = "No Signal"

    /// Classifies an RSSI value, using the default thresholds unless others are supplied
    public static func from(rssi: Int, thresholds: Preferences = Preferences()) -> SignalQuality {
        if rssi > 0 { return .none }
        if rssi >= thresholds.rssiExcellent { return .excellent }
        if rssi >= thresholds.rssiGood { return .good }
        if rssi >= thresholds.rssiFair { return .fair }
        if rssi >= thresholds.rssiWeak { return .weak }
        return .veryWeak
    }

    public static func from(snr: Int) -> SignalQuality {
        switch snr {
        case 40...: return .excellent
        case 25..<40: return .good
        case 15..<25: return .fair
        case 10..<15: return .weak
        default: return .veryWeak
        }
    }
}

// MARK: - Wi-Fi Info

public struct WiFiInfo {
    public var ssid: String?
    public var bssid: String?
    public var rssi: Int                    // Signal strength in dBm
    public var noise: Int                   // Noise floor in dBm
    public var snr: Int { rssi - noise }    // Signal-to-noise ratio
    public var channel: Int
    public var channelBand: String          // "2.4 GHz", "5 GHz", "6 GHz"
    public var channelWidth: Int            // 20, 40, 80, 160 MHz
    public var transmitRate: Double         // Mbps
    public var phyMode: String              // "802.11n", "802.11ac", etc.
    public var security: String             // "WPA2", "WPA3", etc.
    public var signalQuality: SignalQuality

    public init(
        ssid: String?,
        bssid: String?,
        rssi: Int,
        noise: Int,
        channel: Int,
        channelBand: String,
        channelWidth: Int,
        transmitRate: Double,
        phyMode: String,
        security: String,
        signalQuality: SignalQuality
    ) {
        self.ssid = ssid
        self.bssid = bssid
        self.rssi = rssi
        self.noise = noise
        self.channel = channel
        self.channelBand = channelBand
        self.channelWidth = channelWidth
        self.transmitRate = transmitRate
        self.phyMode = phyMode
        self.security = security
        self.signalQuality = signalQuality
    }

    public static var unknown: WiFiInfo {
        WiFiInfo(
            ssid: nil,
            bssid: nil,
            rssi: -100,
            noise: -100,
            channel: 0,
            channelBand: "Unknown",
            channelWidth: 0,
            transmitRate: 0,
            phyMode: "Unknown",
            security: "Unknown",
            signalQuality: .none
        )
    }
}

// MARK: - Neighboring Network

public struct NeighboringNetwork {
    public var ssid: String
    public var bssid: String
    public var rssi: Int
    public var channel: Int
    public var channelBand: String
    public var security: String

    public init(
        ssid: String,
        bssid: String,
        rssi: Int,
        channel: Int,
        channelBand: String,
        security: String
    ) {
        self.ssid = ssid
        self.bssid = bssid
        self.rssi = rssi
        self.channel = channel
        self.channelBand = channelBand
        self.security = security
    }
}

// MARK: - Channel Analysis

public struct ChannelAnalysis {
    public var channel: Int
    public var band: String
    public var networksOnChannel: Int
    public var networksOnAdjacentChannels: Int
    public var strongestCompetitorRSSI: Int
    public var congestionLevel: String      // "Low", "Medium", "High"
    public var isRecommended: Bool

    public init(
        channel: Int,
        band: String,
        networksOnChannel: Int,
        networksOnAdjacentChannels: Int,
        strongestCompetitorRSSI: Int,
        congestionLevel: String,
        isRecommended: Bool
    ) {
        self.channel = channel
        self.band = band
        self.networksOnChannel = networksOnChannel
        self.networksOnAdjacentChannels = networksOnAdjacentChannels
        self.strongestCompetitorRSSI = strongestCompetitorRSSI
        self.congestionLevel = congestionLevel
        self.isRecommended = isRecommended
    }
}
