import Cocoa
import TooCheapFiCore
import UniformTypeIdentifiers

@main
class TooCheapFiApp: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var menu: NSMenu?
    private var networkMonitor: NetworkMonitor?
    private var scriptHooks: ScriptHookRunner?

    private var currentStatus: NetworkStatus {
        networkMonitor?.currentStatus ?? .unknown
    }

    static func main() {
        // Handle command line arguments
        let args = CommandLine.arguments

        if args.contains("--version") || args.contains("-v") {
            print(AppConstants.versionString)  // swiftlint:disable:this no_print_in_production
            exit(0)
        }

        if args.contains("--help") || args.contains("-h") {
            // swiftlint:disable:next no_print_in_production
            print("""
            TooCheapFi - Network Connectivity Monitor with Wi-Fi Diagnostics

            Usage: TooCheapFi [options]

            Options:
              --version, -v    Print version and exit
              --help, -h       Print this help message

            TooCheapFi runs in your menu bar and monitors network connectivity.
            It provides comprehensive diagnostics including:
              - Multi-layer connectivity testing (Interface, Gateway, Internet, DNS, HTTP)
              - Wi-Fi signal strength and quality analysis
              - Channel congestion detection and recommendations
              - Captive portal detection
              - Latency measurements

            For more information: https://github.com/CrazyDubya/TooCheapFi
            """)
            exit(0)
        }

        let app = NSApplication.shared
        let delegate = TooCheapFiApp()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Create status bar item
        let newStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = newStatusItem

        if let button = newStatusItem.button {
            button.image = NSImage(systemSymbolName: "wifi.circle", accessibilityDescription: "Network Status")
            button.image?.isTemplate = true
        }

        // Create menu
        let newMenu = NSMenu()
        menu = newMenu
        newStatusItem.menu = newMenu

        // Request notification permissions
        NotificationManager.shared.requestPermission { granted in
            logInfo("Notifications \(granted ? "enabled" : "disabled")")
        }

        // Run the user's hook scripts; the runner has to be kept alive to receive events
        scriptHooks = ScriptHookRunner()

        // Initialize network monitor
        let monitor = NetworkMonitor()
        networkMonitor = monitor
        monitor.onStatusChange = { [weak self] status in
            self?.updateMenu(with: status)
        }

        // Start monitoring
        monitor.startMonitoring()

        // Initial menu update
        updateMenu(with: monitor.currentStatus)
    }

    func updateMenu(with status: NetworkStatus) {
        guard let menu = menu else { return }
        StatusMenuBuilder(status: status, target: self).fill(menu)
        updateStatusBarIcon(for: status)
    }

    private func updateStatusBarIcon(for status: NetworkStatus) {
        guard let button = statusItem?.button else { return }

        let iconName: String
        switch status.overallQuality {
        case .excellent, .good, .fair:
            iconName = "wifi.circle"
        case .poor:
            iconName = "wifi.exclamationmark"
        case .none:
            iconName = "wifi.slash"
        }

        button.image = NSImage(systemSymbolName: iconName, accessibilityDescription: "Network Status")
        button.image?.isTemplate = true

        if Preferences.shared.showLatencyInMenuBar, let latency = status.internetLatency {
            button.imagePosition = .imageLeading
            button.title = "\(Int(latency))ms"
        } else {
            button.imagePosition = .imageOnly
            button.title = ""
        }
    }

    @objc func refreshStatus() {
        networkMonitor?.checkStatus()
    }

    @objc func runSpeedTest() {
        networkMonitor?.runSpeedTest { [weak self] result in
            // Menu will be updated automatically via onStatusChange
            logInfo("Speed test completed: \(result.downloadSpeedDescription)")
        }
    }

    @objc func toggleNotifications() {
        if NotificationManager.shared.isEnabled {
            NotificationManager.shared.setEnabled(false)
            updateMenu(with: currentStatus)
            return
        }
        // Request permission if enabling
        NotificationManager.shared.requestPermission { [weak self] granted in
            guard let self = self else { return }
            NotificationManager.shared.setEnabled(granted)
            self.updateMenu(with: self.currentStatus)
        }
    }

    @objc func exportHistory() {
        let csv = HistoryStore.shared.exportToCSV()
        saveCSV(csv, defaultName: "toocheapfi-history.csv")
    }

    @objc func exportOutages() {
        let csv = HistoryStore.shared.exportOutagesToCSV()
        saveCSV(csv, defaultName: "toocheapfi-outages.csv")
    }

    private func saveCSV(_ content: String, defaultName: String) {
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.commaSeparatedText]
        savePanel.nameFieldStringValue = defaultName
        savePanel.title = "Export Data"

        if savePanel.runModal() == .OK, let url = savePanel.url {
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                let alert = NSAlert()
                alert.messageText = "Export Failed"
                alert.informativeText = error.localizedDescription
                alert.alertStyle = .warning
                alert.runModal()
            }
        }
    }

    @objc func toggleHistory() {
        var prefs = Preferences.shared
        do {
            try prefs.update { $0.historyEnabled.toggle() }
        } catch {
            logError("Failed to save preferences: \(error)")
        }
        updateMenu(with: currentStatus)
    }

    @objc func openConfig() {
        Preferences.openConfigInFinder()
    }

    @objc func quitApp() {
        NSApplication.shared.terminate(self)
    }
}
