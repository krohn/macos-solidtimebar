import AppKit
import UserNotifications

/// macOS-Notifications über das UserNotifications-Framework. Ein Klick auf die
/// Notification öffnet das Menubar-Menü (`onClick`).
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onClick: (() -> Void)?

    /// Ohne Bundle-ID (z. B. `swift run`) gibt es kein Notification Center –
    /// dann nur auf stdout loggen.
    private let center: UNUserNotificationCenter? =
        Bundle.main.bundleIdentifier != nil ? .current() : nil

    override init() {
        super.init()
        center?.delegate = self
        center?.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Zeigt eine Notification; `ping` spielt zusätzlich den „Ping“-Ton.
    func notify(title: String, subtitle: String? = nil, body: String, ping: Bool = false) {
        if ping { NSSound(named: "Ping")?.play() }
        guard let center else {
            print("[Notification] \(title): \(body)")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        if let subtitle { content.subtitle = subtitle }
        content.body = body
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // Auch anzeigen, wenn die App gerade „aktiv“ ist (Menü offen).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        await MainActor.run { onClick?() }
    }
}
