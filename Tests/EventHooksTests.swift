import XCTest
@testable import TooCheapFiCore

final class EventHooksTests: XCTestCase {
    private final class Recorder: NetworkEventObserver {
        var events: [String] = []

        func onOutageStarted(layer: String, time: Date) { events.append("start \(layer)") }
        func onOutageEnded(layer: String, duration: TimeInterval) { events.append("end \(layer)") }
        func onQualityChanged(from oldQuality: ConnectionQuality, to newQuality: ConnectionQuality) {
            events.append("quality \(oldQuality) \(newQuality)")
        }
        func onSignalDrop(from oldRSSI: Int, to newRSSI: Int) { events.append("signal \(oldRSSI) \(newRSSI)") }
    }

    private let manager = EventHookManager()
    private let recorder = Recorder()

    /// Waits for everything dispatched so far to be delivered: the manager's queue, then the main queue
    private func deliverEvents() {
        _ = manager.observerCount
        let delivered = expectation(description: "Main queue drained")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 5)
    }

    private func events(from old: NetworkStatus?, to new: NetworkStatus) -> [String] {
        manager.addObserver(recorder)
        manager.notifyStatusChanged(from: old, to: new)
        deliverEvents()
        return recorder.events
    }

    // MARK: - Observers

    func testAddAndRemoveObserver() {
        XCTAssertEqual(manager.observerCount, 0)
        manager.addObserver(recorder)
        XCTAssertEqual(manager.observerCount, 1)
        manager.removeObserver(recorder)
        XCTAssertEqual(manager.observerCount, 0)

        manager.notifyOutageStarted(layer: "dns", time: Date())
        deliverEvents()
        XCTAssertEqual(recorder.events, [])
    }

    func testOutageEventsAreDelivered() {
        manager.addObserver(recorder)
        manager.notifyOutageStarted(layer: "dns", time: Date())
        manager.notifyOutageEnded(layer: "dns", duration: 3)
        deliverEvents()
        XCTAssertEqual(recorder.events, ["start dns", "end dns"])
    }

    // MARK: - Derived Events

    func testQualityChange() {
        let good = NetworkStatus.online.with { $0.overallQuality = .good }
        let poor = NetworkStatus.online.with { $0.overallQuality = .poor }
        XCTAssertEqual(events(from: good, to: good), [])
        XCTAssertEqual(events(from: good, to: poor), ["quality good poor"])
    }

    func testFirstStatusIsNotAChange() {
        XCTAssertEqual(events(from: nil, to: .online), [])
    }

    func testSignalDrop_OnlyBeyondThreshold() {
        let start = NetworkStatus.onWiFi(.sample(rssi: -50))
        let atThreshold = NetworkStatus.onWiFi(.sample(rssi: -50 - AppConstants.signalDropThreshold))
        let beyond = NetworkStatus.onWiFi(.sample(rssi: -51 - AppConstants.signalDropThreshold))
        XCTAssertEqual(events(from: start, to: atThreshold), [])
        XCTAssertEqual(events(from: start, to: beyond), ["signal -50 -61"])
    }

    func testHistoryStoreReportsTheLayerThatFailed() {
        manager.addObserver(recorder)
        let store = HistoryStore(path: ":memory:", preferences: { Preferences() }, hooks: manager)
        store.recordStatus(NetworkStatus.online.with { $0.gatewayReachable = false })
        store.recordStatus(.online)
        _ = store.getRecentOutages()  // Waits for the writes
        deliverEvents()
        XCTAssertEqual(recorder.events, ["start gateway", "end gateway"])
    }

    // MARK: - Scripts

    func testScriptRunsWithArguments() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let output = directory.appendingPathComponent("output")
        let script = directory.appendingPathComponent("on-quality-change")
        try "#!/bin/sh\necho \"$TOOCHEAPFI_HOOK $1 $2\" > '\(output.path).tmp' && mv '\(output.path).tmp' '\(output.path)'\n"
            .write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let runner = ScriptHookRunner(scriptsPath: directory, manager: manager)
        manager.notifyQualityChanged(from: .good, to: .none)

        let finished = expectation(
            for: NSPredicate { _, _ in FileManager.default.fileExists(atPath: output.path) },
            evaluatedWith: nil
        )
        wait(for: [finished], timeout: 10)
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "on-quality-change good none\n")
        withExtendedLifetime(runner) {}
    }
}
