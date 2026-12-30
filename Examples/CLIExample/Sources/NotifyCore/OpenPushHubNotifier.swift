import Foundation
import PushNotificationServerKit

/// The ``Notifier`` adapter over the kit's server client.
///
/// It depends on the `OpenPushHubServerAPIClient` protocol, not on the concrete HTTP client: production
/// passes `OpenPushHubServerClient`, tests pass `FakeOpenPushHubServerClient` (PushNotificationKitTesting).
public struct OpenPushHubNotifier: Notifier {
    private let client: any OpenPushHubServerAPIClient
    private let pollInterval: Duration

    /// Creates the adapter.
    ///
    /// - Parameters:
    ///   - client: The kit client.
    ///   - pollInterval: Delay between two status reads while waiting.
    public init(client: any OpenPushHubServerAPIClient, pollInterval: Duration = .seconds(1)) {
        self.client = client
        self.pollInterval = pollInterval
    }

    public func notify(
        userID: String,
        _ notification: OutgoingNotification
    ) async throws(NotifierError) -> NotificationReceipt {
        let message = notification.isSilent
            ? PushMessage.background(data: notification.data)
            : PushMessage(title: notification.title, body: notification.body, data: notification.data)
        do {
            return try await NotificationReceipt(client.send(message, toUsers: [userID]))
        } catch {
            throw NotifierError(error)
        }
    }

    public func status(of pushID: UUID) async throws(NotifierError) -> NotificationReceipt {
        do {
            return try await NotificationReceipt(client.status(of: pushID))
        } catch {
            throw NotifierError(error)
        }
    }

    public func waitUntilFinished(
        _ pushID: UUID,
        timeout: Duration
    ) async throws(NotifierError) -> NotificationReceipt {
        do {
            return try await NotificationReceipt(
                client.waitUntilFinished(pushID, timeout: timeout, pollInterval: pollInterval)
            )
        } catch {
            throw NotifierError(error)
        }
    }
}

extension NotificationReceipt {
    /// Keeps the members the command line shows.
    init(_ receipt: PushReceipt) {
        self.init(
            id: receipt.id,
            status: receipt.status,
            sent: receipt.progress.sent,
            failed: receipt.progress.failed + receipt.progress.invalidTokens,
            pending: receipt.progress.pending,
            error: receipt.error
        )
    }
}

extension NotifierError {
    /// Maps the kit's typed error onto the port's cases.
    init(_ error: OpenPushHubServerError) {
        let reason = error.errorDescription ?? String(describing: error)
        self = switch error {
        case .invalidRequest, .validation: .rejected(reason)
        case .invalidConfiguration: .failed(reason)
        case .unauthorized: .unauthorized(reason)
        case .notFound: .notFound(reason)
        case .rateLimited, .server, .transport: .unavailable(reason)
        case let .timedOut(receipt): .timedOut(NotificationReceipt(receipt))
        case .conflict, .invalidResponse: .failed(reason)
        }
    }
}
