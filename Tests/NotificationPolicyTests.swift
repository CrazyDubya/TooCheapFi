import XCTest
@testable import TooCheapFiCore

final class NotificationPolicyTests: XCTestCase {
    private let clock = MockTimeProvider()
    private lazy var policy = NotificationPolicy(timeProvider: clock)
    private var preferences = Preferences()
    private var lastStatus: NetworkStatus?

    private let offline = NetworkStatus.online.with { $0.internetReachable = false }

    override func setUp() {
        super.setUp()
        preferences.outageThresholdSeconds = 10
    }

    /// Feeds in the result of a check made some seconds after the previous one
    private func check(_ status: NetworkStatus, after seconds: TimeInterval = 5) -> [NotificationEvent] {
        clock.advance(by: seconds)
        defer { lastStatus = status }
        return policy.events(from: lastStatus, to: status, preferences: preferences)
    }

    // MARK: - Outages

    func testOutage_NotifiedOnceAfterThreshold() {
        XCTAssertEqual(check(.online), [])
        XCTAssertEqual(check(offline), [])
        XCTAssertEqual(check(offline), [])
        XCTAssertEqual(check(offline), [.outage(reason: "Router works but no internet. ISP may be down.")])
        XCTAssertEqual(check(offline), [])
        XCTAssertEqual(check(.online), [.restored(downtime: 20)])
        XCTAssertEqual(check(.online), [])
    }

    func testOutage_ShortBlipIsSilent() {
        XCTAssertEqual(check(offline), [])
        XCTAssertEqual(check(.online), [])
        XCTAssertEqual(check(offline, after: 60), [], "A new outage should start its own countdown")
    }

    func testOutage_ZeroThresholdNotifiesImmediately() {
        preferences.outageThresholdSeconds = 0
        XCTAssertEqual(check(offline).count, 1)
    }

    func testNotifyOnOutageOff_StillReportsRecovery() {
        preferences.outageThresholdSeconds = 0
        preferences.notifyOnOutage = false
        XCTAssertEqual(check(offline), [])
        XCTAssertEqual(check(.online), [.restored(downtime: 5)])
    }

    func testNotifyOnRestoreOff() {
        preferences.outageThresholdSeconds = 0
        preferences.notifyOnRestore = false
        XCTAssertEqual(check(offline).count, 1)
        XCTAssertEqual(check(.online), [])
    }

    // MARK: - Captive Portal

    func testCaptivePortal_NotifiedOnceAndIsNotAnOutage() {
        preferences.outageThresholdSeconds = 0
        let portal = NetworkStatus.online.with {
            $0.httpWorking = false
            $0.captivePortalDetected = true
            $0.captivePortalURL = "http://login.example"
        }
        XCTAssertEqual(check(portal), [.captivePortal(url: "http://login.example")])
        XCTAssertEqual(check(portal), [])
        XCTAssertEqual(check(.online), [])
    }

    // MARK: - Signal Drop

    private let strong = NetworkStatus.onWiFi(.sample(rssi: -50))
    private let weak = NetworkStatus.onWiFi(.sample(rssi: -78))

    func testSignalDrop_OffByDefault() {
        _ = check(strong)
        XCTAssertEqual(check(weak), [])
    }

    func testSignalDrop_HasCooldown() {
        preferences.notifyOnSignalDrop = true
        XCTAssertEqual(check(strong), [])
        XCTAssertEqual(check(weak), [.signalDrop(from: -50, to: -78)])
        XCTAssertEqual(check(strong), [])
        XCTAssertEqual(check(weak), [], "Only 10 seconds have passed")
        XCTAssertEqual(check(strong), [])
        XCTAssertEqual(check(weak, after: 30), [.signalDrop(from: -50, to: -78)])
    }
}
