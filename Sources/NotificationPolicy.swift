import Foundation

/// Something worth telling the user about
enum NotificationEvent: Equatable {
    case outage(reason: String)
    case restored(downtime: TimeInterval)
    case captivePortal(url: String?)
    case signalDrop(from: Int, to: Int)
}

/// Decides when to notify, based on the user's preferences.
/// Kept apart from `NotificationManager` so it can be tested without the notification system.
struct NotificationPolicy {
    private static let signalDropCooldown: TimeInterval = 30

    private let timeProvider: TimeProvider
    private var outageStart: Date?
    private var outageNotified = false
    private var lastSignalDrop: Date?

    init(timeProvider: TimeProvider = SystemTimeProvider()) {
        self.timeProvider = timeProvider
    }

    /// Call once per status check
    mutating func events(
        from oldStatus: NetworkStatus?,
        to newStatus: NetworkStatus,
        preferences: Preferences
    ) -> [NotificationEvent] {
        var events: [NotificationEvent] = []

        if newStatus.captivePortalDetected {
            // Needing to log in is not an outage, so it gets its own message
            if oldStatus?.captivePortalDetected != true {
                events.append(.captivePortal(url: newStatus.captivePortalURL))
            }
        } else if let event = outageEvent(newStatus, preferences) {
            events.append(event)
        }

        if preferences.notifyOnSignalDrop, let event = signalDropEvent(from: oldStatus, to: newStatus) {
            events.append(event)
        }
        return events
    }

    private mutating func outageEvent(_ status: NetworkStatus, _ preferences: Preferences) -> NotificationEvent? {
        let now = timeProvider.now

        guard !status.isFullyConnected else {
            defer {
                outageStart = nil
                outageNotified = false
            }
            // Only report recovery from outages that lasted long enough to be reported
            guard outageNotified, preferences.notifyOnRestore, let start = outageStart else { return nil }
            return .restored(downtime: now.timeIntervalSince(start))
        }

        let start = outageStart ?? now
        outageStart = start
        guard !outageNotified, now.timeIntervalSince(start) >= Double(preferences.outageThresholdSeconds) else {
            return nil
        }
        outageNotified = true
        return preferences.notifyOnOutage ? .outage(reason: reason(for: status)) : nil
    }

    private mutating func signalDropEvent(
        from oldStatus: NetworkStatus?,
        to newStatus: NetworkStatus
    ) -> NotificationEvent? {
        guard let old = oldStatus?.wifiInfo, let new = newStatus.wifiInfo,
              [.good, .excellent].contains(old.signalQuality),
              [.weak, .veryWeak].contains(new.signalQuality) else {
            return nil
        }
        let now = timeProvider.now
        if let last = lastSignalDrop, now.timeIntervalSince(last) < NotificationPolicy.signalDropCooldown {
            return nil
        }
        lastSignalDrop = now
        return .signalDrop(from: old.rssi, to: new.rssi)
    }

    private func reason(for status: NetworkStatus) -> String {
        if status.interfaceType == .none { return "No network connection detected" }
        if !status.gatewayReachable { return "Cannot reach your router. Check if it's powered on." }
        if !status.internetReachable { return "Router works but no internet. ISP may be down." }
        if !status.dnsWorking { return "Internet works but DNS is failing." }
        return "Connection issues detected"
    }
}
