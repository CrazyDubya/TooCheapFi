import XCTest
@testable import TooCheapFiCore

final class ConnectivityCheckerTests: XCTestCase {
    private let network = MockNetworkProvider()

    private var checker: ConnectivityChecker {
        ConnectivityChecker(
            provider: network,
            ispTestTargets: ["1.1.1.1", "8.8.8.8"],
            dnsTestDomains: ["a.example", "b.example"],
            pingTimeout: 1
        )
    }

    // MARK: - Gateway

    func testGateway_NoneConfigured() {
        let result = checker.checkGateway()
        XCTAssertFalse(result.reachable)
        XCTAssertNil(result.gatewayIP)
    }

    func testGateway_AnswersPing() {
        network.gateway = "192.168.1.1"
        network.pingLatency = ["192.168.1.1": 3]

        let result = checker.checkGateway()
        XCTAssertTrue(result.reachable)
        XCTAssertEqual(result.gatewayIP, "192.168.1.1")
        XCTAssertEqual(result.latency, 3)
    }

    func testGateway_FallsBackToEachTCPPort() {
        network.gateway = "192.168.1.1"
        for port in [80, 443, 53] {
            network.openPorts = ["192.168.1.1:\(port)"]
            let result = checker.checkGateway()
            XCTAssertTrue(result.reachable, "Port \(port) should be tried")
            XCTAssertNil(result.latency)
        }
    }

    func testGateway_UnreachableStillReportsIP() {
        network.gateway = "192.168.1.1"
        let result = checker.checkGateway()
        XCTAssertFalse(result.reachable)
        XCTAssertEqual(result.gatewayIP, "192.168.1.1")
    }

    // MARK: - Internet

    func testInternet_StopsAtFirstReachableTarget() {
        network.pingLatency = ["1.1.1.1": 12, "8.8.8.8": 5]
        let result = checker.checkInternet()
        XCTAssertTrue(result.reachable)
        XCTAssertEqual(result.latency, 12)
        XCTAssertEqual(result.testedTargets, ["1.1.1.1"])
    }

    func testInternet_TriesNextTarget() {
        network.pingLatency = ["8.8.8.8": 5]
        let result = checker.checkInternet()
        XCTAssertTrue(result.reachable)
        XCTAssertEqual(result.testedTargets, ["1.1.1.1", "8.8.8.8"])
    }

    func testInternet_FallsBackToTCP() {
        network.openPorts = ["8.8.8.8:53"]
        let result = checker.checkInternet()
        XCTAssertTrue(result.reachable)
        XCTAssertNil(result.latency)
    }

    func testInternet_Unreachable() {
        let result = checker.checkInternet()
        XCTAssertFalse(result.reachable)
        XCTAssertEqual(result.testedTargets, ["1.1.1.1", "8.8.8.8"])
    }

    // MARK: - DNS

    func testDNS_TriesNextDomain() {
        network.dnsLatency = ["b.example": 7]
        let result = checker.checkDNS()
        XCTAssertTrue(result.working)
        XCTAssertEqual(result.latency, 7)
        XCTAssertEqual(result.testedDomains, ["a.example", "b.example"])
    }

    func testDNS_Failure() {
        XCTAssertFalse(checker.checkDNS().working)
    }

    // MARK: - HTTP

    private func checkHTTP(
        code: Int,
        body: String? = nil,
        redirect: String? = nil
    ) -> ConnectivityChecker.HTTPResult {
        network.httpResult = .init(success: true, statusCode: code, body: body, redirectURL: redirect)
        return checker.checkHTTP()
    }

    func testHTTP_ExpectedResponse() {
        let result = checkHTTP(code: 200, body: AppConstants.captivePortalExpectedResponse)
        XCTAssertTrue(result.httpWorking)
        XCTAssertFalse(result.captivePortalDetected)
        XCTAssertEqual(network.requestedURLs, [AppConstants.captivePortalURL])
    }

    func testHTTP_LoginPageIsCaptivePortal() {
        let result = checkHTTP(code: 200, body: "<title>Please log in</title>")
        XCTAssertFalse(result.httpWorking)
        XCTAssertTrue(result.captivePortalDetected)
        XCTAssertEqual(result.captivePortalURL, AppConstants.captivePortalURL)
    }

    func testHTTP_RedirectIsCaptivePortal() {
        for code in [301, 302, 303, 307, 308] {
            let result = checkHTTP(code: code, redirect: "http://login.example")
            XCTAssertTrue(result.captivePortalDetected)
            XCTAssertEqual(result.captivePortalURL, "http://login.example")
        }
    }

    func testHTTP_ServerErrorIsNotCaptivePortal() {
        let result = checkHTTP(code: 500)
        XCTAssertFalse(result.httpWorking)
        XCTAssertFalse(result.captivePortalDetected)
    }

    func testHTTP_RequestFailure() {
        let result = checker.checkHTTP()
        XCTAssertFalse(result.httpWorking)
        XCTAssertFalse(result.captivePortalDetected)
    }
}
