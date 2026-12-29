import Foundation

/// Every error the SDK throws.
public enum PushNotificationError: Error, Sendable, Hashable, LocalizedError {
    /// `PushNotifications.configure(...)` was not called yet.
    case notConfigured
    /// The configuration is invalid.
    case invalidConfiguration(PushNotificationConfigurationError)
    /// No device token is registered yet (call `register(deviceToken:)` first).
    case notRegistered
    /// The APNs device token is empty.
    case invalidDeviceToken
    /// The user id is empty or longer than 256 characters.
    case invalidUserID
    /// No authorization provider is available (PushNotificationCore without PushNotificationKit).
    case authorizationUnavailable
    /// APNs could not give a device token (`didFailToRegisterForRemoteNotificationsWithError`).
    case apnsRegistrationFailed(String)
    /// Too many requests (the test push allows 1 per device per 10 s): retry after the delay.
    case rateLimited(retryAfter: Duration?)
    /// OpenPushHub refused the request.
    case server(OpenPushHubAPIError)
    /// The request did not reach OpenPushHub (offline, DNS, TLS, timeout…). `code` is the `URLError` code.
    case network(code: Int, message: String)
    /// OpenPushHub answered something the SDK could not read.
    case invalidResponse(String)

    /// Whether retrying the same request later may succeed.
    public var isTransient: Bool {
        switch self {
        case let .network(code, _):
            code != URLError.cancelled.rawValue
        case .rateLimited:
            true
        case let .server(error):
            error.statusCode >= 500 || error.code == .unavailable
        default:
            false
        }
    }

    /// A human readable description.
    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            "PushNotifications is not configured: call PushNotifications.configure(...) at launch."
        case let .invalidConfiguration(error):
            error.errorDescription
        case .notRegistered:
            "This device is not registered with OpenPushHub yet."
        case .invalidDeviceToken:
            "The APNs device token is empty."
        case .invalidUserID:
            "The user id must be 1 to 256 characters."
        case .authorizationUnavailable:
            "Notification authorization needs PushNotificationKit (configure it with PushNotifications.configure(_:))."
        case let .apnsRegistrationFailed(message):
            "APNs registration failed: \(message)"
        case let .rateLimited(retryAfter):
            if let retryAfter {
                "Too many requests: retry in \(retryAfter.components.seconds) s."
            } else {
                "Too many requests: retry later."
            }
        case let .server(error):
            "OpenPushHub refused the request (\(error.statusCode) \(error.code)): \(error.reason)"
        case let .network(_, message):
            "OpenPushHub is unreachable: \(message)"
        case let .invalidResponse(message):
            "Unexpected OpenPushHub response: \(message)"
        }
    }
}
