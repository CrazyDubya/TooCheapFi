import XCTest
@testable import TooCheapFiCore

/// Tests for the Logger functionality
final class LoggerTests: XCTestCase {

    func testRawValuesAreTheLogPrefixes() {
        XCTAssertEqual(LogLevel.debug.rawValue, "DEBUG")
        XCTAssertEqual(LogLevel.info.rawValue, "INFO")
        XCTAssertEqual(LogLevel.warning.rawValue, "WARNING")
        XCTAssertEqual(LogLevel.error.rawValue, "ERROR")
    }

    func testOSLogTypeMapping() {
        XCTAssertEqual(LogLevel.debug.osLogType, .debug)
        XCTAssertEqual(LogLevel.info.osLogType, .info)
        XCTAssertEqual(LogLevel.warning.osLogType, .default)
        XCTAssertEqual(LogLevel.error.osLogType, .error)
    }

    func testFormatUsesOnlyTheFileName() {
        let line = Logger.format(.error, "It broke", file: "/path/to/Test.swift", function: "run()", line: 42)
        XCTAssertEqual(line, "[ERROR] Test.swift:42 run() - It broke")
    }
}
