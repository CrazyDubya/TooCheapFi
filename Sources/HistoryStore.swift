import Foundation
import SQLite3

/// Tells SQLite to copy bound strings. Swift only keeps a bridged string alive for the duration
/// of the bind call, so without this SQLite would read freed memory when the statement runs.
private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Records connectivity history in SQLite.
/// Once initialized, the connection is only ever used on `dbQueue`.
public class HistoryStore {
    public static let shared = HistoryStore()

    private var db: OpaquePointer?
    private let preferences: () -> Preferences
    private let hooks: EventHookManager
    private var currentOutage: (id: Int64, layer: String, start: Date)?
    private let dbQueue = DispatchQueue(label: "com.toocheapfi.database", qos: .utility)

    public convenience init() {
        self.init(path: Preferences.historyPath.path)
    }

    init(
        path: String,
        preferences: @escaping () -> Preferences = { Preferences.shared },
        hooks: EventHookManager = .shared
    ) {
        self.preferences = preferences
        self.hooks = hooks

        guard sqlite3_open(path, &db) == SQLITE_OK else {
            logError("Failed to open database at \(path): \(sqliteErrorMessage())")
            return
        }
        createTables()
        cleanupOldRecords()
    }

    deinit {
        // No other references remain, so nothing can be using the connection
        sqlite3_close(db)
    }

    // MARK: - Record Events

    public func recordStatus(_ status: NetworkStatus) {
        guard preferences().historyEnabled else { return }

        dbQueue.async { [weak self] in
            guard let self = self else { return }
            let errorLayer = HistoryStore.errorLayer(for: status)
            self.insertEvent(status, errorLayer: errorLayer)
            self.trackOutage(status, errorLayer: errorLayer)
        }
    }

    public func recordSpeedTest(_ result: SpeedTestResult) {
        guard preferences().historyEnabled else { return }

        dbQueue.async { [weak self] in
            self?.execute(
                "INSERT INTO speed_tests (download_speed, upload_speed, server) VALUES (?, ?, ?);",
                [.double(result.downloadSpeed ?? 0), .double(result.uploadSpeed ?? 0), .text(result.testServer)]
            )
        }
    }

    /// The lowest network layer that is failing, or nil if everything works
    static func errorLayer(for status: NetworkStatus) -> String? {
        if status.interfaceType == .none { return "interface" }
        if !status.gatewayReachable { return "gateway" }
        if !status.internetReachable { return "internet" }
        if status.captivePortalDetected { return "captive_portal" }
        if !status.dnsWorking { return "dns" }
        if !status.httpWorking { return "http" }
        return nil
    }

    // MARK: - Query History

    public struct OutageRecord {
        public let id: Int64
        public let startTime: String
        public let endTime: String?
        public let durationSeconds: Int?
        public let affectedLayer: String
        public let cause: String?
        public let resolved: Bool

        public init(
            id: Int64,
            startTime: String,
            endTime: String?,
            durationSeconds: Int?,
            affectedLayer: String,
            cause: String?,
            resolved: Bool
        ) {
            self.id = id
            self.startTime = startTime
            self.endTime = endTime
            self.durationSeconds = durationSeconds
            self.affectedLayer = affectedLayer
            self.cause = cause
            self.resolved = resolved
        }
    }

    public func getRecentOutages(limit: Int = 10) -> [OutageRecord] {
        outages(limit: limit)
    }

    public func getUptimePercentage(hours: Int = 24) -> Double {
        let sql = """
        SELECT COUNT(*), COALESCE(SUM(error_layer IS NULL), 0)
        FROM events
        WHERE timestamp > datetime('now', ? || ' hours', 'localtime');
        """
        let counts = dbQueue.sync {
            query(sql, [.text("-\(hours)")]) { (total: $0.int(0), up: $0.int(1)) }.first
        }
        guard let counts = counts, counts.total > 0 else { return 100 }
        return Double(counts.up) / Double(counts.total) * 100
    }

    public func getTotalOutageTime(hours: Int = 24) -> Int {
        let sql = """
        SELECT COALESCE(SUM(duration_seconds), 0)
        FROM outages
        WHERE start_time > datetime('now', ? || ' hours', 'localtime')
        AND resolved = 1;
        """
        return dbQueue.sync {
            query(sql, [.text("-\(hours)")]) { $0.int(0) }.first ?? 0
        }
    }

    // MARK: - Export

    private static let eventsCSVHeader =
        "Timestamp,Interface,Gateway,Internet,DNS,HTTP,RSSI,SNR,Latency,Quality,Error\n"

    /// Streams CSV export directly to file (memory efficient for large datasets)
    public func streamExportToCSV(to url: URL) throws {
        try Data(HistoryStore.eventsCSVHeader.utf8).write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        handle.seekToEndOfFile()

        let rowCount = dbQueue.sync {
            forEachEventCSVRow { handle.write(Data($0.utf8)) }
        }
        guard let rowCount = rowCount else {
            throw NSError(domain: "HistoryStore", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Failed to read history from the database"
            ])
        }
        logInfo("Exported \(rowCount) rows to \(url.path)")
    }

    public func exportToCSV() -> String {
        var csv = HistoryStore.eventsCSVHeader
        _ = dbQueue.sync {
            forEachEventCSVRow(limit: 1000) { csv += $0 }
        }
        return csv
    }

    public func exportOutagesToCSV() -> String {
        let header = "Start Time,End Time,Duration (s),Affected Layer,Cause,Resolved\n"
        return outages(limit: nil).reduce(into: header) { csv, row in
            let end = row.endTime ?? "ongoing"
            let duration = row.durationSeconds.map(String.init) ?? "ongoing"
            let cause = (row.cause ?? "").replacingOccurrences(of: "\"", with: "\"\"")
            let resolved = row.resolved ? "yes" : "no"
            csv += "\"\(row.startTime)\",\"\(end)\",\(duration),\(row.affectedLayer),\"\(cause)\",\(resolved)\n"
        }
    }
}

// MARK: - Events and Outages

private extension HistoryStore {
    func insertEvent(_ status: NetworkStatus, errorLayer: String?) {
        let sql = """
        INSERT INTO events (
            interface_type, wifi_connected, gateway_reachable, internet_reachable,
            dns_working, http_working, captive_portal, rssi, snr, latency_ms,
            quality_score, error_layer
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        execute(sql, [
            .text(status.interfaceType.rawValue),
            .bool(status.wifiConnected),
            .bool(status.gatewayReachable),
            .bool(status.internetReachable),
            .bool(status.dnsWorking),
            .bool(status.httpWorking),
            .bool(status.captivePortalDetected),
            .int(Int64(status.wifiInfo?.rssi ?? 0)),
            .int(Int64(status.wifiInfo?.snr ?? 0)),
            .double(status.internetLatency ?? 0),
            .int(Int64(status.qualityScore)),
            .text(errorLayer)
        ])
    }

    func trackOutage(_ status: NetworkStatus, errorLayer: String?) {
        if let layer = errorLayer, currentOutage == nil {
            let start = Date()
            execute(
                "INSERT INTO outages (start_time, affected_layer, cause) VALUES (datetime('now', 'localtime'), ?, ?);",
                [.text(layer), .text(status.issues.first?.description)]
            )
            currentOutage = (sqlite3_last_insert_rowid(db), layer, start)
            hooks.notifyOutageStarted(layer: layer, time: start)
        } else if errorLayer == nil, let outage = currentOutage {
            let duration = Date().timeIntervalSince(outage.start)
            let sql = """
            UPDATE outages
            SET end_time = datetime('now', 'localtime'), duration_seconds = ?, resolved = 1
            WHERE id = ?;
            """
            execute(sql, [.int(Int64(duration)), .int(outage.id)])
            currentOutage = nil
            hooks.notifyOutageEnded(layer: outage.layer, duration: duration)
        }
    }

    func outages(limit: Int?) -> [OutageRecord] {
        let sql = """
        SELECT id, start_time, end_time, duration_seconds, affected_layer, cause, resolved
        FROM outages
        ORDER BY id DESC
        LIMIT ?;
        """
        return dbQueue.sync {
            query(sql, [.int(Int64(limit ?? -1))]) { row in  // A negative LIMIT means no limit
                OutageRecord(
                    id: row.int64(0),
                    startTime: row.text(1) ?? "",
                    endTime: row.text(2),
                    durationSeconds: row.isNull(3) ? nil : row.int(3),
                    affectedLayer: row.text(4) ?? "",
                    cause: row.text(5),
                    resolved: row.int(6) == 1
                )
            }
        }
    }

    /// Calls `body` with each event as a CSV line, newest first.
    /// - Returns: The number of rows, or nil if the query failed
    func forEachEventCSVRow(limit: Int = -1, _ body: (String) -> Void) -> Int? {
        let sql = """
        SELECT timestamp, interface_type, gateway_reachable, internet_reachable,
               dns_working, http_working, rssi, snr, latency_ms, quality_score, error_layer
        FROM events
        ORDER BY id DESC
        LIMIT ?;
        """
        return forEachRow(sql, [.int(Int64(limit))]) { row in
            let fields = (0...10).map { row.text(Int32($0)) ?? "" }
            body(fields.joined(separator: ",") + "\n")
        }
    }
}

// MARK: - Schema

private extension HistoryStore {
    func createTables() {
        execute("""
        CREATE TABLE IF NOT EXISTS events (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            timestamp TEXT NOT NULL DEFAULT (datetime('now', 'localtime')),
            interface_type TEXT,
            wifi_connected INTEGER,
            gateway_reachable INTEGER,
            internet_reachable INTEGER,
            dns_working INTEGER,
            http_working INTEGER,
            captive_portal INTEGER,
            rssi INTEGER,
            snr INTEGER,
            latency_ms REAL,
            quality_score INTEGER,
            error_layer TEXT
        );
        """)
        execute("""
        CREATE TABLE IF NOT EXISTS outages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            start_time TEXT NOT NULL,
            end_time TEXT,
            duration_seconds INTEGER,
            affected_layer TEXT,
            cause TEXT,
            resolved INTEGER DEFAULT 0
        );
        """)
        createSpeedTestsTableAndIndexes()
    }

    func createSpeedTestsTableAndIndexes() {
        execute("""
        CREATE TABLE IF NOT EXISTS speed_tests (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            timestamp TEXT NOT NULL DEFAULT (datetime('now', 'localtime')),
            download_speed REAL,
            upload_speed REAL,
            server TEXT
        );
        """)
        execute("CREATE INDEX IF NOT EXISTS idx_events_timestamp ON events(timestamp);")
        execute("CREATE INDEX IF NOT EXISTS idx_outages_start ON outages(start_time);")
    }

    func cleanupOldRecords() {
        let cutoff = [SQLValue.text("-\(preferences().historyRetentionDays) days")]
        execute("DELETE FROM events WHERE timestamp < datetime('now', ?, 'localtime');", cutoff)
        execute("DELETE FROM outages WHERE start_time < datetime('now', ?, 'localtime') AND resolved = 1;", cutoff)
        execute("DELETE FROM speed_tests WHERE timestamp < datetime('now', ?, 'localtime');", cutoff)
    }
}

// MARK: - SQLite Access

private enum SQLValue {
    case text(String?)
    case int(Int64)
    case double(Double)

    static func bool(_ value: Bool) -> SQLValue { .int(value ? 1 : 0) }

    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
        switch self {
        case .text(let value): return sqlite3_bind_text(statement, index, value, -1, sqliteTransient)
        case .int(let value): return sqlite3_bind_int64(statement, index, value)
        case .double(let value): return sqlite3_bind_double(statement, index, value)
        }
    }
}

/// The current row of a running query
private struct SQLRow {
    let statement: OpaquePointer

    func isNull(_ column: Int32) -> Bool { sqlite3_column_type(statement, column) == SQLITE_NULL }
    func int64(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }
    func int(_ column: Int32) -> Int { Int(int64(column)) }
    func text(_ column: Int32) -> String? { sqlite3_column_text(statement, column).map { String(cString: $0) } }
}

private extension HistoryStore {
    func execute(_ sql: String, _ values: [SQLValue] = []) {
        _ = forEachRow(sql, values) { _ in }
    }

    func query<T>(_ sql: String, _ values: [SQLValue], _ transform: (SQLRow) -> T) -> [T] {
        var results: [T] = []
        _ = forEachRow(sql, values) { results.append(transform($0)) }
        return results
    }

    /// Runs a statement, calling `body` for every row it returns.
    /// - Returns: The number of rows, or nil if the statement failed
    func forEachRow(_ sql: String, _ values: [SQLValue], _ body: (SQLRow) -> Void) -> Int? {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared else {
            logError("Failed to prepare statement: \(sqliteErrorMessage())")
            return nil
        }
        defer { sqlite3_finalize(statement) }

        for (offset, value) in values.enumerated()
        where value.bind(to: statement, at: Int32(offset + 1)) != SQLITE_OK {
            logError("Failed to bind parameter \(offset + 1): \(sqliteErrorMessage())")
            return nil
        }

        var rowCount = 0
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            body(SQLRow(statement: statement))
            rowCount += 1
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else {
            logError("Failed to run statement: \(sqliteErrorMessage())")
            return nil
        }
        return rowCount
    }

    func sqliteErrorMessage() -> String {
        db.map { String(cString: sqlite3_errmsg($0)) } ?? "Database not open"
    }
}
