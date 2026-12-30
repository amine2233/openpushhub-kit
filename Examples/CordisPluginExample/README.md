# CordisPluginExample: push notifications as a Cordis plugin

How a Swift backend composed with [Cordis](https://github.com/amine2233/swift-cordis) wraps
`PushNotificationServerKit` in its own plugin. Plain Swift, no web framework: the same plugin drops into
a Vapor or Hummingbird app (see [Vapor](#vapor) below).

## Layout

```text
Sources/
  AppPushes/                 ImageReadyPush: the Codable payload shared with the iOS app (Foundation only)
  NotificationsDomain/       the NotificationSender port, DisabledNotificationSender, the ImageReadyNotifier use case
  NotificationsOpenPushHub/  OpenPushHubNotificationSender: the port over OpenPushHubServerAPIClient
  NotificationsComposition/  Cordis: NotificationSenderKey, PushNotificationsPlugin, ImageNotificationsPlugin, the kernel
  PushDemo/                  push-demo: boots the kernel, sends an alert and a silent push to a user
Tests/
  NotificationsCompositionTests/  plugin enabled / disabled / misconfigured, runtime toggle, shutdown drain, errors
  AppPushesTests/                 payload round trip: backend encoding → APNs userInfo → app decoding
```

Dependencies point inwards: the use case only knows the `NotificationSender` port; only the adapter knows
the kit; only the composition target knows Cordis.

```text
root
 ├─ ImageNotificationsPlugin  → ImageReadyNotifierKey   requires NotificationSenderKey
 └─ PushNotificationsPlugin   → NotificationSenderKey   OpenPushHub sender, or the disabled one
```

## The plugin

`PushNotificationsPlugin` is a `ServicePlugin` providing `any NotificationSender` under
`NotificationSenderKey`:

- **Feature flag**: `PUSH_NOTIFICATIONS_ENABLED` (`true`, `1`, `yes`, `on`). Off (the default) → it
  provides `DisabledNotificationSender`: every call answers `.skipped`, nothing leaves the process, no
  OpenPushHub configuration is needed (local development, CI, a staging environment without APNs).
- **Configuration**: on → it reads `OPENPUSHHUB_BASE_URL`, `OPENPUSHHUB_APP_ID` and
  `OPENPUSHHUB_SERVER_KEY` from its config's environment. An invalid configuration makes the plugin
  **fail**: nothing is provided, the dependents stay pending and the kernel's boot throws
  `NotificationsBootError`. Pushes are never dropped silently because a variable is missing.
- **Shutdown**: unloading the plugin (kernel shutdown, `dispose()`, or `update` with a new config)
  withdraws the sender first, so dependents stop, then waits for the sends in flight. A sender still
  referenced somewhere refuses new pushes with `.shutDown`.
- **Hot reconfiguration**: `await kernel.push.update(newConfig)` swaps the sender, and Cordis restarts
  `ImageNotificationsPlugin` with the new one: toggle the flag or rotate the key without a restart.
- **Tests**: `Config.makeClient` builds the kit client; tests return a `FakeOpenPushHubServerClient`
  (PushNotificationKitTesting).

```swift
let kernel = try await NotificationsKernel.boot(push: .fromEnvironment())
let notifications = try await kernel.imageNotifications()
try await notifications.imageReady(image, owner: "u-123")   // alert, ImageReadyPush as data
try await notifications.prefetch(image, owner: "u-123")     // silent push, same payload
await kernel.shutdown()
```

## The shared payload

`ImageReadyPush` lives in `AppPushes`, a Foundation-only module that the iOS app depends on too. The
backend sends it as the push's data; the app decodes it from the notification:

```swift
// iOS app (PushNotificationKit)
for await tap in PushNotifications.shared.notifications {
    if let ready = try? tap.decode(ImageReadyPush.self) { router.openImage(ready.imageID) }
}
PushNotifications.shared.onBackgroundNotification { payload in
    guard let ready = try? payload.decode(ImageReadyPush.self) else { return .noData }
    return await images.prefetch(ready.imageURL) ? .newData : .noData
}
```

Its `kind` member is a discriminator: decoding another push type as `ImageReadyPush` fails, so the app can
try its types in turn. `AppPushesTests` runs the full path with the kit's own types.

## Build, test, run

From this directory (Linux or macOS 15+, Swift 6.1+, required by Cordis):

```bash
swift build
swift test

swift run push-demo u-123                       # flag off: "skipped (push notifications are disabled)"
PUSH_NOTIFICATIONS_ENABLED=true swift run push-demo u-123 --env-file ~/secrets/my-app.env
```

Exit codes of `push-demo`: 0 ok, 1 refused, 64 usage, 69 OpenPushHub unreachable or rate limited,
78 configuration.

The package depends on the kit by local path (`.package(path: "../..")`) to build against this checkout.
In your project, use `.package(url: "https://github.com/amine2233/openpushhub-kit.git", from: "1.0.0")`.
Cordis is a dependency of this example only: the kit itself has no dependency.

## Vapor

The kernel lives on `CordisActor`; Vapor handlers run elsewhere. Boot it in `configure`, keep the
`Sendable` use case where handlers can reach it, shut it down with the app:

```swift
let kernel = try await NotificationsKernel.boot(push: .fromEnvironment())
app.storage[ImageNotificationsStorageKey.self] = try await kernel.imageNotifications()
app.lifecycle.use(KernelShutdown(kernel: kernel))   // a LifecycleHandler calling `await kernel.shutdown()`
```

If you toggle the plugin at runtime, publish the use case through a small holder instead of caching it: a
plugin that requires `ImageReadyNotifierKey` and, in `ctx.effect`, stores the current value in a
`Mutex`-backed holder (and clears it on teardown) keeps Vapor in sync with the graph.
