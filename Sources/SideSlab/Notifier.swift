import AppKit
@preconcurrency import UserNotifications

@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    /// macOS asks for permission the first time there's something to say.
    static func post(_ title: String, _ body: String, link: String? = nil, quiet: Bool? = nil) {
        let quiet = quiet ?? Quiet.isOn
        let center = UNUserNotificationCenter.current()
        center.delegate = shared
        center.requestAuthorization(options: [.alert, .sound]) { allowed, _ in
            guard allowed else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            // Quiet ones wait in Notification Center without a banner.
            if quiet { content.interruptionLevel = .passive } else { content.sound = .default }
            if let link { content.userInfo = ["link": link] }
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    static func explain(_ title: String, _ body: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = body
        alert.runModal()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.content.sound == nil ? [.list] : [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let link = response.notification.request.content.userInfo["link"] as? String else { return }
        await MainActor.run { Links.github(link) }
    }
}

enum Links {
    /// Opens a link from GitHub's replies, as long as it really points at GitHub.
    @MainActor static func github(_ text: String?) {
        guard let text, let url = URL(string: text), url.scheme == "https", url.host() == "github.com" else { return }
        NSWorkspace.shared.open(url)
    }
}
