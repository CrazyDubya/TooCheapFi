import XCTest
@testable import TooCheapFiCore

/// Runs against a real SQLite database in a temporary directory
final class HistoryStoreTests: XCTestCase {
    private var directory = FileManager.default.temporaryDirectory
    private var preferences = Preferences()

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        preferences = Preferences()
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
        try super.tearDownWithError()
    }

    private func makeStore() -> HistoryStore {
        HistoryStore(
            path: directory.appendingPathComponent("history.db").path,
            preferences: { self.preferences },
            hooks: EventHookManager()
        )
    }

    private var gatewayDown: NetworkStatus {
        NetworkStatus.online.with {
            $0.gatewayReachable = false
            $0.issues = [NetworkIssue(
                severity: .critical,
                title: "Router",
                description: "Cannot reach \"router\" at 192.168.1.1 – check the power",
                category: .connectivity
            )]
        }
    }

    // MARK: - Error Layer

    func testErrorLayer_ReportsLowestFailingLayer() {
        var status = NetworkStatus.unknown
        status.captivePortalDetected = true
        XCTAssertEqual(HistoryStore.errorLayer(for: status), "interface")
        status.interfaceType = .wifi
        XCTAssertEqual(HistoryStore.errorLayer(for: status), "gateway")
        status.gatewayReachable = true
        XCTAssertEqual(HistoryStore.errorLayer(for: status), "internet")
        status.internetReachable = true
        XCTAssertEqual(HistoryStore.errorLayer(for: status), "captive_portal")
        status.captivePortalDetected = false
        XCTAssertEqual(HistoryStore.errorLayer(for: status), "dns")
        status.dnsWorking = true
        XCTAssertEqual(HistoryStore.errorLayer(for: status), "http")
        status.httpWorking = true
        XCTAssertNil(HistoryStore.errorLayer(for: status))
    }

    // MARK: - Uptime

    func testUptime_NoDataIsFullUptime() {
        XCTAssertEqual(makeStore().getUptimePercentage(), 100)
    }

    func testUptime_CountsFailedChecks() {
        let store = makeStore()
        for status in [NetworkStatus.online, .online, .online, gatewayDown] {
            store.recordStatus(status)
        }
        XCTAssertEqual(store.getUptimePercentage(), 75, accuracy: 0.01)
    }

    func testHistoryDisabled_RecordsNothing() {
        preferences.historyEnabled = false
        let store = makeStore()
        store.recordStatus(gatewayDown)
        XCTAssertEqual(store.getUptimePercentage(), 100)
        XCTAssertTrue(store.getRecentOutages().isEmpty)
    }

    // MARK: - Outages

    func testOutage_StaysOpenUntilRecovery() throws {
        let store = makeStore()
        store.recordStatus(gatewayDown)
        store.recordStatus(gatewayDown)

        let open = store.getRecentOutages()
        XCTAssertEqual(open.count, 1, "An ongoing outage should be recorded once")
        let outage = try XCTUnwrap(open.first)
        XCTAssertFalse(outage.resolved)
        XCTAssertNil(outage.endTime)
        XCTAssertNil(outage.durationSeconds)

        store.recordStatus(.online)
        let closed = try XCTUnwrap(store.getRecentOutages().first)
        XCTAssertTrue(closed.resolved)
        XCTAssertNotNil(closed.endTime)
        XCTAssertNotNil(closed.durationSeconds)
    }

    func testOutage_NewestFirstAndLimited() {
        let store = makeStore()
        let dnsDown = NetworkStatus.online.with { $0.dnsWorking = false }
        for status in [gatewayDown, .online, dnsDown, .online] {
            store.recordStatus(status)
        }
        XCTAssertEqual(store.getRecentOutages().map { $0.affectedLayer }, ["dns", "gateway"])
        XCTAssertEqual(store.getRecentOutages(limit: 1).map { $0.affectedLayer }, ["dns"])
    }

    /// Guards against SQLite reading bound strings after Swift has freed them
    func testStoredTextIsIntact() {
        let store = makeStore()
        for _ in 0..<50 {
            store.recordStatus(gatewayDown)
            store.recordStatus(.online)
        }
        let outages = store.getRecentOutages(limit: 100)
        XCTAssertEqual(outages.count, 50)
        XCTAssertEqual(Set(outages.map { $0.affectedLayer }), ["gateway"])
        XCTAssertEqual(Set(outages.map { $0.cause }), [gatewayDown.issues.first?.description])
    }

    func testHistorySurvivesReopening() {
        autoreleasepool {
            let store = makeStore()
            store.recordStatus(gatewayDown)
            store.recordStatus(.online)
            XCTAssertEqual(store.getRecentOutages().count, 1)
        }
        XCTAssertEqual(makeStore().getRecentOutages().count, 1)
    }

    // MARK: - Export

    func testEventsCSV() {
        let store = makeStore()
        store.recordStatus(NetworkStatus.onWiFi(.sample(rssi: -50, noise: -90)).with {
            $0.internetLatency = 12.5
            $0.qualityScore = 95
        })
        store.recordStatus(gatewayDown)

        let lines = store.exportToCSV().split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0], "Timestamp,Interface,Gateway,Internet,DNS,HTTP,RSSI,SNR,Latency,Quality,Error")
        XCTAssertTrue(lines[1].hasSuffix(",Ethernet,0,1,1,1,0,0,0.0,0,gateway"), lines[1])
        XCTAssertTrue(lines[2].hasSuffix(",Wi-Fi,1,1,1,1,-50,40,12.5,95,"), lines[2])
    }

    func testStreamedExportMatchesExport() throws {
        let store = makeStore()
        store.recordStatus(.online)
        store.recordStatus(gatewayDown)

        let url = directory.appendingPathComponent("export.csv")
        try store.streamExportToCSV(to: url)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), store.exportToCSV())
    }

    func testOutagesCSV_EscapesQuotes() {
        let store = makeStore()
        store.recordStatus(gatewayDown)

        let lines = store.exportOutagesToCSV().split(separator: "\n").map(String.init)
        XCTAssertEqual(lines[0], "Start Time,End Time,Duration (s),Affected Layer,Cause,Resolved")
        let expected = #","ongoing",ongoing,gateway,"Cannot reach ""router"" at 192.168.1.1 – check the power",no"#
        XCTAssertTrue(lines[1].hasSuffix(expected), lines[1])
    }
}
