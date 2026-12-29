#if canImport(UserNotifications)
import Foundation
import PushNotificationCore
import Synchronization
import UserNotifications

/// The `UNUserNotificationCenter` delegate installed by `PushNotifications.configure(_:)`.
///
/// - Foreground notifications are shown with ``presentationOptions`` (banner, list, sound, badge by
///   default) and published on `PushNotifications.shared.foregroundNotifications`.
/// - Taps are published on `PushNotifications.shared.notifications`.
///
/// An app with its own delegate passes `installsNotificationCenterDelegate: false` and forwards
/// `PushNotificationPayload(response:)` to `PushNotifications.shared.handleOpenedNotification(_:)`.
public final class PushNotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    /// The shared delegate (`UNUserNotificationCenter.delegate` is weak: this keeps it alive).
    public static let shared = PushNotificationCenterDelegate()

    private let options = Mutex<UNNotificationPresentationOptions>([.banner, .list, .sound, .badge])
    private let notifications: PushNotifications

    init(notifications: PushNotifications = .shared) {
        self.notifications = notifications
    }

    /// How notifications are presented while the app is in the foreground. `[]` hides them.
    public var presentationOptions: UNNotificationPresentationOptions {
        get { options.withLock { $0 } }
        set { options.withLock { $0 = newValue } }
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        notifications.handleForegroundNotification(PushNotificationPayload(notification: notification))
        completionHandler(presentationOptions)
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        notifications.handleOpenedNotification(PushNotificationPayload(response: response))
        completionHandler()
    }
}
#endif
