# ``PushNotificationKit``

OpenPushHub push notifications for iOS and macOS apps: configure once, ask for permission, attach the user,
test, and react to taps.

## Overview

```swift
@main
struct MyApp: App {
    @UIApplicationDelegateAdaptor(PushNotificationsAppDelegate.self) private var appDelegate

    init() { try? PushNotifications.configure() }   // Info.plist: OpenPushHubBaseURL, OpenPushHubAppID, OpenPushHubClientKey

    var body: some Scene { WindowGroup { ContentView() } }
}
```

- `PushNotifications.configure()` / `configure(_:options:)` build the platform dependencies, including
  ``UserNotificationsAuthorizationProvider``, and install ``PushNotificationCenterDelegate``.
- ``PushNotificationsAppDelegate`` forwards the APNs token, registration failures and background (silent)
  notifications, see <doc:SilentNotifications>.
- `PushNotifications.shared.requestAuthorization()` asks for permission and then for an APNs token.
- `PushNotifications.shared.notifications` streams taps; `foregroundNotifications` streams notifications
  received while the app is open; `payload.decode(MyPush.self)` reads the `Codable` data the backend sent.

Only the client key (`pk_…`) ships in the app. The server key (`sk_…`) stays on your backend, which sends
pushes with `POST /v1/pushes`, for example with PushNotificationServerKit or `pushctl`
([openpushhub-cli](https://github.com/amine2233/openpushhub-cli)).

## Topics

### Articles

- <doc:Integration>
- <doc:SilentNotifications>

### Configuration

- ``PushNotificationOptions``

### Platform adapters

- ``PushNotificationsAppDelegate``
- ``PushNotificationCenterDelegate``
- ``UserNotificationsAuthorizationProvider``
