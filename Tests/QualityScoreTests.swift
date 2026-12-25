import XCTest
@testable import TooCheapFiCore

final class QualityScoreTests: XCTestCase {
    private var preferences = Preferences()

    private func analyze(_ status: NetworkStatus) -> IssueAnalyzer.AnalysisResult {
        let preferences = self.preferences
        return IssueAnalyzer { preferences }.analyze(status)
    }

    private func titles(_ status: NetworkStatus) -> [String] {
        analyze(status).issues.map { $0.title }
    }

    private func channelStatus(networks: Int, recommended: Int? = nil) -> NetworkStatus {
        NetworkStatus.onWiFi(.sample(channel: 6, band: "2.4 GHz")).with {
            $0.recommendedChannel = recommended
            $0.channelAnalysis = [ChannelAnalysis(
                channel: 6,
                band: "2.4 GHz",
                networksOnChannel: networks,
                networksOnAdjacentChannels: 0,
                strongestCompetitorRSSI: -60,
                congestionLevel: "",
                isRecommended: false
            )]
        }
    }

    // MARK: - Quality Levels

    func testQualityLevelBoundaries() {
        let expected: [(Int, ConnectionQuality)] = [
            (100, .excellent), (80, .excellent), (79, .good), (60, .good),
            (59, .fair), (40, .fair), (39, .poor), (1, .poor), (0, .none)
        ]
        for (score, quality) in expected {
            XCTAssertEqual(ConnectionQuality.from(score: score), quality, "Score \(score)")
        }
    }

    // MARK: - Connectivity

    func testPerfectConnection() {
        let result = analyze(.onWiFi(.sample()))
        XCTAssertEqual(result.qualityScore, 100)
        XCTAssertEqual(result.overallQuality, .excellent)
        XCTAssertTrue(result.issues.isEmpty)
        XCTAssertTrue(result.recommendations.isEmpty)
    }

    func testEachFailedLayer() {
        let cases: [(NetworkStatus, Int, String)] = [
            (.unknown, 0, "No Network Interface"),
            (NetworkStatus.online.with { $0.gatewayReachable = false }, 10, "Router Unreachable"),
            (NetworkStatus.online.with { $0.internetReachable = false }, 20, "No Internet Connection"),
            (NetworkStatus.online.with { $0.captivePortalDetected = true }, 25, "Captive Portal Detected"),
            (NetworkStatus.online.with { $0.dnsWorking = false }, 30, "DNS Not Working")
        ]
        for (status, score, title) in cases {
            let result = analyze(status)
            XCTAssertEqual(result.qualityScore, score, title)
            XCTAssertEqual(result.issues.map { $0.title }, [title])
            XCTAssertEqual(result.recommendations.count, 1, title)
        }
    }

    func testHTTPFailurePenalty() {
        XCTAssertEqual(analyze(NetworkStatus.online.with { $0.httpWorking = false }).qualityScore, 90)
    }

    func testCaptivePortalURLIsInTheSteps() {
        let result = analyze(NetworkStatus.online.with {
            $0.captivePortalDetected = true
            $0.captivePortalURL = "http://login.example"
        })
        XCTAssertEqual(result.recommendations.first?.steps.last, "Or go directly to: http://login.example")
    }

    // MARK: - Penalties

    func testLatencyPenalties() {
        for (latency, score) in [(30.0, 100), (31, 95), (50, 95), (51, 90), (100, 90), (101, 80)] {
            let status = NetworkStatus.online.with { $0.internetLatency = latency }
            XCTAssertEqual(analyze(status).qualityScore, score, "\(latency) ms")
        }
    }

    func testSignalPenalties() {
        for (rssi, score) in [(-50, 100), (-60, 95), (-70, 85), (-80, 70), (-81, 50)] {
            // Fixed SNR of 40, so that only the signal changes
            let status = NetworkStatus.onWiFi(.sample(rssi: rssi, noise: rssi - 40))
            XCTAssertEqual(analyze(status).qualityScore, score, "\(rssi) dBm")
        }
    }

    func testSNRPenalties() {
        for (snr, score) in [(25, 100), (24, 90), (15, 90), (14, 80)] {
            let status = NetworkStatus.onWiFi(.sample(rssi: -45, noise: -45 - snr))
            XCTAssertEqual(analyze(status).qualityScore, score, "\(snr) dB")
        }
    }

    func testCongestionPenalties() {
        for (networks, score) in [(2, 100), (3, 95), (5, 95), (6, 90), (10, 90), (11, 85)] {
            XCTAssertEqual(analyze(channelStatus(networks: networks)).qualityScore, score, "\(networks) networks")
        }
    }

    func testThresholdsComeFromPreferences() {
        preferences.latencyGood = 200
        preferences.latencyFair = 200
        preferences.latencyPoor = 200
        preferences.speedSlow = 400
        let status = NetworkStatus.onWiFi(.sample(rate: 300)).with { $0.internetLatency = 150 }
        XCTAssertEqual(analyze(status).qualityScore, 100)
        XCTAssertEqual(titles(status), ["Slow Connection Speed"])
    }

    // MARK: - Wi-Fi Issues

    func testSignalIssues() {
        XCTAssertEqual(titles(.onWiFi(.sample(rssi: -70, noise: -110))), [])
        XCTAssertEqual(titles(.onWiFi(.sample(rssi: -71, noise: -110))), ["Weak Signal"])
        XCTAssertEqual(titles(.onWiFi(.sample(rssi: -81, noise: -120))), ["Very Weak Signal"])
    }

    func testInterferenceIssue() {
        XCTAssertEqual(titles(.onWiFi(.sample(rssi: -45, noise: -55))), ["High Interference"])
    }

    func testSecurityIssue() {
        for security in ["WEP (Insecure)", "Open (No Security)"] {
            XCTAssertEqual(titles(.onWiFi(.sample(security: security))), ["Weak Security"])
        }
    }

    func testCongestionIssue_OnlyWhenThereIsABetterChannel() {
        XCTAssertEqual(titles(channelStatus(networks: 6, recommended: 11)), ["Channel Congestion"])
        XCTAssertEqual(titles(channelStatus(networks: 5, recommended: 11)), [])
        XCTAssertEqual(titles(channelStatus(networks: 6)), [])
    }

    func testFasterBandIssue() {
        let neighbor = NeighboringNetwork(
            ssid: "Home", bssid: "", rssi: -60, channel: 36, channelBand: "5 GHz", security: ""
        )
        let on24GHz = NetworkStatus.onWiFi(.sample(channel: 6, band: "2.4 GHz"))
        XCTAssertEqual(titles(on24GHz.with { $0.neighboringNetworks = [neighbor] }), ["5 GHz Available"])
        XCTAssertEqual(titles(on24GHz), [])
    }

    func testIssuesAndRecommendationsAreSorted() {
        let result = analyze(.onWiFi(.sample(rssi: -85, noise: -90, security: "WEP (Insecure)")))
        XCTAssertEqual(result.issues.first?.severity, .critical)
        XCTAssertEqual(result.recommendations.map { $0.priority }, [2, 4])
    }
}
