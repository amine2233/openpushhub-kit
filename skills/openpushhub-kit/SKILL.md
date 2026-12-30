---
name: openpushhub-kit
description: Integrate OpenPushHub push notifications end to end with the openpushhub-kit package. App side (iOS / macOS SwiftUI, PushNotificationKit, PushNotifications.shared singleton) - xcconfig configuration (base URL, app id, client key pk_), permission, APNs token forwarding, identify / logout / unregister policy, sendTestNotification, taps, silent background pushes (onBackgroundNotification), typed Codable payloads (payload.decode), image Notification Service Extension. Backend side (any Swift server, Vapor, Linux) - PushNotificationServerKit (OpenPushHubServerClient with the server key sk_, send / sendToAll / sendSilent / status / waitUntilFinished / cancel) and the pushctl CLI (separate package openpushhub-cli). Testing with PushNotificationKitTesting fakes. Use for anything about push notifications, APNs tokens, OpenPushHub, device registration, sending pushes from a backend or a script, or notification taps.
---

# PushNotificationKit

OpenPushHub SDKs for both sides. **App**: one singleton, `PushNotifications.shared`, configured once (product
`PushNotificationKit`). **Backend**: `OpenPushHubServerClient` (product `PushNotificationServerKit`, Linux,
no third-party dependency) or the `pushctl` CLI (separate package
[openpushhub-cli](https://github.com/amine2233/openpushhub-cli), built on the server SDK; the kit itself has
no `swift-argument-parser` dependency). Both share the types of `PushNotificationShared`
(`PushMessage`, `PushTarget`, `PushNotificationPayload`, `PushPayloadValue`). Read `references/api.md`
(app), `references/server.md` (backend, CLI) and `references/testing.md` (tests).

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
- **Backend**: the server key comes from the environment / a secret store
  (`OpenPushHubServerConfiguration.fromEnvironment()`: `OPENPUSHHUB_BASE_URL`, `OPENPUSHHUB_APP_ID`,
  `OPENPUSHHUB_SERVER_KEY`). It is never logged (`sk_****abcd`); a `pk_` key is refused. With `pushctl` it is
  never a flag value (env, `--env-file`, or `--server-key-stdin`).
- **Typed payloads**: put the `Codable` push types in a module both the app and the backend depend on;
  backend `send(_:toUsers:data:)`, app `payload.decode(T.self)`. Keys `aps` / `image-url` are reserved,
  4 KB max.
- **A send is not retried after a timeout / 5xx** (OpenPushHub does not deduplicate `Idempotency-Key` yet): do
  not wrap `send` in your own blind retry loop; check `status(of:)` first.
- **Silent pushes** are best effort (throttled ~2-3/h, none after force-quit, need Background Modes ▸ Remote
  notifications). Set `onBackgroundNotification` in `App.init`; never use them for what the user must see.

## Integration steps

1. OpenPushHub admin: create the app with the bundle id; note app id + client key.
2. Target capabilities: Push Notifications (`aps-environment` development for Debug, production for
   Release), Background Modes ▸ Remote notifications.
3. xcconfig (`//` starts a comment: write `https:/$()/host`):
   ```text
   OPENPUSHHUB_BASE_URL = https:/$()/openpushhub.example.com:8445
   OPENPUSHHUB_APP_ID = <uuid>
   OPENPUSHHUB_CLIENT_KEY = pk_...
   #include? "OpenPushHub.local.xcconfig"   // git-ignored real values
   ```
   Info.plist: `OpenPushHubBaseURL = $(OPENPUSHHUB_BASE_URL)`, `OpenPushHubAppID = $(OPENPUSHHUB_APP_ID)`,
   `OpenPushHubClientKey = $(OPENPUSHHUB_CLIENT_KEY)`.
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
9. Typed taps: `if let chat = try? payload.decode(ChatMessagePush.self) { … }` (the type the backend sent).
10. Silent pushes: in `App.init`, `PushNotifications.shared.onBackgroundNotification { payload in … return .newData }`
    (the SDK calls the completion handler, 25 s max); UI can follow `backgroundNotifications`. Silent
    self-test: `sendTestNotification(background: true, data: ["kind": .string("refresh")])`.
11. Self-test button: `let result = try await PushNotifications.shared.sendTestNotification()`; show
   `result.isAccepted`, `result.reason`, `result.httpStatus`. Catch `.rateLimited(retryAfter:)` (1 per
   10 s) and `.notRegistered`.

## Backend in three lines

```swift
import PushNotificationServerKit
let openPushHub = try OpenPushHubServerClient(configuration: .fromEnvironment())
try await openPushHub.send(.alert(title: "New message", body: text), toUsers: [recipientID], data: ChatMessagePush(...))
```

Vapor: store it in `app.storage` typed as `any OpenPushHubServerAPIClient` (`app.openPushHub`, `req.openPushHub`), so tests
inject `FakeOpenPushHubServerClient`. Scripts / ops: `pushctl send --env-file app.env --user u-1 --title Hi --wait`
(exit 0 completed, 3 failed, 77 bad key…). Other languages: plain HTTP `POST /v1/pushes` with
`Authorization: Bearer sk_…`, or a client generated from OpenPushHub's `openapi.json`.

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
| `DeviceTokenNotForTopic` | OpenPushHub app's iOS bundle id ≠ the app's bundle id |
| `TopicDisallowed` / `InvalidProviderToken` | OpenPushHub's APNs key / team id problem (admin side) |
| push error `no active device` | the device was unregistered or became invalid: register again |
