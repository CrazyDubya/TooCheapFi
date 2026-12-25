import XCTest
@testable import TooCheapFiCore

final class SignalQualityTests: XCTestCase {
    func testRSSIBoundaries() {
        let expected: [(Int, SignalQuality)] = [
            (0, .excellent), (-50, .excellent), (-51, .good), (-60, .good), (-61, .fair), (-70, .fair),
            (-71, .weak), (-80, .weak), (-81, .veryWeak), (-100, .veryWeak), (1, .none)
        ]
        for (rssi, quality) in expected {
            XCTAssertEqual(SignalQuality.from(rssi: rssi), quality, "\(rssi) dBm")
        }
    }

    func testRSSIUsesCustomThresholds() {
        var thresholds = Preferences()
        thresholds.rssiExcellent = -65
        XCTAssertEqual(SignalQuality.from(rssi: -65, thresholds: thresholds), .excellent)
    }

    func testSNRBoundaries() {
        let expected: [(Int, SignalQuality)] = [
            (40, .excellent), (39, .good), (25, .good), (24, .fair), (15, .fair),
            (14, .weak), (10, .weak), (9, .veryWeak), (0, .veryWeak)
        ]
        for (snr, quality) in expected {
            XCTAssertEqual(SignalQuality.from(snr: snr), quality, "\(snr) dB")
        }
    }
}
