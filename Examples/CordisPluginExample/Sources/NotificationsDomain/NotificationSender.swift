import Foundation

/// The port the backend's use cases depend on to notify a user.
///
/// It speaks the domain's language, never OpenPushHub's: the adapter (`OpenPushHubNotificationSender`)
/// translates, ``DisabledNotificationSender`` does nothing, tests can pass either one over a fake. Which
/// one is used is decided once, by the composition root (the Cordis plugin), not by the use cases.
public protocol NotificationSender: Sendable {
    /// Sends a visible notification to every device of `userID`, with `payload` as custom data.
    func send<Payload: Encodable & Sendable>(
        _ notification: UserNotification,
        payload: Payload,
        toUser userID: String
    ) async throws(NotificationSendError) -> NotificationOutcome

    /// Sends a silent background push (no alert, no sound) carrying `payload`.
    ///
    /// iOS wakes the app at its discretion: never use it for something the user must see.
    func sendSilent<Payload: Encodable & Sendable>(
        _ payload: Payload,
        toUser userID: String
    ) async throws(NotificationSendError) -> NotificationOutcome
}

/// A visible notification.
public struct UserNotification: Sendable, Hashable {
    /// Alert title.
    public var title: String
    /// Alert body.
    public var body: String
    /// An image shown by the app's Notification Service Extension.
    public var imageURL: URL?
    /// Groups the notifications of one conversation, album…
    public var threadID: String?

    /// Creates a notification.
    public init(title: String, body: String, imageURL: URL? = nil, threadID: String? = nil) {
        self.title = title
        self.body = body
        self.imageURL = imageURL
        self.threadID = threadID
    }
}

/// What happened to a notification.
public enum NotificationOutcome: Sendable, Hashable {
    /// Accepted by the provider; delivery happens asynchronously.
    case queued(id: UUID)
    /// Deliberately not sent (feature disabled…).
    case skipped(reason: String)
}

/// Why a notification was not accepted.
public enum NotificationSendError: Error, Sendable, Hashable, LocalizedError {
    /// The notification or its payload is invalid: retrying will not help.
    case rejected(String)
    /// The provider refused the backend's credentials.
    case unauthorized(String)
    /// The provider is unreachable, failing or rate limiting: retry later.
    case unavailable(String)
    /// The sender is shutting down and takes no new notification.
    case shutDown
    /// Anything else.
    case failed(String)

    /// Whether retrying later may succeed (for a job queue, an outbox…).
    public var isRetryable: Bool {
        switch self {
        case .unavailable: true
        case .rejected, .unauthorized, .shutDown, .failed: false
        }
    }

    /// A human readable description.
    public var errorDescription: String? {
        switch self {
        case let .rejected(reason), let .unauthorized(reason), let .unavailable(reason), let .failed(reason):
            reason
        case .shutDown:
            "The notification sender is shut down."
        }
    }
}

/// The sender used when push notifications are disabled: every call succeeds with
/// ``NotificationOutcome/skipped(reason:)`` and nothing leaves the process.
public struct DisabledNotificationSender: NotificationSender {
    /// The reason reported in every outcome.
    public static let reason = "push notifications are disabled"

    /// Creates the sender.
    public init() {}

    public func send<Payload: Encodable & Sendable>(
        _ notification: UserNotification,
        payload: Payload,
        toUser userID: String
    ) async throws(NotificationSendError) -> NotificationOutcome {
        .skipped(reason: Self.reason)
    }

    public func sendSilent<Payload: Encodable & Sendable>(
        _ payload: Payload,
        toUser userID: String
    ) async throws(NotificationSendError) -> NotificationOutcome {
        .skipped(reason: Self.reason)
    }
}
