# ``PushNotificationServerKit``

Send PushHub push notifications to your app's users from a Swift backend: Vapor, Hummingbird, a worker, a
script. Linux and macOS, Foundation only, no third-party dependency.

## Overview

```swift
import PushNotificationServerKit

let pushHub = try PushHubServerClient(configuration: .fromEnvironment())   // PUSHHUB_BASE_URL, PUSHHUB_APP_ID, PUSHHUB_SERVER_KEY
let receipt = try await pushHub.send(.alert(title: "Order shipped", body: "On its way"), toUsers: ["u-123"])
```

The backend holds the app's **server key** (`sk_…`), shown once in the PushHub admin when the app is created
or its server key is rotated. It reaches every device of the app: keep it in your secret store, never in an
app. ``PushHubServerConfiguration`` refuses a client key (`pk_…`) and never prints the key.

`send` validates the message and the target, then PushHub queues the push and answers at once
(``PushReceipt/status`` `queued`). Workers resolve the target (``PushTarget/users(_:)`` = every device of
those users, on every platform) and send in batches with retries. Read the outcome with
``PushHubServerAPIClient/status(of:)`` or ``PushHubServerAPIClient/waitUntilFinished(_:timeout:pollInterval:onProgress:)``.

The message and payload types come from PushNotificationShared and are the ones the app SDK receives: a
`Codable` value sent with ``PushHubServerAPIClient/send(_:to:data:)`` decodes in the app with
`PushNotificationPayload.decode(_:)`.

## Topics

### Articles

- <doc:SendingFromYourBackend>
- <doc:CommandLine>

### Client

- ``PushHubServerAPIClient``
- ``PushHubServerClient``
- ``PushHubServerRetryPolicy``

### Configuration

- ``PushHubServerConfiguration``
- ``PushHubEnvironmentFile``
- ``PushHubServerConfigurationError``

### Results

- ``PushReceipt``
- ``PushProgress``
- ``PushSource``
- ``PushHubHealth``

### Errors

- ``PushHubServerError``
