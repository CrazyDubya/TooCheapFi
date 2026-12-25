import Foundation
import Network

/// Main network monitoring coordinator
/// Delegates to specialized modules for specific checks
public class NetworkMonitor {
    public var onStatusChange: ((NetworkStatus) -> Void)?
    @ThreadSafe public private(set) var currentStatus: NetworkStatus = .unknown
    private var hasCheckedStatus = false  // Main queue only
    private var timer: Timer?
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.toocheapfi.networkmonitor")

    // Specialized analyzers
    private let connectivityChecker = ConnectivityChecker()
    private let interfaceDetector = InterfaceDetector()
    private let wifiAnalyzer = WiFiAnalyzer()
    private let issueAnalyzer = IssueAnalyzer()
    private let timeProvider: TimeProvider

    // Speed test state (thread-safe)
    @ThreadSafe private var lastSpeedTest: SpeedTestResult = .notRun
    @ThreadSafe private var speedTestInProgress = false

    // Pause/resume state
    @ThreadSafe public private(set) var isPaused = false
    @ThreadSafe private var pauseEndTime: Date?

    // Reusable URLSession for speed tests
    private lazy var speedTestSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    public init(timeProvider: TimeProvider = SystemTimeProvider()) {
        self.timeProvider = timeProvider
    }

    deinit {
        stopMonitoring()
    }

    private var speedTestURL: String {
        let bytes = Preferences.shared.speedTestSizeMB * 1_000_000
        return "\(AppConstants.speedTestBaseURL)\(bytes)"
    }

    // MARK: - Lifecycle

    public func startMonitoring() {
        checkStatus()

        let interval = TimeInterval(Preferences.shared.checkIntervalSeconds)
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.checkStatus()
        }

        pathMonitor.pathUpdateHandler = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self?.checkStatus()
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    public func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        pathMonitor.cancel()
    }

    // MARK: - Pause/Resume

    /// Pauses monitoring for the specified number of minutes
    public func pauseMonitoring(minutes: Int) {
        isPaused = true
        pauseEndTime = timeProvider.now.addingTimeInterval(TimeInterval(minutes * 60))
        logInfo("Monitoring paused for \(minutes) minutes")
    }

    /// Resumes monitoring immediately
    public func resumeMonitoring() {
        isPaused = false
        pauseEndTime = nil
        logInfo("Monitoring resumed")
        checkStatus()
    }

    /// Returns the remaining pause time in seconds, or nil if not paused
    public var remainingPauseTime: TimeInterval? {
        guard isPaused, let endTime = pauseEndTime else { return nil }
        let remaining = endTime.timeIntervalSince(timeProvider.now)
        return remaining > 0 ? remaining : nil
    }

    /// Checks if pause has expired and auto-resumes if needed
    private func checkPauseExpiry() {
        guard isPaused else { return }
        if let endTime = pauseEndTime, timeProvider.now >= endTime {
            logInfo("Pause expired, auto-resuming")
            isPaused = false
            pauseEndTime = nil
        }
    }

    // MARK: - Status Check

    public func checkStatus() {
        // Check if pause has expired
        checkPauseExpiry()

        // Skip check if paused
        guard !isPaused else {
            logDebug("Status check skipped (monitoring paused)")
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let status = self.collectStatus()
            DispatchQueue.main.async {
                self.publish(status)
            }
        }
    }

    /// Makes a completed check the current status and tells everyone interested
    private func publish(_ status: NetworkStatus) {
        let oldStatus = hasCheckedStatus ? currentStatus : nil
        hasCheckedStatus = true
        currentStatus = status

        NotificationManager.shared.handleStatusChange(from: oldStatus, to: status)
        HistoryStore.shared.recordStatus(status)
        EventHookManager.shared.notifyStatusChanged(from: oldStatus, to: status)
        onStatusChange?(status)
    }

    // MARK: - Speed Test

    public func runSpeedTest(completion: @escaping (SpeedTestResult) -> Void) {
        guard !speedTestInProgress else {
            completion(lastSpeedTest)
            return
        }

        speedTestInProgress = true
        updateSpeedTest(speed: nil, status: .running)

        guard let url = URL(string: speedTestURL) else {
            logError("Speed test failed: Invalid URL - \(speedTestURL)")
            finishSpeedTest(speed: nil, completion: completion)
            return
        }

        let startTime = CFAbsoluteTimeGetCurrent()
        speedTestSession.dataTask(with: url) { [weak self] data, _, error in
            guard let self = self else { return }

            guard let data = data, error == nil else {
                logError("Speed test failed: \(error?.localizedDescription ?? "No data received")")
                self.finishSpeedTest(speed: nil, completion: completion)
                return
            }

            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            let megabits = Double(data.count) * 8 / 1_000_000
            self.finishSpeedTest(speed: megabits / elapsed, completion: completion)
        }.resume()
    }

    private func finishSpeedTest(speed: Double?, completion: (SpeedTestResult) -> Void) {
        updateSpeedTest(speed: speed, status: speed == nil ? .failed : .completed)
        speedTestInProgress = false

        if speed != nil {
            HistoryStore.shared.recordSpeedTest(lastSpeedTest)
            EventHookManager.shared.notifySpeedTestCompleted(result: lastSpeedTest)
        }
        completion(lastSpeedTest)
    }

    private func updateSpeedTest(speed: Double?, status: SpeedTestResult.SpeedTestStatus) {
        let result = SpeedTestResult(
            downloadSpeed: speed,
            uploadSpeed: nil,
            testTime: Date(),
            testServer: "Cloudflare",
            status: status
        )
        lastSpeedTest = result

        DispatchQueue.main.async {
            self.currentStatus.speedTest = result
            self.onStatusChange?(self.currentStatus)
        }
    }
}

// MARK: - Status Collection

private extension NetworkMonitor {
    /// Runs every check. Blocks until they finish, so must not be called on the main queue.
    func collectStatus() -> NetworkStatus {
        var status = NetworkStatus.unknown
        checkInterface(&status)
        checkConnectivity(&status)
        if status.interfaceType == .wifi {
            checkChannels(&status)
        }
        status.speedTest = lastSpeedTest

        let analysis = issueAnalyzer.analyze(status)
        status.issues = analysis.issues
        status.recommendations = analysis.recommendations
        status.qualityScore = analysis.qualityScore
        status.overallQuality = analysis.overallQuality
        return status
    }

    /// Layer 1: network interface and Wi-Fi details
    func checkInterface(_ status: inout NetworkStatus) {
        let interface = interfaceDetector.detect()
        status.interfaceType = interface.type
        status.interfaceName = interface.name
        status.localIP = interface.localIP
        status.hasIPv6 = interface.hasIPv6
        if interface.type == .wifi {
            status.wifiInfo = wifiAnalyzer.getWiFiInfo()
        }
    }

    /// Layers 2-5: gateway, internet, DNS and HTTP
    func checkConnectivity(_ status: inout NetworkStatus) {
        let gateway = connectivityChecker.checkGateway()
        status.gatewayReachable = gateway.reachable
        status.gatewayIP = gateway.gatewayIP
        status.gatewayLatency = gateway.latency

        let internet = connectivityChecker.checkInternet()
        status.internetReachable = internet.reachable
        status.internetLatency = internet.latency
        status.testedTargets = internet.testedTargets

        let dns = connectivityChecker.checkDNS()
        status.dnsWorking = dns.working
        status.dnsLatency = dns.latency
        status.testedDomains = dns.testedDomains

        let http = connectivityChecker.checkHTTP()
        status.httpWorking = http.httpWorking
        status.captivePortalDetected = http.captivePortalDetected
        status.captivePortalURL = http.captivePortalURL
    }

    func checkChannels(_ status: inout NetworkStatus) {
        let channels = wifiAnalyzer.analyzeChannels()
        status.neighboringNetworks = channels.neighbors
        status.channelAnalysis = channels.analysis2GHz
        status.recommendedChannel = channels.recommended2GHz
        status.channelAnalysis5GHz = channels.analysis5GHz
        status.recommendedChannel5GHz = channels.recommended5GHz
    }
}
