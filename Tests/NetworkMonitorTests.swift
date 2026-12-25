import CoreWLAN
import XCTest
@testable import TooCheapFiCore

final class NetworkMonitorTests: XCTestCase {

    // MARK: - Pause

    func testPauseCountsDown() {
        let clock = MockTimeProvider()
        let monitor = NetworkMonitor(timeProvider: clock)
        XCTAssertFalse(monitor.isPaused)
        XCTAssertNil(monitor.remainingPauseTime)

        monitor.pauseMonitoring(minutes: 5)
        XCTAssertTrue(monitor.isPaused)
        XCTAssertEqual(monitor.remainingPauseTime, 300)

        clock.advance(by: 60)
        XCTAssertEqual(monitor.remainingPauseTime, 240)

        clock.advance(by: 240)
        XCTAssertNil(monitor.remainingPauseTime)
    }

    // MARK: - Interface Names

    func testInterfaceClassification() {
        XCTAssertEqual(InterfaceDetector.classify("en5"), .ethernet)
        XCTAssertEqual(InterfaceDetector.classify("utun3"), .vpn)
        XCTAssertEqual(InterfaceDetector.classify("ipsec0"), .vpn)
        XCTAssertEqual(InterfaceDetector.classify("pdp_ip0"), .cellular)
        XCTAssertEqual(InterfaceDetector.classify("bridge0"), .other)
    }

    // MARK: - CoreWLAN Values

    func testCoreWLANDescriptions() {
        let analyzer = WiFiAnalyzer()
        XCTAssertEqual(analyzer.bandString(from: .band2GHz), ChannelAnalyzer.band24GHz)
        XCTAssertEqual(analyzer.bandString(from: .band5GHz), ChannelAnalyzer.band5GHz)
        XCTAssertEqual(analyzer.widthValue(from: .width80MHz), 80)
        XCTAssertEqual(analyzer.phyModeString(from: .mode11ax), "802.11ax (Wi-Fi 6)")
        XCTAssertEqual(analyzer.phyModeString(from: .modeNone), "None")
        // IssueAnalyzer recognizes insecure networks by these words
        XCTAssertTrue(analyzer.securityString(from: .none).contains("Open"))
        XCTAssertTrue(analyzer.securityString(from: .WEP).contains("WEP"))
        XCTAssertFalse(analyzer.securityString(from: .OWE).contains("Open"))
    }
}
