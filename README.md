# Push Notification Kit

The iOS / macOS client SDK of [PushHub](https://github.com/amine2233/pushhub): registers the APNs token,
attaches the logged-in user, sends a self-test and surfaces notification taps, through one singleton.

## Platform Requirements

- iOS 18+ / macOS 15+
- Swift 6.0 (strict concurrency)

## Installation

Add this package to your Package.swift as dependency and to your target.

```swift
dependencies: [
    .package(
        url: "https://gitlab.com/intech-consulting-app/swift-packages/push-notification-kit.git",
        from: "1.0.0"
    )
],
targets: [
    .target(name: "App", dependencies: [
        .product(name: "PushNotificationKit", package: "push-notification-kit"),
    ]),
    .target(name: "NotificationService", dependencies: [
        .product(name: "PushNotificationServiceExtensionKit", package: "push-notification-kit"),
    ]),
    .testTarget(name: "AppTests", dependencies: [
        .product(name: "PushNotificationKitTesting", package: "push-notification-kit"),
    ]),
]
```

Import in your code

```swift
import PushNotificationKit
```

## Products

| Product | What it holds | Imports UIKit / UserNotifications |
| --- | --- | --- |
| `PushNotificationCore` | `PushNotifications` singleton, configuration, `PushNotificationService`, PushHub HTTP client, `PushTokenStore`, models, errors | no (builds on Linux) |
| `PushNotificationKit` | `configure()` with platform defaults, permission, `PushNotificationsAppDelegate`, `UNUserNotificationCenter` delegate | yes |
| `PushNotificationServiceExtensionKit` | `PushNotificationServiceExtension`: attaches the `image-url` image | UserNotifications |
| `PushNotificationKitTesting` | Fakes of every protocol, fixtures, `resetForTesting()` | no |

`import PushNotificationKit` re-exports `PushNotificationCore`. Keep `PushNotificationKitTesting` in test
targets only.

## Configuration

The app sets exactly three values, best per build configuration through an xcconfig file:

| Info.plist key | Meaning | Example |
| --- | --- | --- |
| `PushHubBaseURL` | Base URL of PushHub's **public** API (the `/v1` listener) | `https://pushhub.example.com:8445` |
| `PushHubAppID` | The PushHub app UUID (admin, Apps) | `838AFBB7-…` |
| `PushHubClientKey` | The app's **client key** | `pk_…` |

```text
// Config/PushHub.xcconfig   (`//` starts a comment in an xcconfig: write https:/$()/host)
PUSHHUB_BASE_URL = https:/$()/pushhub.example.com:8445
PUSHHUB_APP_ID = 838AFBB7-0045-4D85-9BBA-5FF938009546
PUSHHUB_CLIENT_KEY = pk_...
```

```xml
<key>PushHubBaseURL</key>   <string>$(PUSHHUB_BASE_URL)</string>
<key>PushHubAppID</key>     <string>$(PUSHHUB_APP_ID)</string>
<key>PushHubClientKey</key> <string>$(PUSHHUB_CLIENT_KEY)</string>
```

Or in code: `try PushNotificationConfiguration(baseURL:appID:clientKey:)`. Validation: `https` only
(`http` is accepted for `localhost` / `127.0.0.1` in DEBUG builds), the app id must be a UUID, the key must
start with `pk_`.

> **The server key (`sk_…`) stays on your backend.** It can send pushes to every device of the app. The SDK
> refuses it (`serverKeyNotAllowed`: "the server key must never ship in an app") and only calls the
> client-key endpoints. Every request carries `X-PushHub-Client-Key` and `X-PushHub-App-Id`.

## Usage

```swift
import PushNotificationKit
import SwiftUI

@main
struct MyApp: App {
    @UIApplicationDelegateAdaptor(PushNotificationsAppDelegate.self) private var appDelegate

    init() { try? PushNotifications.configure() }            // once, reads Info.plist

    var body: some Scene { WindowGroup { ContentView() } }
}

// Anywhere:
try await PushNotifications.shared.requestAuthorization()     // asks, then registers with APNs
try await PushNotifications.shared.identify(userId: "u-123")  // after login
try await PushNotifications.shared.logout()                   // after logout
let result = try await PushNotifications.shared.sendTestNotification()
for await tap in PushNotifications.shared.notifications { route(tap.data) }
```

### Singleton rules

- `configure` exactly once at launch. A second call is an `assertionFailure` in DEBUG and ignored in release
  (the first configuration stays).
- Before `configure`, every async method throws `PushNotificationError.notConfigured`: it never crashes.
- `PushNotifications` is `Sendable`; call it from any task. It is a thin facade over the protocol-based
  `PushNotificationService`, built from injected `PushNotificationDependencies`
  (`PushNotifications.configure(_:dependencies:)` to swap the store, the client, the logger…).

### Device and user policy

| Call | Effect on PushHub |
| --- | --- |
| `register(deviceToken:)` (done by `PushNotificationsAppDelegate`) | `POST /v1/devices`, anonymous or with the current user. Skipped when nothing changed in the last 24 h. |
| `identify(userId:)` | `PATCH /v1/devices/{token}` `{"userId": "u-123"}`. No token yet: saved and sent with the registration. |
| `logout()` | `PATCH` `{"userId": null}`. **The device keeps receiving app-wide pushes.** |
| `unregister()` | `DELETE /v1/devices/{token}`: no pushes at all, and later tokens are not sent until `resumeRegistration()`. |
| `sendTestNotification(title:body:)` | `POST /v1/devices/{token}/test`, synchronous: returns `PushTestResult` (push id, delivery `sent` / `failed` / `invalidToken`, APNs reason, HTTP status). 1 per device per 10 s → `rateLimited(retryAfter:)`. |

When `PATCH` answers `not_found` (token unknown) or `conflict` (device unregistered / invalid), the SDK
registers again with the user. The user id and the last registration are persisted (`UserDefaults`), so
they survive relaunches and follow a new APNs token. Transient failures (offline, 5xx, 429 on
registration) are retried with exponential backoff, honouring `Retry-After`.

The APNs environment is read from the embedded provisioning profile (`aps-environment`), `sandbox` on the
simulator, else `sandbox` in DEBUG / `production` in release; force it with
`PushNotificationConfiguration.apnsEnvironment` or the `PushHubAPNsEnvironment` Info.plist key.

### Notifications

- `notifications`: taps (payload with `title`, `body`, `data` = PushHub's custom keys, `imageURL`,
  `actionIdentifier`). A tap that launched the app is buffered until the first subscriber.
- `foregroundNotifications`: received while the app is open, shown with `[.banner, .list, .sound, .badge]`
  (`PushNotificationOptions(foregroundPresentationOptions:)`).
- `registrationEvents`: outcome of each forwarded token, APNs failures.

Images: add a Notification Service Extension whose principal class is
`final class NotificationService: PushNotificationServiceExtension {}`.

## Sample app and testing on a real iPhone

`Examples/PushNotificationSample` is a complete app (app + Notification Service Extension) using the
PushHub app `sample-app` (bundle id `fr.intech-consulting.sample-app.push-notification`).

1. Copy `Config/PushHub.local.xcconfig.example` to `Config/PushHub.local.xcconfig` (git-ignored) and fill in
   the base URL, app id and **client** key from the PushHub admin.
2. On the Mac, sign in to Xcode with the team account (Settings ▸ Accounts, team `FBZ344S5M3`), then
   `mise run sample:open` (runs xcodegen and opens the project).
3. Select your iPhone, Run. Automatic signing creates the App IDs with the Push Notifications capability.
4. In the app: **Request permission** → **Register** → **Send test notification**. The card shows whether
   Apple accepted it, or the exact APNs reason. **Login as** attaches a user.
5. Check the PushHub admin: Devices (your iPhone, user, environment `sandbox`) and Pushes.
6. Backend → user path, from the machine holding the server key:
   `./Examples/PushNotificationSample/scripts/send-push.sh ~/Work/pushhub/secrets/sample-app.env --user <userId> --title Hello --body World`
   (also `--device <id>`, `--all`, `--data '{"k":"v"}'`, `--image-url https://…`; it waits for the final status).

The iPhone must be on Tailscale to reach a tailnet URL.

## Claude Code plugin

This repository is also a Claude Code plugin: a `push-notification-kit` skill that teaches an agent the
integration, the policy and the testing story.

```bash
claude plugin marketplace add https://gitlab.com/intech-consulting-app/swift-packages/push-notification-kit.git
claude plugin install push-notification-kit@push-notification-kit
```

## Testing

```bash
mise run test          # swift test (Core runs on Linux too)
mise run "test live"   # against a real PushHub, see below
```

`LiveIntegrationTests` run when `PUSHHUB_TEST_BASE_URL`, `PUSHHUB_TEST_APP_ID` and `PUSHHUB_TEST_CLIENT_KEY`
are set (use a throwaway PushHub app): it registers a fake token, identifies a user, sends a test push
(APNs answers `BadDeviceToken`, reported as an `invalidToken` delivery), logs out and unregisters.

In app tests, inject fakes:

```swift
import PushNotificationKitTesting

let client = FakePushHubAPIClient()
PushNotifications.shared.resetForTesting()
PushNotifications.configure(.fixture(), dependencies: .fake(client: client))
```

## Documentation

```bash
mise run "documentation build"
mise run "documentation serve"
```

## Releasing

Releases are manual. Every push to `main` runs the tests; nothing is published automatically.
To release, open the latest `main` pipeline in GitLab and start the `swiftspm-semantic-release` job:
semantic-release computes the version from the Conventional Commits, tags it and updates `CHANGELOG.md`.
