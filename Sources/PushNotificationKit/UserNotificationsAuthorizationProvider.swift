#if canImport(UserNotifications)
import Foundation
import PushNotificationCore
import UserNotifications
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// ``PushAuthorizationProviding`` with `UNUserNotificationCenter` and `UIApplication` / `NSApplication`.
public struct UserNotificationsAuthorizationProvider: PushAuthorizationProviding {
    /// Creates the provider.
    public init() {}

    public func requestAuthorization(options: PushAuthorizationOptions) async throws -> Bool {
        try await UNUserNotificationCenter.current()
            .requestAuthorization(options: options.userNotificationsOptions)
    }

    public func authorizationStatus() async -> PushAuthorizationStatus {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return PushAuthorizationStatus(status)
    }

    public func registerForRemoteNotifications() async {
        await MainActor.run {
#if canImport(UIKit)
            UIApplication.shared.registerForRemoteNotifications()
#elseif canImport(AppKit)
            NSApplication.shared.registerForRemoteNotifications()
#endif
        }
    }
}

extension PushAuthorizationOptions {
    /// The matching `UNAuthorizationOptions`.
    public var userNotificationsOptions: UNAuthorizationOptions {
        var options: UNAuthorizationOptions = []
        if contains(.badge) { options.insert(.badge) }
        if contains(.sound) { options.insert(.sound) }
        if contains(.alert) { options.insert(.alert) }
        if contains(.carPlay) { options.insert(.carPlay) }
        if contains(.criticalAlert) { options.insert(.criticalAlert) }
        if contains(.providesAppNotificationSettings) { options.insert(.providesAppNotificationSettings) }
        if contains(.provisional) { options.insert(.provisional) }
        return options
    }
}

extension PushAuthorizationStatus {
    /// Converts a `UNAuthorizationStatus`.
    public init(_ status: UNAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notDetermined
        case .denied: self = .denied
        case .authorized: self = .authorized
        case .provisional: self = .provisional
#if os(iOS)
        case .ephemeral: self = .ephemeral
#endif
        @unknown default: self = .denied
        }
    }
}

extension PushNotificationPayload {
    /// Decodes a delivered notification (foreground presentation).
    public init(notification: UNNotification) {
        self.init(
            userInfo: notification.request.content.userInfo,
            notificationID: notification.request.identifier
        )
    }

    /// Decodes the notification the user tapped or acted on.
    public init(response: UNNotificationResponse) {
        self.init(
            userInfo: response.notification.request.content.userInfo,
            actionIdentifier: response.actionIdentifier,
            notificationID: response.notification.request.identifier
        )
    }
}
#endif
