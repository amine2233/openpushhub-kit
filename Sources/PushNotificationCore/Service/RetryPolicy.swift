import Foundation

/// How transient failures (network errors, 5xx, `unavailable`, 429) are retried.
///
/// The delay doubles after each attempt (``initialDelay`` × ``multiplier``ⁿ, capped at ``maxDelay``); a
/// `Retry-After` from OpenPushHub wins when it is not longer than ``maxDelay``, otherwise the error is
/// thrown.
/// The test push is never retried: its 429 goes straight to the caller.
public struct RetryPolicy: Sendable, Hashable {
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
    public static let `default` = RetryPolicy()
    /// A single attempt.
    public static let none = RetryPolicy(maxAttempts: 1)

    /// The delay before attempt `attempt + 1` (`attempt` starts at 1), `nil` when the error must be thrown.
    func delay(after attempt: Int, for error: PushNotificationError) -> Duration? {
        guard attempt < maxAttempts, error.isTransient else { return nil }

        let retryAfter: Duration? = switch error {
        case let .rateLimited(retryAfter): retryAfter
        case let .server(apiError): apiError.retryAfter
        default: nil
        }
        if let retryAfter {
            return retryAfter <= maxDelay ? retryAfter : nil
        }
        let backoff = initialDelay * pow(multiplier, Double(attempt - 1))
        return min(backoff, maxDelay)
    }
}
