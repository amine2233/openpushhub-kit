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
/// Subclass it to add your own delegate methods (call `super` for the two forwarded ones), or call
/// ``PushNotifications/handleDeviceToken(_:)`` / ``PushNotifications/handleRegistrationFailure(_:)``
/// from your own delegate.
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
}

#elseif canImport(AppKit)
import AppKit

/// An application delegate forwarding APNs registration to ``PushNotifications/shared``, for SwiftUI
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
}
#endif
#endif
