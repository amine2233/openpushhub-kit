import Foundation

/// The `code` of an OpenPushHub error envelope.
public struct OpenPushHubErrorCode: RawRepresentable, Sendable, Hashable, Codable, CustomStringConvertible {
    /// The raw code, for example `validation_failed`.
    public let rawValue: String

    /// Wraps a raw code.
    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// Fields are invalid, see ``OpenPushHubAPIError/fields``.
    public static let validationFailed = OpenPushHubErrorCode(rawValue: "validation_failed")
    /// Unknown token (or route).
    public static let notFound = OpenPushHubErrorCode(rawValue: "not_found")
    /// Missing or unknown client key.
    public static let unauthorized = OpenPushHubErrorCode(rawValue: "unauthorized")
    /// Forbidden.
    public static let forbidden = OpenPushHubErrorCode(rawValue: "forbidden")
    /// Too many requests.
    public static let rateLimited = OpenPushHubErrorCode(rawValue: "rate_limited")
    /// The device is not active (unregistered or invalid): register it again.
    public static let conflict = OpenPushHubErrorCode(rawValue: "conflict")
    /// Malformed request.
    public static let badRequest = OpenPushHubErrorCode(rawValue: "bad_request")
    /// Body too large.
    public static let payloadTooLarge = OpenPushHubErrorCode(rawValue: "payload_too_large")
    /// Wrong content type.
    public static let unsupportedMediaType = OpenPushHubErrorCode(rawValue: "unsupported_media_type")
    /// Host not allowed.
    public static let misdirectedRequest = OpenPushHubErrorCode(rawValue: "misdirected_request")
    /// OpenPushHub is temporarily unavailable.
    public static let unavailable = OpenPushHubErrorCode(rawValue: "unavailable")
    /// The response was not an OpenPushHub error envelope.
    public static let unknown = OpenPushHubErrorCode(rawValue: "unknown")

    /// The raw code.
    public var description: String {
        rawValue
    }
}

/// An OpenPushHub error response: `{"error": true, "reason": "...", "code": "...", "fields"?: {...}}`.
public struct OpenPushHubAPIError: Error, Sendable, Hashable {
    /// HTTP status code.
    public var statusCode: Int
    /// The envelope's `code`, ``OpenPushHubErrorCode/unknown`` when the body was not an envelope.
    public var code: OpenPushHubErrorCode
    /// The envelope's `reason`.
    public var reason: String
    /// Per-field validation messages.
    public var fields: [String: [String]]
    /// The `Retry-After` delay, when OpenPushHub sent one.
    public var retryAfter: Duration?

    /// Creates an API error.
    public init(
        statusCode: Int,
        code: OpenPushHubErrorCode,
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
