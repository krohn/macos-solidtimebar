import AppKit
import UserNotifications

/// macOS-Notifications über das UserNotifications-Framework. Ein Klick auf die
/// Notification öffnet ihren Link, ohne Link das Hauptpanel (`onClick`).
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onClick: (() -> Void)?
    /// Knopf „Timer stoppen“ in einer Notification mit `category: Notifier.stopCategory`
    var onStop: (() -> Void)?

    static let stopCategory = "stop"
    private static let stopAction = "stop"

    /// Ohne Bundle-ID (z. B. `swift run`) gibt es kein Notification Center –
    /// dann nur auf stdout loggen.
    private let center: UNUserNotificationCenter? =
        Bundle.main.bundleIdentifier != nil ? .current() : nil

    override init() {
        super.init()
        center?.delegate = self
        center?.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        center?.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.stopCategory,
                actions: [UNNotificationAction(identifier: Self.stopAction, title: "Timer stoppen")],
                intentIdentifiers: []
            ),
        ])
    }

    /// Zeigt eine Notification; `ping` spielt zusätzlich den „Ping“-Ton.
    /// `category`: z. B. `stopCategory` für den Knopf „Timer stoppen“.
    func notify(
        title: String, subtitle: String? = nil, body: String, ping: Bool = false, url: URL? = nil,
        category: String? = nil
    ) {
        if ping { NSSound(named: "Ping")?.play() }
        guard let center else {
            print("[Notification] \(title): \(body)")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        if let subtitle { content.subtitle = subtitle }
        content.body = body
        if let url { content.userInfo = ["url": url.absoluteString] }
        if let category { content.categoryIdentifier = category }
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // Auch anzeigen, wenn die App gerade „aktiv“ ist (Panel offen).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        // nur Web-Links öffnen (Release-Seite), keine anderen Schemata
        let link = (response.notification.request.content.userInfo["url"] as? String)
            .flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
        let action = response.actionIdentifier
        await MainActor.run {
            if action == Self.stopAction {
                onStop?()
            } else if action == UNNotificationDefaultActionIdentifier {
                if let link { NSWorkspace.shared.open(link) } else { onClick?() }
            }
        }
    }
}
