# ``PushNotificationCore``

The platform-independent core of the OpenPushHub client SDK: configuration, the device / user policy and the
OpenPushHub HTTP client.

## Overview

``PushNotifications`` is the single entry point. It is configured once with a
``PushNotificationConfiguration`` (OpenPushHub base URL, app id, client key) and
``PushNotificationDependencies``, then forwards every call to a ``PushNotificationService``.

Every dependency is a protocol, so each one can be replaced or faked:

- ``OpenPushHubAPIClient`` — ``OpenPushHubHTTPClient`` over an `HTTPTransport` (`URLSessionHTTPTransport`).
- ``PushTokenStore`` — ``UserDefaultsPushTokenStore``.
- ``APNsEnvironmentProviding`` — ``ProvisioningProfileAPNsEnvironmentProvider``.
- ``DeviceContextProviding`` — ``SystemDeviceContextProvider``.
- ``PushAuthorizationProviding`` — implemented by PushNotificationKit.
- ``PushNotificationLogging`` — `os.Logger` when available.

### Keys

The client key (`pk_…`) identifies the app and is public by design. The **server key** (`sk_…`) sends
pushes to any device: it stays on the app backend. The configuration refuses it
(``PushNotificationConfigurationError/serverKeyNotAllowed``).

### Policy

- Registration works without a user; the user is attached later with `identify(userId:)`
  (`PATCH /v1/devices/{token}`), or sent with the registration when no token exists yet.
- `logout()` detaches the user; the device still receives app-wide pushes. `unregister()` stops all pushes
  and opts out until `resumeRegistration()`.
- `not_found` / `conflict` answers to PATCH fall back to a full registration with the user.
- Identical registrations are skipped for ``PushNotificationService/refreshInterval``.
- Transient failures are retried per ``RetryPolicy``; the test push is never retried.

### Shared with the server SDK

`import PushNotificationCore` re-exports PushNotificationShared: the received payload
(`PushNotificationPayload` and its `decode(_:)` for typed custom data), `PushPayloadValue`, `PushStatus`,
`PushDeliveryStatus`, the error envelope (`OpenPushHubAPIError`, `OpenPushHubErrorCode`) and the HTTP transport
(`HTTPTransport`, `URLSessionHTTPTransport`). The same types are used by PushNotificationServerKit, so a
`Codable` value sent by the backend decodes as is in the app.

## Topics

### Entry point

- ``PushNotifications``
- ``PushNotificationConfiguration``
- ``PushNotificationDependencies``

### Service

- ``PushNotificationService``
- ``PushRegistrationOutcome``
- ``PushRegistrationState``
- ``PushRegistrationEvent``
- ``RetryPolicy``

### OpenPushHub API

- ``OpenPushHubAPIClient``
- ``OpenPushHubHTTPClient``
- ``DeviceRegistration``
- ``DeviceUpdate``
- ``PushDevice``
- ``PushTestResult``

### Background notifications

- ``PushBackgroundFetchResult``
- ``PushBackgroundNotificationHandler``

### Errors

- ``PushNotificationError``
- ``PushNotificationConfigurationError``
