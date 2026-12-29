import Foundation

/// Every error ``OpenPushHubServerClient`` throws.
public enum OpenPushHubServerError: Error, Sendable, Hashable, LocalizedError {
    /// The configuration is invalid.
    case invalidConfiguration(OpenPushHubServerConfigurationError)
    /// The message or the target would be refused: nothing was sent.
    case invalidRequest(PushMessageValidationError)
    /// 401 / 403: missing, unknown or rotated server key.
    case unauthorized(OpenPushHubAPIError)
    /// 400 / 413 / 415 / 422: OpenPushHub refused the request; ``OpenPushHubAPIError/fields`` tells why.
    case validation(OpenPushHubAPIError)
    /// 404: no such push for this app (pushes of other apps are invisible).
    case notFound(OpenPushHubAPIError)
    /// 409: for example cancelling a push that already finished.
    case conflict(OpenPushHubAPIError)
    /// 429: too many requests; retry after the delay.
    case rateLimited(retryAfter: Duration?)
    /// 5xx or any other unexpected status.
    case server(OpenPushHubAPIError)
    /// No response: offline, DNS, TLS, timeout, cancellation.
    case transport(HTTPTransportError)
    /// OpenPushHub answered something this SDK could not read.
    case invalidResponse(String)
    /// ``OpenPushHubServerAPIClient/waitUntilFinished(_:timeout:pollInterval:onProgress:)`` gave up; the
    /// value
    /// is the last status read. The push goes on.
    case timedOut(PushReceipt)

    /// The OpenPushHub error envelope, when OpenPushHub answered one.
    public var apiError: OpenPushHubAPIError? {
        switch self {
        case let .unauthorized(error), let .validation(error), let .notFound(error), let .conflict(error),
             let .server(error):
            error
        default:
            nil
        }
    }

    /// Per-field validation messages (``validation(_:)``), empty otherwise.
    public var fields: [String: [String]] {
        apiError?.fields ?? [:]
    }

    /// Whether retrying the same request later may succeed.
    public var isTransient: Bool {
        switch self {
        case let .transport(error): !error.isCancelled
        case .rateLimited: true
        case let .server(error): error.statusCode >= 500 || error.code == .unavailable
        default: false
        }
    }

    /// A human readable description. Never contains the server key.
    public var errorDescription: String? {
        switch self {
        case let .invalidConfiguration(error):
            error.errorDescription
        case let .invalidRequest(error):
            error.errorDescription
        case let .unauthorized(error):
            "OpenPushHub refused the server key (\(error.statusCode)): \(error.reason)"
        case let .validation(error):
            "OpenPushHub refused the push (\(error.statusCode) \(error.code)): \(error.reason)" + Self
                .format(error.fields)
        case let .notFound(error):
            "Not found: \(error.reason)"
        case let .conflict(error):
            "Conflict: \(error.reason)"
        case let .rateLimited(retryAfter):
            if let retryAfter {
                "Too many requests: retry in \(retryAfter.components.seconds) s."
            } else {
                "Too many requests: retry later."
            }
        case let .server(error):
            "OpenPushHub failed (\(error.statusCode) \(error.code)): \(error.reason)"
        case let .transport(error):
            "OpenPushHub is unreachable: \(error.message)"
        case let .invalidResponse(message):
            "Unexpected OpenPushHub response: \(message)"
        case let .timedOut(receipt):
            "Push \(receipt.id.uuidString) is still \(receipt.status.rawValue) "
                + "(\(receipt.progress.pending) pending): stopped waiting."
        }
    }

    /// Maps a non-2xx response.
    static func from(_ response: HTTPResponse) -> OpenPushHubServerError {
        let apiError = OpenPushHubWire.apiError(from: response)
        if response.statusCode == 429 || apiError.code == .rateLimited {
            return .rateLimited(retryAfter: apiError.retryAfter)
        }
        return switch response.statusCode {
        case 401, 403: .unauthorized(apiError)
        case 404: .notFound(apiError)
        case 409: .conflict(apiError)
        case 400, 413, 415, 422: .validation(apiError)
        default: .server(apiError)
        }
    }

    private static func format(_ fields: [String: [String]]) -> String {
        guard !fields.isEmpty else { return "" }

        let details = fields.keys.sorted().map { "\($0): \(fields[$0, default: []].joined(separator: ", "))" }
        return " [" + details.joined(separator: "; ") + "]"
    }
}
