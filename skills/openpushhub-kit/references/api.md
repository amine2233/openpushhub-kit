# PushNotificationKit API

## Configuration

```swift
try PushNotificationConfiguration(baseURL: URL, appID: String | UUID, clientKey: String, apnsEnvironment: APNsEnvironment? = nil)
try PushNotificationConfiguration(bundle: .main)              // Info.plist keys
try PushNotificationConfiguration(infoDictionary: [String: Any])
```

Errors (`PushNotificationConfigurationError`): `missingValue(key:)`, `invalidBaseURL`, `insecureBaseURL`
(http outside localhost/DEBUG), `invalidAppID`, `invalidClientKey`, `serverKeyNotAllowed`,
`invalidAPNsEnvironment`. Info.plist keys: `OpenPushHubBaseURL`, `OpenPushHubAppID`, `OpenPushHubClientKey`, optional
`OpenPushHubAPNsEnvironment`.

## Configure (once)

```swift
PushNotifications.configure(_ configuration, options: PushNotificationOptions = .init())   // Kit
try PushNotifications.configure(bundle: .main, options: .init())                            // Kit, Info.plist
PushNotifications.configure(_ configuration, dependencies: PushNotificationDependencies) -> Bool  // Core, custom/fakes
```

`PushNotificationOptions(foregroundPresentationOptions:installsNotificationCenterDelegate:store:logger:)`.
`PushNotificationDependencies.standard(for:)` (Core), `.platform(for:options:)` (Kit), `.fake(...)` (Testing).

## Singleton (`PushNotifications.shared`)

| Member | Returns / throws |
| --- | --- |
| `requestAuthorization(options: .standard)` | `Bool`; registers for remote notifications when granted |
| `authorizationStatus()` | `PushAuthorizationStatus` |
| `registerForRemoteNotifications()` | asks APNs for a token without prompting |
| `register(deviceToken: Data)` | `PushRegistrationOutcome` |
| `identify(userId:)` | `PushRegistrationOutcome` (`.pending` without token) |
| `logout()` | `PushRegistrationOutcome` |
| `unregister()` | opts out |
| `resumeRegistration()` | `PushRegistrationOutcome` |
| `sendTestNotification(title: String? = nil, body: String? = nil)` | `PushTestResult` |
| `sendTestNotification(background: Bool, data: [String: PushPayloadValue] = [:])` | `PushTestResult`; `background: true` = silent self-test |
| `sendTestNotification(_ request: PushTestRequest)` | `PushTestRequest(title:body:isBackground:data:)`, `.silent(data:)` |
| `currentState()` | `PushRegistrationState` (token, userId, registration, isOptedOut) |
| `notifications` | `AsyncStream<PushNotificationPayload>` taps |
| `foregroundNotifications` | `AsyncStream<PushNotificationPayload>` |
| `backgroundNotifications` | `AsyncStream<PushNotificationPayload>` (silent pushes) |
| `registrationEvents` | `AsyncStream<PushRegistrationEvent>` |
| `handleDeviceToken(_:)`, `handleRegistrationFailure(_:)`, `handleOpenedNotification(_:)`, `handleForegroundNotification(_:)` | forwarding for apps with their own delegates |
| `isConfigured`, `configuration` | |

`PushRegistrationOutcome`: `.registered(PushDevice)`, `.unchanged`, `.pending`, `.optedOut`.

`PushTestResult`: `pushID`, `pushStatus`, `deliveryStatus` (`sent` / `failed` / `invalidToken` / …),
`reason`, `httpStatus`, `providerMessageID`, `error`, `isAccepted`.

`PushNotificationError`: `notConfigured`, `invalidConfiguration`, `notRegistered`, `invalidDeviceToken`,
`invalidUserID`, `authorizationUnavailable`, `apnsRegistrationFailed`, `rateLimited(retryAfter:)`,
`server(OpenPushHubAPIError)` (`statusCode`, `code`, `reason`, `fields`), `network(code:message:)`,
`invalidResponse`; `isTransient`.

`PushNotificationPayload`: `title`, `subtitle`, `body`, `badge`, `sound`, `category`, `threadID`, `imageURL`,
`isContentAvailable`, `data: [String: PushPayloadValue]` (custom keys), `actionIdentifier`, `notificationID`;
`init(userInfo:)`, `init(response:)`, `init(notification:)`; `decode<T: Decodable>(_:)` decodes `data` as the
type the backend sent (ISO-8601 dates, `PushPayloadCoding`).

Background (silent) notifications: `onBackgroundNotification(_ handler: (PushNotificationPayload) async ->
PushBackgroundFetchResult)` (`.newData` / `.noData` / `.failed`), `removeBackgroundNotificationHandler()`,
`backgroundNotifications` (AsyncStream), `handleBackgroundNotification(_:timeout:)` (25 s,
`backgroundHandlingTimeout`); `PushNotificationsAppDelegate` forwards
`didReceiveRemoteNotification:fetchCompletionHandler:`.

## Wire (OpenPushHub `/v1`, client key only)

| SDK call | HTTP |
| --- | --- |
| register | `POST /v1/devices` `{token, platform: "ios", apnsEnvironment, userId?, locale, appVersion, osVersion, deviceModel}` |
| identify / logout | `PATCH /v1/devices/{token}` `{"userId": "u"}` / `{"userId": null}`; 404 / 409 → register again |
| unregister | `DELETE /v1/devices/{token}` |
| test | `POST /v1/devices/{token}/test` `{title?, body?, background?, data?}` → `{push, delivery}`; 429 + `Retry-After`; 422 for background + title/body |

Headers: `X-OpenPushHub-Client-Key: pk_…`, `X-OpenPushHub-App-Id: <uuid>`.
