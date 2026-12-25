import Foundation
import os.log

/// Log levels for categorizing messages
public enum LogLevel: String {
    case debug = "DEBUG"
    case info = "INFO"
    case warning = "WARNING"
    case error = "ERROR"

    public var osLogType: OSLogType {
        switch self {
        case .debug: return .debug
        case .info: return .info
        case .warning: return .default
        case .error: return .error
        }
    }
}

/// Centralized logging for TooCheapFi
/// Uses os_log for system integration and optionally logs to file
public final class Logger {
    public static let shared = Logger()

    private let osLog = OSLog(subsystem: "com.toocheapfi", category: "general")
    private let fileQueue = DispatchQueue(label: "com.toocheapfi.logger")
    private var logFileHandle: FileHandle?
    private let dateFormatter: DateFormatter

    #if DEBUG
    private let minLevel: LogLevel = .debug
    #else
    private let minLevel: LogLevel = .info
    #endif

    private init() {
        dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"

        setupLogFile()
    }

    deinit {
        logFileHandle?.closeFile()
    }

    // MARK: - Public API

    public func debug(_ message: String, file: String = #file, function: String = #function, line: Int = #line) {
        log(.debug, message, file: file, function: function, line: line)
    }

    public func info(_ message: String, file: String = #file, function: String = #function, line: Int = #line) {
        log(.info, message, file: file, function: function, line: line)
    }

    public func warning(_ message: String, file: String = #file, function: String = #function, line: Int = #line) {
        log(.warning, message, file: file, function: function, line: line)
    }

    public func error(_ message: String, file: String = #file, function: String = #function, line: Int = #line) {
        log(.error, message, file: file, function: function, line: line)
    }

    // MARK: - Core Logging

    public func log(
        _ level: LogLevel,
        _ message: String,
        file: String = #file,
        function: String = #function,
        line: Int = #line
    ) {
        guard shouldLog(level) else { return }

        let formattedMessage = Logger.format(level, message, file: file, function: function, line: line)

        // Log to os_log
        os_log("%{public}@", log: osLog, type: level.osLogType, formattedMessage)

        // Log to file in debug builds
        #if DEBUG
        writeToFile(formattedMessage)
        #endif
    }

    /// Builds the line that is written to the log
    static func format(_ level: LogLevel, _ message: String, file: String, function: String, line: Int) -> String {
        let fileName = (file as NSString).lastPathComponent
        return "[\(level.rawValue)] \(fileName):\(line) \(function) - \(message)"
    }

    // MARK: - Private

    private func shouldLog(_ level: LogLevel) -> Bool {
        let levels: [LogLevel] = [.debug, .info, .warning, .error]
        guard let levelIndex = levels.firstIndex(of: level),
              let minIndex = levels.firstIndex(of: minLevel) else {
            return false
        }
        return levelIndex >= minIndex
    }

    private func setupLogFile() {
        #if DEBUG
        let logPath = Preferences.configDirectory.appendingPathComponent("debug.log")

        // Create file if needed
        if !FileManager.default.fileExists(atPath: logPath.path) {
            let created = FileManager.default.createFile(atPath: logPath.path, contents: nil)
            if !created {
                // Can't use logError here since we're setting up logging
                os_log("Failed to create log file at %{public}@", log: osLog, type: .error, logPath.path)
                return
            }
        }

        do {
            logFileHandle = try FileHandle(forWritingTo: logPath)
            logFileHandle?.seekToEndOfFile()

            // Write startup marker
            let startMessage = "\n\n=== TooCheapFi Started at \(dateFormatter.string(from: Date())) ===\n"
            logFileHandle?.write(Data(startMessage.utf8))
        } catch {
            os_log("Failed to open log file: %{public}@", log: osLog, type: .error, error.localizedDescription)
        }
        #endif
    }

    private func writeToFile(_ message: String) {
        fileQueue.async { [weak self] in
            guard let self = self else { return }
            let line = "\(self.dateFormatter.string(from: Date())) \(message)\n"
            self.logFileHandle?.write(Data(line.utf8))
        }
    }
}

// MARK: - Convenience Global Functions

public func logDebug(_ message: String, file: String = #file, function: String = #function, line: Int = #line) {
    Logger.shared.debug(message, file: file, function: function, line: line)
}

public func logInfo(_ message: String, file: String = #file, function: String = #function, line: Int = #line) {
    Logger.shared.info(message, file: file, function: function, line: line)
}

public func logWarning(_ message: String, file: String = #file, function: String = #function, line: Int = #line) {
    Logger.shared.warning(message, file: file, function: function, line: line)
}

public func logError(_ message: String, file: String = #file, function: String = #function, line: Int = #line) {
    Logger.shared.error(message, file: file, function: function, line: line)
}
