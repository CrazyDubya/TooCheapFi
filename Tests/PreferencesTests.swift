import XCTest
@testable import TooCheapFiCore

final class PreferencesTests: XCTestCase {
    private func decode(_ json: String) throws -> Preferences {
        try Preferences.decode(Data(json.utf8))
    }

    func testDefaultsAreValid() throws {
        let defaults = Preferences()
        var validated = defaults
        validated.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(validated), try encoder.encode(defaults))
    }

    func testDefaultTargetsMatchConstants() {
        XCTAssertEqual(Preferences().ispTestTargets, AppConstants.defaultISPTargets)
        XCTAssertEqual(Preferences().dnsTestDomains, AppConstants.defaultDNSTestDomains)
    }

    // MARK: - Decoding

    func testDecode_MissingKeysKeepDefaults() throws {
        let prefs = try decode(#"{"rssiWeak": -85, "notifyOnRestore": false}"#)
        XCTAssertEqual(prefs.rssiWeak, -85)
        XCTAssertFalse(prefs.notifyOnRestore)
        XCTAssertEqual(prefs.checkIntervalSeconds, 5)
        XCTAssertTrue(prefs.notifyOnOutage)
    }

    func testDecode_IgnoresUnknownKeys() throws {
        XCTAssertEqual(try decode(#"{"fromAnOldVersion": 1}"#).historyRetentionDays, 30)
    }

    func testDecode_Validates() throws {
        XCTAssertEqual(try decode(#"{"checkIntervalSeconds": 0}"#).checkIntervalSeconds, 1)
    }

    func testDecode_RejectsMalformedFiles() {
        XCTAssertThrowsError(try decode("{"))
        XCTAssertThrowsError(try decode("[]"))
        XCTAssertThrowsError(try decode(#"{"checkIntervalSeconds": "five"}"#))
    }

    func testRoundTrip() throws {
        var prefs = Preferences()
        prefs.checkIntervalSeconds = 42
        prefs.ispTestTargets = ["9.9.9.9"]
        prefs.compactMode = true
        let decoded = try Preferences.decode(JSONEncoder().encode(prefs))
        XCTAssertEqual(decoded.checkIntervalSeconds, 42)
        XCTAssertEqual(decoded.ispTestTargets, ["9.9.9.9"])
        XCTAssertTrue(decoded.compactMode)
    }

    // MARK: - Validation

    func testValidate_ClampsRanges() {
        var prefs = Preferences()
        prefs.checkIntervalSeconds = 9999
        prefs.pingTimeoutSeconds = -1
        prefs.outageThresholdSeconds = -5
        prefs.validate()
        XCTAssertEqual(prefs.checkIntervalSeconds, 300)
        XCTAssertEqual(prefs.pingTimeoutSeconds, 1)
        XCTAssertEqual(prefs.outageThresholdSeconds, 0)
    }

    func testValidate_KeepsThresholdsOrdered() {
        var prefs = Preferences()
        prefs.rssiExcellent = -70
        prefs.rssiGood = -50
        prefs.latencyGood = 80
        prefs.latencyFair = 20
        prefs.validate()
        XCTAssertEqual(prefs.rssiGood, -70)
        XCTAssertEqual(prefs.latencyFair, 80)
    }

    func testValidate_RestoresEmptyTargets() {
        var prefs = Preferences()
        prefs.ispTestTargets = []
        prefs.dnsTestDomains = []
        prefs.validate()
        XCTAssertFalse(prefs.ispTestTargets.isEmpty)
        XCTAssertFalse(prefs.dnsTestDomains.isEmpty)
    }
}
