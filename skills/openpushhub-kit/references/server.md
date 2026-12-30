# PushNotificationServerKit and pushctl

## Configuration

```swift
try OpenPushHubServerConfiguration(baseURL: URL | String, appID: UUID | String, serverKey: String)
try OpenPushHubServerConfiguration.fromEnvironment([String: String] = process env)   // OPENPUSHHUB_BASE_URL, OPENPUSHHUB_APP_ID, OPENPUSHHUB_SERVER_KEY
try OpenPushHubServerConfiguration.fromEnvironmentFile("~/secrets/app.env")           // dotenv: NAME=value, export, quotes, # comments
configuration.serverKeyHint      // "sk_****abcd"; description / dump never show the key
```

Errors (`OpenPushHubServerConfigurationError`): `missingValue(name:)`, `invalidBaseURL`, `insecureBaseURL` (http
outside localhost), `invalidAppID`, `invalidServerKey`, `clientKeyNotAllowed` (a `pk_` key),
`unreadableEnvironmentFile`, `malformedEnvironmentFile(path:line:)`.

## Client (`OpenPushHubServerClient: OpenPushHubServerAPIClient`, Sendable struct)

```swift
OpenPushHubServerClient(configuration:, transport: any HTTPTransport = URLSessionHTTPTransport(), retryPolicy: .default)
try OpenPushHubServerClient.fromEnvironment()
```

| Member | HTTP |
| --- | --- |
| `send(_ message: PushMessage, to: PushTarget, idempotencyKey: String?) -> PushReceipt` | `POST /v1/pushes` (202, `queued`) |
| `send(_:to:)`, `send(_:to:data:)`, `send(_:toUsers:)`, `send(_:toUsers:data:)`, `send(_:toDevices:)`, `sendToAll(_:)`, `sendSilent(data:to:)` | conveniences |
| `status(of: UUID) -> PushReceipt` | `GET /v1/pushes/{id}` |
| `waitUntilFinished(_:timeout: 60 s, pollInterval: 1 s, onProgress:) -> PushReceipt` | polls; throws `.timedOut(last)` |
| `cancel(_ id:) -> PushReceipt` | `DELETE /v1/pushes/{id}`; 409 `.conflict` when final |
| `health() -> OpenPushHubHealth`, `verifyCredentials()` | `GET /health`, `GET /v1/pushes/<nil uuid>` (404 = key accepted) |

Headers: `Authorization: Bearer sk_…`, `X-OpenPushHub-App-Id`, `Idempotency-Key` (generated per send).

`PushMessage`: `.alert(title:body:subtitle:)`, `.background(data:)`, members `title`, `subtitle`, `body`,
`badge`, `sound` (`.default` / `.named(_)` / `.silent`), `imageURL`, `category`, `threadID`, `pushType`
(`.alert` / `.background`), `isContentAvailable`, `isMutableContent`, `priority` (`.high` / `.normal`),
`timeToLive: Duration?`, `collapseID`, `data: [String: PushPayloadValue]`; `setData(_ Encodable)`,
`withData(_:)`, `validate()`, `apnsPayloadSize`. `PushTarget`: `.all`, `.users([String])`, `.user(_)`,
`.devices([UUID])` (≤ 10 000 ids, user id 1-256 chars).

`PushReceipt`: `id`, `appID`, `source`, `status` (`PushStatus`: queued, resolving, sending, retrying,
completed, partiallyFailed, failed, cancelled; `isFinal`), `target`, `message`, `progress` (`PushProgress`:
total, pending, sent, failed, invalidTokens, cancelled, skipped), `countsByPlatform["ios"]`, `series`,
`error` (for example `BadDeviceToken`, `no active device`), dates.

`OpenPushHubServerError`: `invalidConfiguration`, `invalidRequest(PushMessageValidationError)` (nothing sent),
`unauthorized` (401/403), `validation` (400/413/415/422, `.fields`), `notFound`, `conflict`,
`rateLimited(retryAfter:)`, `server` (5xx), `transport(HTTPTransportError)`, `invalidResponse`,
`timedOut(PushReceipt)`; `apiError`, `isTransient`.

Retries (`OpenPushHubServerRetryPolicy`, 3 attempts, 0.5 s doubling, `Retry-After` ≤ 8 s): GET / DELETE on
network, 429, 5xx; POST only on 429 or a connection that failed before sending (OpenPushHub ignores
`Idempotency-Key` for now).

## pushctl

Separate package: [openpushhub-cli](https://github.com/amine2233/openpushhub-cli) (`swift build -c release
--product pushctl` in its checkout). Not a product of openpushhub-kit.

```text
pushctl send (--all | --user U… | --device D…) --title --body [--subtitle] [--badge] [--sound | --silent-sound]
             [--image-url] [--category] [--thread-id] [--data '{json}' | --data-file f] [--background]
             [--priority high|normal] [--ttl s] [--collapse-id] [--idempotency-key] [--wait] [--timeout s] [--json]
pushctl status <id> [--watch] [--timeout s] [--json]
pushctl cancel <id> [--json]
pushctl config check [--json]
```

Config precedence: `--base-url` / `--app-id` > env `OPENPUSHHUB_*` > `--env-file` (default `$OPENPUSHHUB_ENV_FILE`).
Server key: `--server-key-stdin` > env > file; never a flag value.

Exit codes: 0 ok / completed, 2 partiallyFailed, 3 failed, 4 cancelled, 5 timeout, 10 not found, 11 conflict,
64 usage, 65 refused notification / data, 66 unreadable file, 69 unreachable / 5xx, 75 rate limited,
77 key refused, 78 configuration, 1 other.

## Silent pushes (app)

```swift
PushNotifications.shared.onBackgroundNotification { payload async -> PushBackgroundFetchResult in … }
PushNotifications.shared.backgroundNotifications                 // AsyncStream<PushNotificationPayload>
PushNotifications.shared.handleBackgroundNotification(payload, timeout: .seconds(25))   // own app delegate
UIBackgroundFetchResult(result)                                   // PushNotificationKit
```
