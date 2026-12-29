import Foundation

/// How ``OpenPushHubServerClient`` retries transient failures.
///
/// - `GET` (status) and `DELETE` (cancel, idempotent on OpenPushHub): network errors, 429 and 5xx.
/// - `POST /v1/pushes` (send): only failures where OpenPushHub **cannot** have stored the push: 429, and
///   network errors before the request was sent (DNS, connection refused, TLS). A timeout or a 5xx after the
///   request left is **not** retried: OpenPushHub does not deduplicate on `Idempotency-Key` yet, so a retry
/// could
///   notify the users twice. Check ``OpenPushHubServerAPIClient/status(of:)`` or retry yourself.
///
/// The delay doubles after each attempt (``initialDelay`` × ``multiplier``ⁿ, capped at ``maxDelay``); a
/// `Retry-After` from OpenPushHub wins when it is not longer than ``maxDelay``, otherwise the error is
/// thrown.
public struct OpenPushHubServerRetryPolicy: Sendable, Hashable {
    /// Total attempts, including the first one. `1` disables retries.
    public var maxAttempts: Int
    /// Delay before the second attempt.
    public var initialDelay: Duration
    /// Growth factor between attempts.
    public var multiplier: Double
    /// Upper bound of a delay.
    public var maxDelay: Duration

    /// Creates a policy.
    public init(
        maxAttempts: Int = 3,
        initialDelay: Duration = .milliseconds(500),
        multiplier: Double = 2,
        maxDelay: Duration = .seconds(8)
    ) {
        self.maxAttempts = max(1, maxAttempts)
        self.initialDelay = initialDelay
        self.multiplier = max(1, multiplier)
        self.maxDelay = maxDelay
    }

    /// 3 attempts, 0.5 s then 1 s.
    public static let `default` = OpenPushHubServerRetryPolicy()
    /// A single attempt.
    public static let none = OpenPushHubServerRetryPolicy(maxAttempts: 1)

    /// The delay before attempt `attempt + 1` (`attempt` starts at 1), `nil` when the error must be thrown.
    func delay(after attempt: Int, for error: OpenPushHubServerError, isIdempotent: Bool) -> Duration? {
        guard attempt < maxAttempts, error.isTransient else { return nil }

        if !isIdempotent {
            switch error {
            case .rateLimited: break
            case let .transport(transportError) where transportError.requestWasNotSent: break
            default: return nil
            }
        }
        if case let .rateLimited(retryAfter?) = error {
            return retryAfter <= maxDelay ? retryAfter : nil
        }
        if case let .server(apiError) = error, let retryAfter = apiError.retryAfter {
            return retryAfter <= maxDelay ? retryAfter : nil
        }
        let backoff = initialDelay * pow(multiplier, Double(attempt - 1))
        return min(backoff, maxDelay)
    }
}
