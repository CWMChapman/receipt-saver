import Foundation
import UserNotifications

/// Delegate of the notification center: shows reminders as banners in the foreground and
/// selects the receipt when one is tapped. Installed in the App's `init`, before launch
/// finishes, so a tap that cold-starts the app is delivered.
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate, Sendable {
    /// The center holds its delegate weakly, so keep it alive here.
    @MainActor static let shared = NotificationRouter()

    @MainActor
    static func install() {
        UNUserNotificationCenter.current().delegate = shared
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        // Extract the Sendable string before hopping to the main actor.
        guard let text = response.notification.request.content.userInfo["receiptID"] as? String,
              let id = UUID(uuidString: text) else { return }
        await MainActor.run {
            // A window consumes this when active; a deleted receipt shows "Receipt Not Found".
            AppModel.shared.requestedSelection = id
        }
    }
}
