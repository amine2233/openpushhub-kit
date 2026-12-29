# ``PushNotificationServerKit``

Send OpenPushHub push notifications to your app's users from a Swift backend: Vapor, Hummingbird, a worker, a
script. Linux and macOS, Foundation only, no third-party dependency.

## Overview

```swift
import PushNotificationServerKit

let openPushHub = try OpenPushHubServerClient(configuration: .fromEnvironment())   // OPENPUSHHUB_BASE_URL, OPENPUSHHUB_APP_ID, OPENPUSHHUB_SERVER_KEY
let receipt = try await openPushHub.send(.alert(title: "Order shipped", body: "On its way"), toUsers: ["u-123"])
```

The backend holds the app's **server key** (`sk_…`), shown once in the OpenPushHub admin when the app is created
or its server key is rotated. It reaches every device of the app: keep it in your secret store, never in an
app. ``OpenPushHubServerConfiguration`` refuses a client key (`pk_…`) and never prints the key.

`send` validates the message and the target, then OpenPushHub queues the push and answers at once
(``PushReceipt/status`` `queued`). Workers resolve the target (``PushTarget/users(_:)`` = every device of
those users, on every platform) and send in batches with retries. Read the outcome with
``OpenPushHubServerAPIClient/status(of:)`` or ``OpenPushHubServerAPIClient/waitUntilFinished(_:timeout:pollInterval:onProgress:)``.

The message and payload types come from PushNotificationShared and are the ones the app SDK receives: a
`Codable` value sent with ``OpenPushHubServerAPIClient/send(_:to:data:)`` decodes in the app with
`PushNotificationPayload.decode(_:)`.

## Topics

### Articles

- <doc:SendingFromYourBackend>
- <doc:CommandLine>

### Client

- ``OpenPushHubServerAPIClient``
- ``OpenPushHubServerClient``
- ``OpenPushHubServerRetryPolicy``

### Configuration

- ``OpenPushHubServerConfiguration``
- ``OpenPushHubEnvironmentFile``
- ``OpenPushHubServerConfigurationError``

### Results

- ``PushReceipt``
- ``PushProgress``
- ``PushSource``
- ``OpenPushHubHealth``

### Errors

- ``OpenPushHubServerError``
