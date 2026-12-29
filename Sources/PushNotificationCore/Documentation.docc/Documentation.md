# ``PushNotificationCore``

The platform-independent core of the PushHub client SDK: configuration, the device / user policy and the
PushHub HTTP client.

## Overview

``PushNotifications`` is the single entry point. It is configured once with a
``PushNotificationConfiguration`` (PushHub base URL, app id, client key) and
``PushNotificationDependencies``, then forwards every call to a ``PushNotificationService``.

Every dependency is a protocol, so each one can be replaced or faked:

- ``PushHubAPIClient`` — ``PushHubHTTPClient`` over an ``HTTPTransport`` (``URLSessionHTTPTransport``).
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

### PushHub API

- ``PushHubAPIClient``
- ``PushHubHTTPClient``
- ``HTTPTransport``
- ``DeviceRegistration``
- ``DeviceUpdate``
- ``PushDevice``
- ``PushTestResult``

### Notifications

- ``PushNotificationPayload``
- ``PushPayloadValue``

### Errors

- ``PushNotificationError``
- ``PushNotificationConfigurationError``
- ``PushHubAPIError``
- ``PushHubErrorCode``
