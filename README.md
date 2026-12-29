# Push Notification Kit

Push notifications with [PushHub](https://github.com/amine2233/pushhub), on both sides:

- **in the app** (iOS / macOS): registers the APNs token, attaches the logged-in user, sends a self-test,
  surfaces taps and silent pushes, through one singleton;
- **on the backend** (any Swift server, Linux or macOS): sends pushes to the app's users in three lines
  (`PushNotificationServerKit`), or from a terminal with `pushctl`.

Both sides share the same types: a `Codable` payload sent by the backend decodes as is in the app.

## Platform Requirements

- iOS 18+ / macOS 15+ (app SDK); Linux or macOS 15+ (server SDK, `pushctl`)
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
| `PushNotificationShared` | The types both sides share: `PushMessage`, `PushTarget`, `PushNotificationPayload` (+ `decode(_:)`), `PushPayloadValue`, `PushStatus`, `HTTPTransport`, the error envelope | no (Linux) |
| `PushNotificationServerKit` | Backend SDK: `PushHubServerClient` (send / status / wait / cancel), `PushHubServerConfiguration`, typed errors | no (Linux) |
| `pushctl` (executable) | Command line built on the server SDK | no (Linux) |
| `PushNotificationKitTesting` | Fakes of every protocol (`FakePushHubAPIClient`, `FakePushHubServerClient`…), fixtures, `resetForTesting()` | no |

`import PushNotificationKit` re-exports `PushNotificationCore`, which re-exports `PushNotificationShared`;
`import PushNotificationServerKit` re-exports `PushNotificationShared` too. Keep `PushNotificationKitTesting`
in test targets only. The server SDK has no third-party dependency; `swift-argument-parser` is used by
`pushctl` only (apps resolve it, never build it).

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
| `sendTestNotification(title:body:)`, `sendTestNotification(background: true, data:)` (silent) | `POST /v1/devices/{token}/test`, synchronous: returns `PushTestResult` (push id, delivery `sent` / `failed` / `invalidToken`, APNs reason, HTTP status). 1 per device per 10 s → `rateLimited(retryAfter:)`. |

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

Typed data: `payload.decode(ChatMessagePush.self)` decodes the `Codable` value the backend sent (see
[Send from your backend](#send-from-your-backend)).

### Silent notifications

Background pushes (`content-available`, no alert) wake the app to refresh data. `PushNotificationsAppDelegate`
forwards `application(_:didReceiveRemoteNotification:fetchCompletionHandler:)`; set the work at launch:

```swift
init() {
    try? PushNotifications.configure()
    PushNotifications.shared.onBackgroundNotification { payload in       // runs in the background
        guard let refresh = try? payload.decode(RefreshPush.self) else { return .noData }
        return await store.refresh(refresh.scope) ? .newData : .noData
    }
}
// UI that is open at that moment can also follow PushNotifications.shared.backgroundNotifications
```

The SDK calls the completion handler with the result, at most 25 s later (`.failed` and the handler's task
cancelled past that; iOS allows about 30 s). Without a handler it answers `.noData`. Self-test:
`try await PushNotifications.shared.sendTestNotification(background: true, data: ["kind": .string("refresh")])`.
Backend side: `pushHub.sendSilent(data: RefreshPush(scope: "inbox"), to: .user("u-123"))` or
`pushctl send --user u-123 --background --data '{"scope":"inbox"}'`.

Apple's limits: delivery is best effort and throttled (roughly 2-3 per hour, less in Low Power Mode), never
after the user force-quit the app, only with Background Modes ▸ Remote notifications, and PushHub sends them
with `apns-priority` 5. Never use one for something the user must see.

## Send from your backend

`PushNotificationServerKit` sends pushes from any Swift server (Vapor, Hummingbird, a worker) on Linux or
macOS, with the app's **server key**. Foundation only, no third-party dependency.

```swift
.product(name: "PushNotificationServerKit", package: "push-notification-kit")   // backend target
```

```swift
import PushNotificationServerKit

let pushHub = try PushHubServerClient(configuration: .fromEnvironment())   // PUSHHUB_BASE_URL, PUSHHUB_APP_ID, PUSHHUB_SERVER_KEY
let receipt = try await pushHub.send(.alert(title: "New message", body: "Sarah: hi!"), toUsers: ["u-123"],
                                     data: ChatMessagePush(conversationID: "c-42", messageID: "m-7"))
let final = try await pushHub.waitUntilFinished(receipt.id)                // optional: completed, failed…
```

- **Configuration**: `PushHubServerConfiguration(baseURL:appID:serverKey:)`, `.fromEnvironment()`,
  `.fromEnvironmentFile("~/secrets/app.env")`. `https` only (`http` for localhost), UUID app id, `sk_` key;
  a client key `pk_` is refused (`clientKeyNotAllowed`). The key is never logged: `description` / `dump`
  show `sk_****abcd`.
- **Sending**: `send(_:to:)` with `.all`, `.users([…])`, `.devices([…])`; `send(_:toUsers:)`,
  `send(_:toDevices:)`, `sendToAll(_:)`, `sendSilent(data:to:)`, `send(_:to:data:)` for typed data.
  `PushMessage` holds title, subtitle, body, badge, sound (`.default` / `.named` / `.silent`), `imageURL`,
  category, `threadID`, `pushType` (alert / background), `isContentAvailable`, priority, `timeToLive`,
  `collapseID` and `data`; it is validated before sending (PushHub's rules, 4 KB APNs payload).
- **Follow-up**: `status(of:)`, `waitUntilFinished(_:timeout:pollInterval:onProgress:)` → `PushReceipt`
  (`status`, `progress`, `countsByPlatform`, `error`), `cancel(_:)`.
- **Errors** (`PushHubServerError`): `invalidRequest`, `unauthorized`, `validation` (+ `fields`), `notFound`,
  `conflict`, `rateLimited(retryAfter:)`, `server`, `transport`, `timedOut`. Reads and cancels are retried on
  network errors, 429 and 5xx; a send only when PushHub cannot have stored it (429, connection failed before
  sending): PushHub does not honour `Idempotency-Key` yet, and a duplicate push is worse than an error.

**Share the payload type**: define `struct ChatMessagePush: Codable` in a small module both the app and the
backend depend on; the backend sends it as `data`, the app reads it with `payload.decode(ChatMessagePush.self)`.
Its members travel at the top level of the APNs payload (`aps` and `image-url` are reserved), dates as ISO-8601.

**Vapor** (no Vapor product needed):

```swift
extension Application {
    private struct PushHubKey: StorageKey { typealias Value = any PushHubServerAPIClient }
    var pushHub: any PushHubServerAPIClient {
        get { storage[PushHubKey.self]! }
        set { storage[PushHubKey.self] = newValue }
    }
}
extension Request { var pushHub: any PushHubServerAPIClient { application.pushHub } }

// configure.swift
app.pushHub = try PushHubServerClient(configuration: .fromEnvironment())
// a route
try await req.pushHub.send(.alert(title: sender, body: text), toUsers: [recipientID], data: ChatMessagePush(...))
```

**Tests**: `FakePushHubServerClient()` (PushNotificationKitTesting) records `sends` (`decodeData(_:)`) and
scripts outcomes (`onSend`, `onStatus`, `onCancel`).

**Not in Swift?** It is plain HTTP:

```bash
curl -sS "$PUSHHUB_BASE_URL/v1/pushes" -H "Authorization: Bearer $PUSHHUB_SERVER_KEY" -H 'Content-Type: application/json' \
  -d '{"target":{"type":"users","userIds":["u-123"]},"notification":{"title":"Hi","body":"There","data":{"k":"v"}}}'
# 202 {"id":"…","status":"queued",…}; GET /v1/pushes/{id} for the status, DELETE /v1/pushes/{id} to cancel
```

PushHub's `openapi.json` (OpenAPI 3.1, root of the PushHub repository) describes `/v1/pushes`: generate a
TypeScript / Kotlin / Python / Go client from it. Details: the DocC article *Sending from your backend*.

## Send from the command line

`pushctl` is built on the server SDK (same configuration, types and errors).

```bash
# Install: Mintfile line (then `mint bootstrap`) …
ssh://git@gitlab.com/intech-consulting-app/swift-packages/push-notification-kit.git@1.0.0
mint run push-notification-kit pushctl --help
# … or from a checkout
swift build -c release --product pushctl      # or: mise run "pushctl install" (→ ~/.local/bin)

pushctl config check --env-file ~/Work/pushhub/secrets/sample-app.env
pushctl send --env-file ~/Work/pushhub/secrets/sample-app.env --user u-123 --title Hello --body World --wait
pushctl send --all --title "New version" --body "Update now" --badge 1 --image-url https://…/hero.png
pushctl send --user u-123 --background --data '{"kind":"refresh"}'          # silent push
pushctl status <push-id> --watch        pushctl cancel <push-id>        … --json for scripts
```

Configuration, highest precedence first: `--base-url` / `--app-id`, then `PUSHHUB_BASE_URL`,
`PUSHHUB_APP_ID`, `PUSHHUB_SERVER_KEY`, then `--env-file` (default `$PUSHHUB_ENV_FILE`). The server key is
never a flag value (shell history): environment, env file, or `--server-key-stdin`.

`send` options: `--all | --user U… | --device D…`, `--title`, `--body`, `--subtitle`, `--badge`,
`--sound NAME | --silent-sound`, `--image-url`, `--category`, `--thread-id`, `--data '{json}' | --data-file f`,
`--background`, `--priority high|normal`, `--ttl s`, `--collapse-id`, `--idempotency-key`, `--wait`,
`--timeout s`, `--json`. While waiting, a progress line shows sent / failed / pending per platform.

| Exit code | Meaning |
| --- | --- |
| 0 | done (with `--wait` / `--watch`: `completed`) |
| 2 / 3 / 4 / 5 | `partiallyFailed` / `failed` / `cancelled` / still pending at `--timeout` |
| 10 / 11 | push not found / conflict (cancelling a finished push) |
| 64 / 65 / 66 | bad command line / notification or data refused / unreadable file |
| 69 / 75 / 77 / 78 | PushHub unreachable or 5xx / rate limited / server key refused / configuration |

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
   `pushctl send --env-file ~/Work/pushhub/secrets/sample-app.env --user <userId> --title Hello --body World --wait`
   (also `--device <id>`, `--all`, `--data '{"k":"v"}'`, `--image-url https://…`).
   `scripts/send-push.sh ENV_FILE …` is kept as a thin wrapper over `pushctl send --wait`.
7. Silent push: **Send me a silent push** asks PushHub for a silent self-test
   (`sendTestNotification(background: true, data:)`) and shows APNs' answer; the **Silent push** log lists the
   background pushes received, persisted so they show after the app ran in the background. Backend path:
   `pushctl send --env-file … --background --user <userId> --data '{"kind":"refresh"}'` (the footer copies it).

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
mise run test                 # swift test (Core, server kit and pushctl run on Linux too)
mise run "test live"          # device SDK against a real PushHub, see below
mise run "test live server"   # server SDK against a real PushHub
```

`LiveIntegrationTests` run when `PUSHHUB_TEST_BASE_URL`, `PUSHHUB_TEST_APP_ID` and `PUSHHUB_TEST_CLIENT_KEY`
are set (use a throwaway PushHub app): it registers a fake token, identifies a user, sends a test push
(APNs answers `BadDeviceToken`, reported as an `invalidToken` delivery), logs out and unregisters.

`ServerLiveIntegrationTests` run when `PUSHHUB_BASE_URL`, `PUSHHUB_APP_ID`, `PUSHHUB_SERVER_KEY`,
`PUSHHUB_TEST_CLIENT_KEY` and `PUSHHUB_SERVER_LIVE_USER` are set: they register a fake device for the user,
send to it with the server key and wait (push `failed`, one invalid token, error `BadDeviceToken`), then check
`status`, `cancel` (409), 404 and 401. Delete the device rows in the admin afterwards.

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
