#if canImport(UserNotifications)
import Foundation
import PushNotificationCore

#if canImport(UIKit)
import UIKit

/// An application delegate forwarding APNs registration to ``PushNotifications/shared``, for SwiftUI:
///
/// ```swift
/// @main
/// struct MyApp: App {
///     @UIApplicationDelegateAdaptor(PushNotificationsAppDelegate.self) private var appDelegate
///     init() { try? PushNotifications.configure() }
/// }
/// ```
///
/// It forwards the token (``PushNotifications/handleDeviceToken(_:)``), APNs failures
/// (``PushNotifications/handleRegistrationFailure(_:)``) and background notifications
/// (``PushNotifications/handleBackgroundNotification(_:timeout:)``, which calls the completion handler with
/// the result of ``PushNotifications/onBackgroundNotification(_:)``). Subclass it to add your own delegate
/// methods (call `super` for the forwarded ones), or call those methods from your own delegate.
@MainActor
open class PushNotificationsAppDelegate: NSObject, UIApplicationDelegate {
    open func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        PushNotifications.shared.handleDeviceToken(deviceToken)
    }

    open func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: any Error
    ) {
        PushNotifications.shared.handleRegistrationFailure(error)
    }

    /// Forwards a background notification and calls `completionHandler` with the handler's result (at most
    /// ``PushNotifications/backgroundHandlingTimeout`` later).
    open func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        let payload = PushNotificationPayload(userInfo: userInfo)
        Task { @MainActor in
            let result = await PushNotifications.shared.handleBackgroundNotification(payload)
            completionHandler(UIBackgroundFetchResult(result))
        }
    }
}

extension UIBackgroundFetchResult {
    /// The UIKit value of a ``PushBackgroundFetchResult``.
    public init(_ result: PushBackgroundFetchResult) {
        switch result {
        case .newData: self = .newData
        case .noData: self = .noData
        case .failed: self = .failed
        }
    }
}

#elseif canImport(AppKit)
import AppKit

/// An application delegate forwarding APNs registration and background notifications to
/// ``PushNotifications/shared``, for SwiftUI
/// (`@NSApplicationDelegateAdaptor(PushNotificationsAppDelegate.self)`).
@MainActor
open class PushNotificationsAppDelegate: NSObject, NSApplicationDelegate {
    open func application(
        _ application: NSApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        PushNotifications.shared.handleDeviceToken(deviceToken)
    }

    open func application(
        _ application: NSApplication,
        didFailToRegisterForRemoteNotificationsWithError error: any Error
    ) {
        PushNotifications.shared.handleRegistrationFailure(error)
    }

    /// Forwards a remote notification delivered to the app (macOS has no completion handler).
    open func application(
        _ application: NSApplication,
        didReceiveRemoteNotification userInfo: [String: Any]
    ) {
        let payload = PushNotificationPayload(userInfo: userInfo)
        Task {
            await PushNotifications.shared.handleBackgroundNotification(payload)
        }
    }
}
#endif
#endif
