import Foundation

/// Why a ``PushMessage`` or a ``PushTarget`` would be refused by OpenPushHub. Checked before any request.
public enum PushMessageValidationError: Error, Sendable, Hashable, LocalizedError {
    /// An alert needs a title or a body.
    case missingText
    /// A background push carries no title, subtitle nor body.
    case backgroundWithText
    /// A background push needs ``PushMessage/isContentAvailable``.
    case backgroundWithoutContentAvailable
    /// The badge is negative.
    case negativeBadge(Int)
    /// The time to live is negative.
    case negativeTimeToLive
    /// The collapse id is longer than 64 bytes (UTF-8).
    case collapseIDTooLong(bytes: Int)
    /// The image URL is not an `http(s)` URL.
    case invalidImageURL(String)
    /// A custom data key OpenPushHub uses itself (`aps`, `image-url`).
    case reservedDataKey(String)
    /// The custom data did not encode to a JSON object (a struct or a dictionary).
    case dataNotAnObject
    /// The custom data could not be encoded.
    case dataEncodingFailed(String)
    /// The APNs payload would exceed 4096 bytes.
    case payloadTooLarge(bytes: Int)
    /// A `users` / `devices` target without ids.
    case emptyTarget
    /// More than ``PushTarget/maxIDs`` ids.
    case tooManyTargetIDs(Int)
    /// A user id is empty or longer than ``PushTarget/maxUserIDLength`` characters.
    case invalidUserID(String)

    /// A human readable description.
    public var errorDescription: String? {
        switch self {
        case .missingText:
            "An alert needs a title or a body."
        case .backgroundWithText:
            "A background push has no title, subtitle nor body."
        case .backgroundWithoutContentAvailable:
            "A background push needs contentAvailable = true."
        case let .negativeBadge(badge):
            "The badge must be 0 or more (got \(badge))."
        case .negativeTimeToLive:
            "The time to live must be 0 or more."
        case let .collapseIDTooLong(bytes):
            "The collapse id must be at most 64 bytes (got \(bytes))."
        case let .invalidImageURL(url):
            "The image URL must be an http(s) URL (got \(url))."
        case let .reservedDataKey(key):
            "The custom data key \"\(key)\" is reserved by OpenPushHub; rename it."
        case .dataNotAnObject:
            "The custom data must encode to a JSON object (a struct or a [String: …] dictionary)."
        case let .dataEncodingFailed(message):
            "The custom data could not be encoded: \(message)"
        case let .payloadTooLarge(bytes):
            "The APNs payload would be \(bytes) bytes; the limit is \(PushMessage.maxAPNsPayloadBytes)."
        case .emptyTarget:
            "The target lists no user or device id."
        case let .tooManyTargetIDs(count):
            "The target lists \(count) ids; the limit is \(PushTarget.maxIDs)."
        case let .invalidUserID(userID):
            "Invalid user id \"\(userID.prefix(40))\": 1 to \(PushTarget.maxUserIDLength) characters."
        }
    }
}
