# Testing with PushNotificationKitTesting

Add `PushNotificationKitTesting` to test targets only.

## Fakes

| Fake | Replaces |
| --- | --- |
| `FakePushHubAPIClient` | `PushHubAPIClient`; records `calls`, script with `onRegister`, `onUpdate`, `onUnregister`, `onTest` (`(token, PushTestRequest)`) |
| `InMemoryPushTokenStore` | `PushTokenStore` (`storedState`, `saveCount`) |
| `FakePushAuthorizationProvider(granted:status:)` | permission (`requestedOptions`, `remoteRegistrationCount`) |
| `RecordingPushLogger` | logging (`messages`) |
| `FixedAPNsEnvironmentProvider`, `FixedDeviceContextProvider` (Core) | environment, device metadata |
| `FakePushHubServerClient` | `PushHubServerAPIClient` (backend); records `sends` (`message`, `target`, `idempotencyKey`, `decodeData(_:)`) and `calls`; script with `onSend`, `onStatus { id, read in … }`, `onCancel`, `setHealth`, `setCredentialsError` |

Fixtures: `PushNotificationConfiguration.fixture()`, `PushDevice.fixture(...)`, `PushTestResult.fixture(deliveryStatus:reason:httpStatus:)`,
`PushNotificationDependencies.fake(client:store:authorization:logger:)`.

## The singleton in tests

```swift
@Suite(.serialized) struct PushFlowTests {
    @Test func loginAttachesUser() async throws {
        PushNotifications.shared.resetForTesting()
        defer { PushNotifications.shared.resetForTesting() }
        let client = FakePushHubAPIClient()
        PushNotifications.configure(.fixture(), dependencies: .fake(client: client))

        try await PushNotifications.shared.register(deviceToken: Data(repeating: 1, count: 32))
        try await PushNotifications.shared.identify(userId: "u-1")

        #expect(client.calls.last == .update(token: Data(repeating: 1, count: 32).pushTokenHex, DeviceUpdate(userId: .set("u-1"))))
    }
}
```

Tests touching `PushNotifications.shared` must be `.serialized`. Prefer testing features against your own
protocol (adapter over the singleton) so most tests need no singleton at all.

## Scripted outcomes

```swift
client.onTest { _, _ in PushTestResult.fixture(deliveryStatus: .invalidToken, reason: "BadDeviceToken", httpStatus: 400) }
client.onTest { _, _ throws(PushNotificationError) in throw .rateLimited(retryAfter: .seconds(10)) }
client.onUpdate { _, _ throws(PushNotificationError) in throw .server(PushHubAPIError(statusCode: 404, code: .notFound, reason: "gone")) }
```

## Backend use cases

```swift
let pushHub = FakePushHubServerClient()
try await ChatNotifier(pushHub: pushHub).messageReceived(message)       // depends on `any PushHubServerAPIClient`
let sent = try #require(pushHub.sends.first)
#expect(sent.target == .users(["u-2"]))
#expect(try sent.decodeData(ChatMessagePush.self).conversationID == "c-1")
pushHub.onStatus { id, read in .fixture(id: id, status: read < 2 ? .sending : .failed) }   // PushReceipt.fixture
```

Default fake: sends are accepted `queued`, a status read answers `completed`. Validation runs like the real
client (`.invalidRequest`).

## Silent pushes

`PushNotifications.shared.handleBackgroundNotification(payload, timeout: .milliseconds(50))` returns the
handler's result (or `.failed` past the timeout) and publishes on `backgroundNotifications`; build the payload
with `PushNotificationPayload(userInfo: ["aps": ["content-available": 1], "kind": "refresh"])`.

## Live

`swift test --filter LiveIntegrationTests` with `PUSHHUB_TEST_BASE_URL`, `PUSHHUB_TEST_APP_ID`,
`PUSHHUB_TEST_CLIENT_KEY` (a throwaway PushHub app): fake token → APNs `BadDeviceToken`.

`swift test --filter ServerLiveIntegrationTests` with `PUSHHUB_BASE_URL`, `PUSHHUB_APP_ID`,
`PUSHHUB_SERVER_KEY`, `PUSHHUB_TEST_CLIENT_KEY`, `PUSHHUB_SERVER_LIVE_USER`: registers a fake device, sends
with the server key → push `failed`, 1 invalid token, error `BadDeviceToken`.
