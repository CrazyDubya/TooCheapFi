import AppKit
import Foundation
import UserNotifications

/// Delivers user notifications for the events that `NotificationPolicy` selects
public class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    public static let shared = NotificationManager()

    private var policy = NotificationPolicy()

    /// Nil when running as a bare executable: the system notification center needs an app bundle
    /// and raises an exception without one.
    private let center: UNUserNotificationCenter?

    override public init() {
        center = Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil
        super.init()
        center?.delegate = self
        if center == nil {
            logWarning("Not running from an app bundle, notifications are unavailable")
        }
    }

    // MARK: - Permission

    public func requestPermission(completion: @escaping (Bool) -> Void) {
        guard let center = center else {
            completion(false)
            return
        }
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            DispatchQueue.main.async {
                if let error = error {
                    logError("Notification permission error: \(error)")
                }
                completion(granted)
            }
        }
    }

    public func checkPermission(completion: @escaping (Bool) -> Void) {
        guard let center = center else {
            completion(false)
            return
        }
        center.getNotificationSettings { settings in
            DispatchQueue.main.async {
                completion(settings.authorizationStatus == .authorized)
            }
        }
    }

    // MARK: - Notifications

    public func handleStatusChange(from oldStatus: NetworkStatus?, to newStatus: NetworkStatus) {
        // Always run the policy so that it keeps track of outages while notifications are off
        let events = policy.events(from: oldStatus, to: newStatus, preferences: Preferences.shared)
        guard isEnabled else { return }
        events.forEach(deliver)
    }

    private func deliver(_ event: NotificationEvent) {
        let content = UNMutableNotificationContent()

        switch event {
        case .outage(let reason):
            content.title = "Internet Disconnected"
            content.body = reason
            content.sound = .default
            content.categoryIdentifier = "OUTAGE"
        case .restored(let downtime):
            content.title = "Internet Restored"
            content.body = "Connection restored after \(formatDuration(downtime))"
            content.categoryIdentifier = "RESTORED"
        case .captivePortal(let url):
            content.title = "Login Required"
            content.body = "This network requires you to log in via a web browser"
            content.sound = .default
            content.categoryIdentifier = "CAPTIVE_PORTAL"
            if let url = url {
                content.userInfo = ["portalURL": url]
            }
        case let .signalDrop(from, to):
            content.title = "Wi-Fi Signal Weak"
            content.body = "Signal dropped from \(from) dBm to \(to) dBm. Consider moving closer to router."
            content.categoryIdentifier = "SIGNAL_WEAK"
        }

        center?.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // MARK: - Settings

    /// Turns notifications on or off, and remembers the choice
    public func setEnabled(_ enabled: Bool) {
        var prefs = Preferences.shared
        do {
            try prefs.update { $0.notificationsEnabled = enabled }
        } catch {
            logError("Failed to save preferences: \(error)")
        }
    }

    public var isEnabled: Bool {
        Preferences.shared.notificationsEnabled
    }

    // MARK: - UNUserNotificationCenterDelegate

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // Show notification even when app is in foreground
        completionHandler([.banner, .sound])
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        // Open the captive portal login page when its notification is clicked
        let userInfo = response.notification.request.content.userInfo
        if let portalURL = userInfo["portalURL"] as? String, let url = URL(string: portalURL) {
            NSWorkspace.shared.open(url)
        }
        completionHandler()
    }
}
