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
