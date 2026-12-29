import Foundation

/// The `code` of a PushHub error envelope.
public struct PushHubErrorCode: RawRepresentable, Sendable, Hashable, Codable, CustomStringConvertible {
    /// The raw code, for example `validation_failed`.
    public let rawValue: String

    /// Wraps a raw code.
    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// Fields are invalid, see ``PushHubAPIError/fields``.
    public static let validationFailed = PushHubErrorCode(rawValue: "validation_failed")
    /// Unknown token (or route).
    public static let notFound = PushHubErrorCode(rawValue: "not_found")
    /// Missing or unknown client key.
    public static let unauthorized = PushHubErrorCode(rawValue: "unauthorized")
    /// Forbidden.
    public static let forbidden = PushHubErrorCode(rawValue: "forbidden")
    /// Too many requests.
    public static let rateLimited = PushHubErrorCode(rawValue: "rate_limited")
    /// The device is not active (unregistered or invalid): register it again.
    public static let conflict = PushHubErrorCode(rawValue: "conflict")
    /// Malformed request.
    public static let badRequest = PushHubErrorCode(rawValue: "bad_request")
    /// Body too large.
    public static let payloadTooLarge = PushHubErrorCode(rawValue: "payload_too_large")
    /// Wrong content type.
    public static let unsupportedMediaType = PushHubErrorCode(rawValue: "unsupported_media_type")
    /// Host not allowed.
    public static let misdirectedRequest = PushHubErrorCode(rawValue: "misdirected_request")
    /// PushHub is temporarily unavailable.
    public static let unavailable = PushHubErrorCode(rawValue: "unavailable")
    /// The response was not a PushHub error envelope.
    public static let unknown = PushHubErrorCode(rawValue: "unknown")

    /// The raw code.
    public var description: String {
        rawValue
    }
}

/// A PushHub error response: `{"error": true, "reason": "...", "code": "...", "fields"?: {...}}`.
public struct PushHubAPIError: Error, Sendable, Hashable {
    /// HTTP status code.
    public var statusCode: Int
    /// The envelope's `code`, ``PushHubErrorCode/unknown`` when the body was not an envelope.
    public var code: PushHubErrorCode
    /// The envelope's `reason`.
    public var reason: String
    /// Per-field validation messages.
    public var fields: [String: [String]]
    /// The `Retry-After` delay, when PushHub sent one.
    public var retryAfter: Duration?

    /// Creates an API error.
    public init(
        statusCode: Int,
        code: PushHubErrorCode,
        reason: String,
        fields: [String: [String]] = [:],
        retryAfter: Duration? = nil
    ) {
        self.statusCode = statusCode
        self.code = code
        self.reason = reason
        self.fields = fields
        self.retryAfter = retryAfter
    }
}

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
    /// PushHub refused the request.
    case server(PushHubAPIError)
    /// The request did not reach PushHub (offline, DNS, TLS, timeout…). `code` is the `URLError` code.
    case network(code: Int, message: String)
    /// PushHub answered something the SDK could not read.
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
            "This device is not registered with PushHub yet."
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
            "PushHub refused the request (\(error.statusCode) \(error.code)): \(error.reason)"
        case let .network(_, message):
            "PushHub is unreachable: \(message)"
        case let .invalidResponse(message):
            "Unexpected PushHub response: \(message)"
        }
    }
}
