import Foundation

/// The status of a push on OpenPushHub.
///
/// Lifecycle: ``queued`` → ``resolving`` → ``sending`` → ``completed`` | ``partiallyFailed`` | ``failed``;
/// ``queued`` / ``resolving`` / ``sending`` / ``retrying`` → ``cancelled``; a finished push can be retried
/// from the admin (``retrying`` → ``sending``).
public enum PushStatus: String, Sendable, Hashable, Codable, CaseIterable {
    /// Stored, waiting for a worker.
    case queued
    /// The target is being resolved into deliveries.
    case resolving
    /// Being sent.
    case sending
    /// Failed deliveries are being sent again (retry started from the admin).
    case retrying
    /// Every attempted delivery was accepted by the provider.
    case completed
    /// Some attempted deliveries failed.
    case partiallyFailed
    /// Nothing was delivered, or a fatal error happened (missing credential, no active device…).
    case failed
    /// Cancelled before every delivery was attempted.
    case cancelled
    /// A status this SDK version does not know.
    case unknown

    /// Whether the push reached a final status (``completed``, ``partiallyFailed``, ``failed`` or
    /// ``cancelled``). ``unknown`` is not final.
    public var isFinal: Bool {
        switch self {
        case .completed, .partiallyFailed, .failed, .cancelled: true
        case .queued, .resolving, .sending, .retrying, .unknown: false
        }
    }

    /// Decodes unknown values as ``unknown`` instead of failing.
    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PushStatus(rawValue: raw) ?? .unknown
    }
}

/// The outcome of one delivery to one device.
public enum PushDeliveryStatus: String, Sendable, Hashable, Codable {
    /// Not attempted yet.
    case pending
    /// Being sent to the provider.
    case sending
    /// A transient error happened: it will be retried.
    case retryScheduled
    /// APNs (or FCM) accepted the notification.
    case sent
    /// The provider refused it.
    case failed
    /// Transient errors until the last attempt.
    case failedAfterRetries
    /// The provider said the token is invalid (`BadDeviceToken`, `Unregistered`, …): the device became
    /// invalid.
    case invalidToken
    /// Not attempted: inactive device, disabled platform, missing credentials.
    case skipped
    /// The push was cancelled before this delivery was attempted.
    case cancelled
    /// A status this SDK version does not know.
    case unknown

    /// Decodes unknown values as ``unknown`` instead of failing.
    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PushDeliveryStatus(rawValue: raw) ?? .unknown
    }
}
