import Cocoa
import TooCheapFiCore

/// Fills the status bar menu from a network status.
/// With `compactMode` on, only connectivity, issues and the actions are shown.
struct StatusMenuBuilder {
    let status: NetworkStatus
    let target: TooCheapFiApp

    func fill(_ menu: NSMenu) {
        menu.removeAllItems()
        let compact = Preferences.shared.compactMode

        addHeader(to: menu)
        if !compact { addWiFiDetails(to: menu) }
        addConnectivity(to: menu)
        addSpeedTest(to: menu)
        if !compact {
            addStatistics(to: menu)
            addChannels24GHz(to: menu)
            addChannels5GHz(to: menu)
        }
        addIssues(to: menu)
        if !compact { addRecommendations(to: menu) }
        addActions(to: menu)
    }
}

// MARK: - Status Sections

private extension StatusMenuBuilder {
    func addHeader(to menu: NSMenu) {
        let quality = status.overallQuality
        let score = "(\(status.qualityScore)/100)"
        addText("\(AppConstants.appName) - \(qualityEmoji(for: quality)) \(quality.rawValue) \(score)", to: menu)
        menu.addItem(.separator())

        let emoji = status.interfaceType == .none ? "❌" : "📶"
        addText("\(emoji) \(status.interfaceType.rawValue): \(status.localIP ?? "Not Connected")", to: menu)
    }

    func addWiFiDetails(to menu: NSMenu) {
        guard let wifi = status.wifiInfo else { return }
        addSection("Wi-Fi Details", to: menu)

        let signal = signalEmoji(for: wifi.signalQuality)
        addText("   \(signal) \(wifi.ssid ?? "Unknown") (\(wifi.signalQuality.rawValue))", to: menu)
        addText("   Signal: \(wifi.rssi) dBm | Noise: \(wifi.noise) dBm | SNR: \(wifi.snr) dB", to: menu)
        addText("   Channel: \(wifi.channel) (\(wifi.channelBand), \(wifi.channelWidth) MHz)", to: menu)
        addText("   Speed: \(Int(wifi.transmitRate)) Mbps | \(wifi.phyMode)", to: menu)

        let security = wifi.security.contains("WPA3") ? "🔒" : (wifi.security.contains("WPA2") ? "🔐" : "⚠️")
        addText("   \(security) Security: \(wifi.security)", to: menu)
    }

    func addConnectivity(to menu: NSMenu) {
        addSection("Connectivity", to: menu)
        addText("\(mark(status.gatewayReachable)) Router: \(gatewayText)", to: menu)
        addText("\(mark(status.internetReachable)) Internet: \(internetText)", to: menu)

        let dns = status.dnsWorking ? "Working" + latencySuffix(status.dnsLatency) : "Failed"
        addText("\(mark(status.dnsWorking)) DNS: \(dns)", to: menu)

        if status.captivePortalDetected && !status.httpWorking {
            addText("🔐 HTTP: Captive Portal", to: menu)
        } else {
            addText("\(mark(status.httpWorking)) HTTP: \(status.httpWorking ? "Working" : "Failed")", to: menu)
        }
    }

    var gatewayText: String {
        guard let ip = status.gatewayIP else { return "No Gateway" }
        return (status.gatewayReachable ? "Reachable" : "Unreachable") + " (\(ip))"
            + latencySuffix(status.gatewayLatency)
    }

    var internetText: String {
        if status.captivePortalDetected { return "Captive Portal (login required)" }
        return status.internetReachable ? "Connected" + latencySuffix(status.internetLatency) : "No Connection"
    }

    func addSpeedTest(to menu: NSMenu) {
        addSection("Speed Test", to: menu)

        let test = status.speedTest
        switch test.status {
        case .notRun:
            addText("   No speed test run yet", to: menu)
        case .running:
            addText("   ⏳ Testing download speed...", to: menu)
        case .completed:
            let emojis = ["Excellent": "🚀", "Good": "✅", "Fair": "🟡", "Slow": "🟠"]
            let emoji = emojis[test.speedQuality] ?? "🔴"
            addText("   \(emoji) Download: \(test.downloadSpeedDescription) (\(test.speedQuality))", to: menu)
        case .failed:
            addText("   ❌ Speed test failed", to: menu)
        }
    }

    func addStatistics(to menu: NSMenu) {
        guard Preferences.shared.historyEnabled else { return }
        addSection("Statistics (24h)", to: menu)

        let uptime = HistoryStore.shared.getUptimePercentage(hours: 24)
        let emoji = uptime >= 99 ? "🟢" : (uptime >= 95 ? "🟡" : "🔴")
        addText("   \(emoji) Uptime: \(String(format: "%.1f", uptime))%", to: menu)

        let downtime = HistoryStore.shared.getTotalOutageTime(hours: 24)
        if downtime > 0 {
            addText("   ⏱ Total downtime: \(formatDuration(downtime))", to: menu)
        }

        let outages = HistoryStore.shared.getRecentOutages(limit: 3)
        guard !outages.isEmpty else { return }
        addText("   Recent outages:", to: menu)
        for outage in outages {
            let duration = outage.durationSeconds.map { formatDuration($0) } ?? "ongoing"
            addText("      • \(outage.affectedLayer): \(duration)", to: menu)
        }
    }

    func addIssues(to menu: NSMenu) {
        guard !status.issues.isEmpty else { return }
        addSection("Issues Detected", to: menu)

        for issue in status.issues.prefix(AppConstants.maxDisplayIssues) {
            let emoji: String
            switch issue.severity {
            case .critical: emoji = "🔴"
            case .warning: emoji = "🟡"
            case .info: emoji = "🔵"
            }
            addText("   \(emoji) \(issue.title)", to: menu)
        }
    }

    func addRecommendations(to menu: NSMenu) {
        guard !status.recommendations.isEmpty else { return }
        addSection("Recommendations", to: menu)

        for recommendation in status.recommendations.prefix(AppConstants.maxDisplayRecommendations) {
            addText("   💡 \(recommendation.title)", to: menu)
            for step in recommendation.steps.prefix(AppConstants.maxRecommendationSteps) {
                addText("      • \(step)", to: menu)
            }
        }
    }
}

// MARK: - Channel Analysis

private extension StatusMenuBuilder {
    func addChannels24GHz(to menu: NSMenu) {
        guard !status.channelAnalysis.isEmpty else { return }
        addSection("Channel Analysis (2.4 GHz)", to: menu)
        addChannels(status.channelAnalysis, recommended: status.recommendedChannel, to: menu)
    }

    func addChannels5GHz(to menu: NSMenu) {
        guard !status.channelAnalysis5GHz.isEmpty else { return }
        addSection("Channel Analysis (5 GHz)", to: menu)

        // There are many 5 GHz channels, so only show those that have networks or are recommended
        let relevant = status.channelAnalysis5GHz.filter { $0.networksOnChannel > 0 || $0.isRecommended }
        if relevant.isEmpty {
            addText("   🟢 All channels clear", to: menu)
        }
        addChannels(
            Array(relevant.prefix(AppConstants.maxDisplayChannels)),
            recommended: status.recommendedChannel5GHz,
            to: menu
        )
    }

    func addChannels(_ channels: [ChannelAnalysis], recommended: Int?, to menu: NSMenu) {
        for analysis in channels {
            let emoji = congestionEmoji(for: analysis.congestionLevel)
            var text = "   \(emoji) Ch \(analysis.channel): \(analysis.networksOnChannel) networks"
            if analysis.isRecommended {
                text += " ⭐"
            }
            if let wifi = status.wifiInfo, wifi.channel == analysis.channel, wifi.channelBand == analysis.band {
                text += " (current)"
            }
            addText(text, to: menu)
        }
        if let recommended = recommended {
            addText("   💡 Consider switching to channel \(recommended)", to: menu)
        }
    }
}

// MARK: - Actions

private extension StatusMenuBuilder {
    func addActions(to menu: NSMenu) {
        menu.addItem(.separator())
        addAction("Refresh Status", #selector(TooCheapFiApp.refreshStatus), to: menu, key: "r")
        if status.speedTest.status == .running {
            addText("Speed Test Running...", to: menu)
        } else {
            addAction("Run Speed Test", #selector(TooCheapFiApp.runSpeedTest), to: menu, key: "s")
        }

        menu.addItem(.separator())
        addSubmenu("Export Data", to: menu) { export in
            addAction("Export History to CSV...", #selector(TooCheapFiApp.exportHistory), to: export)
            addAction("Export Outages to CSV...", #selector(TooCheapFiApp.exportOutages), to: export)
        }
        addSubmenu("Settings", to: menu, fill: addSettings)

        menu.addItem(.separator())
        addAction("Quit", #selector(TooCheapFiApp.quitApp), to: menu, key: "q")
    }

    func addSettings(to menu: NSMenu) {
        let notifications = NotificationManager.shared.isEnabled
        addAction(
            notifications ? "✓ Notifications Enabled" : "  Notifications Disabled",
            #selector(TooCheapFiApp.toggleNotifications),
            to: menu
        )
        addAction(
            Preferences.shared.historyEnabled ? "✓ History Logging Enabled" : "  History Logging Disabled",
            #selector(TooCheapFiApp.toggleHistory),
            to: menu
        )
        menu.addItem(.separator())
        addAction("Open Config File...", #selector(TooCheapFiApp.openConfig), to: menu)
    }
}

// MARK: - Item Helpers

private extension StatusMenuBuilder {
    func mark(_ working: Bool) -> String { working ? "✅" : "❌" }

    func latencySuffix(_ latency: Double?) -> String {
        latency.map { " - \(Int($0))ms" } ?? ""
    }

    func addText(_ title: String, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    func addSection(_ title: String, to menu: NSMenu) {
        menu.addItem(.separator())
        addText(title, to: menu)
    }

    func addAction(_ title: String, _ action: Selector, to menu: NSMenu, key: String = "") {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        menu.addItem(item)
    }

    func addSubmenu(_ title: String, to menu: NSMenu, fill: (NSMenu) -> Void) {
        let submenu = NSMenu()
        fill(submenu)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        menu.addItem(item)
    }
}
