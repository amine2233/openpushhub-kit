import Foundation
import PushNotificationServerKit

/// What the command line needs from a push provider, in its own words.
///
/// The commands only see this port: ``OpenPushHubNotifier`` implements it over the kit's
/// `OpenPushHubServerAPIClient`, and tests inject that adapter over `FakeOpenPushHubServerClient`.
/// Swapping the provider (or adding a dry-run mode) never touches the command layer.
public protocol Notifier: Sendable {
    /// Queues `notification` for every device of `userID`.
    func notify(userID: String, _ notification: OutgoingNotification) async throws(NotifierError)
        -> NotificationReceipt

    /// The current status of a push.
    func status(of pushID: UUID) async throws(NotifierError) -> NotificationReceipt

    /// Polls the push until it reaches a final status.
    ///
    /// - Throws: ``NotifierError/timedOut(_:)`` with the last status read when `timeout` elapses.
    func waitUntilFinished(_ pushID: UUID, timeout: Duration) async throws(NotifierError) -> NotificationReceipt
}

/// A notification to send, as the command line describes it.
public struct OutgoingNotification: Sendable, Hashable {
    /// Alert title; `nil` for a silent push.
    public var title: String?
    /// Alert body; `nil` for a silent push.
    public var body: String?
    /// Custom data, delivered at the top level of the APNs payload.
    public var data: [String: PushPayloadValue]
    /// A silent background push (`content-available`, no alert, no sound).
    public var isSilent: Bool

    /// Creates a notification.
    public init(
        title: String? = nil,
        body: String? = nil,
        data: [String: PushPayloadValue] = [:],
        isSilent: Bool = false
    ) {
        self.title = title
        self.body = body
        self.data = data
        self.isSilent = isSilent
    }
}

/// The outcome of a push, reduced to what the command line prints.
public struct NotificationReceipt: Sendable, Hashable {
    /// The OpenPushHub push id (admin, Pushes).
    public var id: UUID
    /// The lifecycle status (`queued`, `sending`, `completed`, `failed`…).
    public var status: PushStatus
    /// Deliveries accepted by APNs / FCM.
    public var sent: Int
    /// Deliveries refused, or failed after the retries (invalid tokens included).
    public var failed: Int
    /// Deliveries not attempted yet.
    public var pending: Int
    /// The push-level error, for example `no active device`.
    public var error: String?

    /// Whether the push reached a final status.
    public var isFinished: Bool {
        status.isFinal
    }

    /// Creates a receipt.
    public init(id: UUID, status: PushStatus, sent: Int = 0, failed: Int = 0, pending: Int = 0, error: String? = nil) {
        self.id = id
        self.status = status
        self.sent = sent
        self.failed = failed
        self.pending = pending
        self.error = error
    }
}

/// Why a ``Notifier`` call failed. The command layer turns each case into an exit code.
public enum NotifierError: Error, Sendable, Hashable, LocalizedError {
    /// The notification or the target was refused (locally or by the provider): fix the input.
    case rejected(String)
    /// The server key was refused.
    case unauthorized(String)
    /// No such push.
    case notFound(String)
    /// The provider is unreachable, failing or rate limiting: retry later.
    case unavailable(String)
    /// Stopped waiting; the value is the last status read. The push goes on.
    case timedOut(NotificationReceipt)
    /// Anything else (unreadable answer…).
    case failed(String)

    /// A human readable description. Never contains the server key.
    public var errorDescription: String? {
        switch self {
        case let .rejected(reason), let .unauthorized(reason), let .notFound(reason), let .unavailable(reason),
             let .failed(reason):
            reason
        case let .timedOut(receipt):
            "Push \(receipt.id.uuidString) is still \(receipt.status.rawValue) (\(receipt.pending) pending): "
                + "stopped waiting."
        }
    }
}
