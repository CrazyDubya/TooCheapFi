import Foundation

/// An issue and, where there is something the user can do about it, a recommendation
private struct Finding {
    let issue: NetworkIssue
    var recommendation: NetworkRecommendation?
}

/// Analyzes network status to identify issues and generate recommendations
public struct IssueAnalyzer {

    // MARK: - Analysis Result

    public struct AnalysisResult {
        public let issues: [NetworkIssue]
        public let recommendations: [NetworkRecommendation]
        public let qualityScore: Int
        public let overallQuality: ConnectionQuality

        public init(
            issues: [NetworkIssue],
            recommendations: [NetworkRecommendation],
            qualityScore: Int,
            overallQuality: ConnectionQuality
        ) {
            self.issues = issues
            self.recommendations = recommendations
            self.qualityScore = qualityScore
            self.overallQuality = overallQuality
        }
    }

    private let preferences: () -> Preferences

    /// - Parameter preferences: Supplies the thresholds; read on every analysis so changes take effect
    public init(preferences: @escaping () -> Preferences = { Preferences.shared }) {
        self.preferences = preferences
    }

    // MARK: - Main Analysis

    /// Analyzes the network status and returns issues, recommendations, and quality score
    public func analyze(_ status: NetworkStatus) -> AnalysisResult {
        let prefs = preferences()
        var findings = [connectivityFinding(status)].compactMap { $0 }

        if let wifi = status.wifiInfo {
            findings += [
                signalFinding(wifi, prefs),
                interferenceFinding(wifi, prefs),
                securityFinding(wifi),
                congestionFinding(wifi, status),
                fasterBandFinding(wifi, status),
                speedFinding(wifi, prefs)
            ].compactMap { $0 }
        }

        let score = qualityScore(status, prefs)
        return AnalysisResult(
            issues: findings.map { $0.issue }.sorted { $0.severity > $1.severity },
            recommendations: findings.compactMap { $0.recommendation }.sorted { $0.priority < $1.priority },
            qualityScore: score,
            overallQuality: .from(score: score)
        )
    }
}

// MARK: - Connectivity Analysis

private extension IssueAnalyzer {
    /// Reports only the lowest failing layer, since everything above it fails as a consequence
    func connectivityFinding(_ status: NetworkStatus) -> Finding? {
        if status.interfaceType == .none { return noInterfaceFinding() }
        if !status.gatewayReachable { return gatewayFinding(status) }
        if !status.internetReachable { return noInternetFinding() }
        if status.captivePortalDetected { return captivePortalFinding(status) }
        if !status.dnsWorking { return dnsFinding() }
        return nil
    }

    func connectivityFinding(title: String, description: String, fix: String, steps: [String]) -> Finding {
        Finding(
            issue: NetworkIssue(
                severity: .critical,
                title: title,
                description: description,
                category: .connectivity
            ),
            recommendation: NetworkRecommendation(priority: 1, title: fix, steps: steps, category: .connectivity)
        )
    }

    func noInterfaceFinding() -> Finding {
        connectivityFinding(
            title: "No Network Interface",
            description: "Your device is not connected to any network",
            fix: "Connect to a network",
            steps: [
                "Check if Wi-Fi is enabled in System Settings",
                "Select a Wi-Fi network to connect to",
                "Or connect an Ethernet cable"
            ]
        )
    }

    func gatewayFinding(_ status: NetworkStatus) -> Finding {
        connectivityFinding(
            title: "Router Unreachable",
            description: "Connected to network but cannot reach your router at \(status.gatewayIP ?? "unknown")",
            fix: "Check your router",
            steps: [
                "Verify router is powered on",
                "Check router lights indicate normal operation",
                "Restart router (unplug for 30 seconds)",
                "Check cable connections"
            ]
        )
    }

    func noInternetFinding() -> Finding {
        connectivityFinding(
            title: "No Internet Connection",
            description: "Router works but cannot reach the internet",
            fix: "Check internet connection",
            steps: [
                "Restart your modem (unplug for 30 seconds)",
                "Check if other devices have internet",
                "Contact your ISP to check for outages",
                "Verify your ISP account is active"
            ]
        )
    }

    func captivePortalFinding(_ status: NetworkStatus) -> Finding {
        var steps = [
            "Open a web browser",
            "Navigate to any website",
            "Complete the login/agreement page"
        ]
        if let portalURL = status.captivePortalURL {
            steps.append("Or go directly to: \(portalURL)")
        }
        return connectivityFinding(
            title: "Captive Portal Detected",
            description: "You need to log in to use this network",
            fix: "Complete network login",
            steps: steps
        )
    }

    func dnsFinding() -> Finding {
        connectivityFinding(
            title: "DNS Not Working",
            description: "Internet works but cannot resolve domain names",
            fix: "Fix DNS settings",
            steps: [
                "Try using Cloudflare DNS (1.1.1.1) or Google DNS (8.8.8.8)",
                "Open System Settings > Network > Advanced > DNS",
                "Add 1.1.1.1 as a DNS server",
                "Restart your computer"
            ]
        )
    }
}

// MARK: - Wi-Fi Analysis

private extension IssueAnalyzer {
    func signalFinding(_ wifi: WiFiInfo, _ prefs: Preferences) -> Finding? {
        if wifi.rssi < prefs.rssiWeak {
            return Finding(
                issue: NetworkIssue(
                    severity: .critical,
                    title: "Very Weak Signal",
                    description: "Signal strength is \(wifi.rssi) dBm - connection will be unreliable",
                    category: .wifi
                ),
                recommendation: NetworkRecommendation(
                    priority: 2,
                    title: "Improve signal strength",
                    steps: [
                        "Move closer to your router",
                        "Remove obstacles between you and the router",
                        "Consider a Wi-Fi extender or mesh system"
                    ],
                    category: .wifi
                )
            )
        }
        guard wifi.rssi < prefs.rssiFair else { return nil }
        return Finding(
            issue: NetworkIssue(
                severity: .warning,
                title: "Weak Signal",
                description: "Signal strength is \(wifi.rssi) dBm - may experience slowdowns",
                category: .wifi
            ),
            recommendation: NetworkRecommendation(
                priority: 3,
                title: "Consider improving signal",
                steps: ["Move closer to your router if possible", "Check for interference sources"],
                category: .wifi
            )
        )
    }

    func interferenceFinding(_ wifi: WiFiInfo, _ prefs: Preferences) -> Finding? {
        guard wifi.snr < prefs.snrPoor else { return nil }
        return Finding(issue: NetworkIssue(
            severity: .warning,
            title: "High Interference",
            description: "Signal-to-noise ratio is \(wifi.snr) dB - there may be interference",
            category: .wifi
        ))
    }

    func securityFinding(_ wifi: WiFiInfo) -> Finding? {
        guard wifi.security.contains("WEP") || wifi.security.contains("Open") else { return nil }
        return Finding(
            issue: NetworkIssue(
                severity: .warning,
                title: "Weak Security",
                description: "Your network uses \(wifi.security) which is not secure",
                category: .security
            ),
            recommendation: NetworkRecommendation(
                priority: 4,
                title: "Upgrade network security",
                steps: [
                    "Access your router settings",
                    "Change security to WPA2 or WPA3",
                    "Update the Wi-Fi password"
                ],
                category: .security
            )
        )
    }

    func congestionFinding(_ wifi: WiFiInfo, _ status: NetworkStatus) -> Finding? {
        guard let recommended = status.recommendedChannel, wifi.channel != recommended else { return nil }

        let current = status.channelAnalysis.first { $0.channel == wifi.channel }
        guard let count = current?.networksOnChannel, count > 5 else { return nil }

        return Finding(
            issue: NetworkIssue(
                severity: .warning,
                title: "Channel Congestion",
                description: "Channel \(wifi.channel) has \(count) competing networks",
                category: .channel
            ),
            recommendation: NetworkRecommendation(
                priority: 3,
                title: "Change Wi-Fi channel",
                steps: [
                    "Access your router settings (usually 192.168.1.1)",
                    "Find wireless/Wi-Fi settings",
                    "Change channel from \(wifi.channel) to \(recommended)",
                    "Save and restart router"
                ],
                category: .channel
            )
        )
    }

    func fasterBandFinding(_ wifi: WiFiInfo, _ status: NetworkStatus) -> Finding? {
        let has5GHz = status.neighboringNetworks.contains {
            $0.channelBand == ChannelAnalyzer.band5GHz && $0.ssid == wifi.ssid
        }
        guard wifi.channelBand == ChannelAnalyzer.band24GHz, has5GHz else { return nil }

        return Finding(
            issue: NetworkIssue(
                severity: .info,
                title: "5 GHz Available",
                description: "Your router supports 5 GHz which may be faster",
                category: .performance
            ),
            recommendation: NetworkRecommendation(
                priority: 5,
                title: "Try 5 GHz band",
                steps: [
                    "Your router has a 5 GHz network available",
                    "Connect to the 5 GHz version for potentially faster speeds",
                    "Note: 5 GHz has shorter range than 2.4 GHz"
                ],
                category: .performance
            )
        )
    }

    func speedFinding(_ wifi: WiFiInfo, _ prefs: Preferences) -> Finding? {
        guard wifi.transmitRate > 0, wifi.transmitRate < prefs.speedSlow else { return nil }
        return Finding(issue: NetworkIssue(
            severity: .warning,
            title: "Slow Connection Speed",
            description: "Current speed is \(Int(wifi.transmitRate)) Mbps - below typical performance",
            category: .performance
        ))
    }
}

// MARK: - Quality Score

private extension IssueAnalyzer {
    func qualityScore(_ status: NetworkStatus, _ prefs: Preferences) -> Int {
        // Critical failures have fixed scores
        if status.interfaceType == .none { return 0 }
        if !status.gatewayReachable { return 10 }
        if !status.internetReachable { return 20 }
        if status.captivePortalDetected { return 25 }
        if !status.dnsWorking { return 30 }

        var score = 100
        if !status.httpWorking { score -= 10 }
        if let latency = status.internetLatency { score -= latencyPenalty(latency, prefs) }
        if let wifi = status.wifiInfo {
            score -= signalPenalty(wifi.signalQuality)
            score -= snrPenalty(wifi.snr, prefs)
            score -= congestionPenalty(wifi.channel, analysis: status.channelAnalysis, prefs)
        }
        return max(0, min(100, score))
    }

    func latencyPenalty(_ latency: Double, _ prefs: Preferences) -> Int {
        if latency > prefs.latencyPoor { return 20 }
        if latency > prefs.latencyFair { return 10 }
        if latency > prefs.latencyGood { return 5 }
        return 0
    }

    func signalPenalty(_ quality: SignalQuality) -> Int {
        switch quality {
        case .excellent: return 0
        case .good: return 5
        case .fair: return 15
        case .weak: return 30
        case .veryWeak: return 50
        case .none: return 60
        }
    }

    func snrPenalty(_ snr: Int, _ prefs: Preferences) -> Int {
        if snr < prefs.snrPoor { return 20 }
        if snr < prefs.snrGood { return 10 }
        return 0
    }

    func congestionPenalty(_ channel: Int, analysis: [ChannelAnalysis], _ prefs: Preferences) -> Int {
        guard let count = analysis.first(where: { $0.channel == channel })?.networksOnChannel else { return 0 }
        if count > prefs.congestionMedium + 3 { return 15 }  // High congestion
        if count > prefs.congestionLow + 2 { return 10 }     // Medium congestion
        if count > 2 { return 5 }                            // Low congestion
        return 0
    }
}
