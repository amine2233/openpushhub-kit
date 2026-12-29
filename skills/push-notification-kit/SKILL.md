---
name: push-notification-kit
description: Integrate PushHub push notifications in an iOS / macOS SwiftUI app with PushNotificationKit (PushNotifications.shared singleton): xcconfig configuration (base URL, app id, client key pk_), permission, APNs token forwarding, identify / logout / unregister policy, sendTestNotification, notification taps, image Notification Service Extension, and testing with PushNotificationKitTesting fakes. Use for anything about push notifications, APNs tokens, PushHub, device registration or notification taps in an app using this package.
---

# PushNotificationKit

Client SDK of PushHub. One singleton, `PushNotifications.shared`, configured once. Read
`references/api.md` for signatures and `references/testing.md` for tests.

## Rules that matter

- **Only the client key (`pk_…`) goes in the app.** The server key (`sk_…`) stays on the backend, which
  sends pushes (`POST /v1/pushes`). The SDK throws `serverKeyNotAllowed` if given an `sk_` key. Never put a
  server key in Info.plist, an xcconfig, the repo or a test.
- **Configure exactly once, at launch, before the first scene** (`App.init`). Second call: assertion in
  DEBUG, ignored in release. Before configure, async calls throw `.notConfigured` (no crash).
- Registration is **anonymous first**; attach the user after login with `identify(userId:)` (opaque id,
  not an email). `logout()` detaches it: the device **still receives app-wide pushes**. `unregister()` =
  no pushes at all, and later tokens are ignored until `resumeRegistration()`.
- Do not call `register(deviceToken:)` yourself when using `PushNotificationsAppDelegate`: it forwards the
  token. Calling it at every launch is fine anyway (deduplicated for 24 h).

## Integration steps

1. PushHub admin: create the app with the bundle id; note app id + client key.
2. Target capabilities: Push Notifications (`aps-environment` development for Debug, production for
   Release), Background Modes ▸ Remote notifications.
3. xcconfig (`//` starts a comment: write `https:/$()/host`):
   ```text
   PUSHHUB_BASE_URL = https:/$()/pushhub.example.com:8445
   PUSHHUB_APP_ID = <uuid>
   PUSHHUB_CLIENT_KEY = pk_...
   #include? "PushHub.local.xcconfig"   // git-ignored real values
   ```
   Info.plist: `PushHubBaseURL = $(PUSHHUB_BASE_URL)`, `PushHubAppID = $(PUSHHUB_APP_ID)`,
   `PushHubClientKey = $(PUSHHUB_CLIENT_KEY)`.
4. App:
   ```swift
   import PushNotificationKit

   @main
   struct MyApp: App {
       @UIApplicationDelegateAdaptor(PushNotificationsAppDelegate.self) private var appDelegate
       init() { try? PushNotifications.configure() }
       var body: some Scene { WindowGroup { RootView() } }
   }
   ```
5. Permission (from an onboarding step, not at launch):
   `try await PushNotifications.shared.requestAuthorization()` — asks, then requests the APNs token.
6. Auth flow: `identify(userId:)` after login, `logout()` after logout.
7. Taps: `for await payload in PushNotifications.shared.notifications { … payload.data["orderId"] … }`
   in a long-lived `.task` (root view or router). Cold-launch taps are buffered for the first subscriber.
8. Images: extension target with `final class NotificationService: PushNotificationServiceExtension {}`
   (product `PushNotificationServiceExtensionKit`).
9. Self-test button: `let result = try await PushNotifications.shared.sendTestNotification()`; show
   `result.isAccepted`, `result.reason`, `result.httpStatus`. Catch `.rateLimited(retryAfter:)` (1 per
   10 s) and `.notRegistered`.

## Clean architecture / Redux

Keep `PushNotifications.shared` at the composition root. Features depend on a small protocol of their own
(for example `PushRegistering` with `identify`/`logout`), implemented by an adapter that calls the
singleton, so feature tests use a stub. In ReduxKit, call the singleton from a middleware on
`.loggedIn` / `.loggedOut` actions and turn `notifications` into actions in a long-running effect.

## Diagnosing a test push

| `reason` | Meaning |
| --- | --- |
| none, `isAccepted` | APNs accepted it (display still depends on the user's settings / Focus) |
| `BadDeviceToken` | sandbox token sent to production or the reverse (check `apnsEnvironment`), or a fake token |
| `DeviceTokenNotForTopic` | PushHub app's iOS bundle id ≠ the app's bundle id |
| `TopicDisallowed` / `InvalidProviderToken` | PushHub's APNs key / team id problem (admin side) |
| push error `no active device` | the device was unregistered or became invalid: register again |
