import Foundation
import NotificationsDomain
import PushNotificationServerKit
import Synchronization

/// The ``NotificationSender`` adapter over the kit's server client.
///
/// It takes the `OpenPushHubServerAPIClient` protocol: production passes `OpenPushHubServerClient`,
/// tests pass `FakeOpenPushHubServerClient`. ``shutdown()`` stops accepting notifications and waits for
/// the sends in flight, so that a deploy never cuts a push in half.
public final class OpenPushHubNotificationSender: NotificationSender {
    private let client: any OpenPushHubServerAPIClient
    private let gate = InFlightGate()

    /// Creates the adapter.
    public init(client: any OpenPushHubServerAPIClient) {
        self.client = client
    }

    public func send<Payload: Encodable & Sendable>(
        _ notification: UserNotification,
        payload: Payload,
        toUser userID: String
    ) async throws(NotificationSendError) -> NotificationOutcome {
        var message = PushMessage.alert(title: notification.title, body: notification.body)
        message.imageURL = notification.imageURL
        message.threadID = notification.threadID
        return try await deliver(message, payload: payload, toUser: userID)
    }

    public func sendSilent<Payload: Encodable & Sendable>(
        _ payload: Payload,
        toUser userID: String
    ) async throws(NotificationSendError) -> NotificationOutcome {
        try await deliver(.background(), payload: payload, toUser: userID)
    }

    /// Refuses new notifications (``NotificationSendError/shutDown``), then returns once the sends in
    /// flight have finished. Idempotent.
    public func shutdown() async {
        await gate.close()
    }

    /// Whether ``shutdown()`` was called (new notifications are refused), for health checks.
    public var isShutDown: Bool {
        gate.isClosed
    }

    private func deliver(
        _ base: PushMessage,
        payload: some Encodable & Sendable,
        toUser userID: String
    ) async throws(NotificationSendError) -> NotificationOutcome {
        let message: PushMessage
        do {
            message = try base.withData(payload)
        } catch {
            throw .rejected(error.errorDescription ?? String(describing: error))
        }
        guard gate.enter() else { throw .shutDown }
        defer { gate.leave() }

        do {
            return try await .queued(id: client.send(message, toUsers: [userID]).id)
        } catch {
            throw NotificationSendError(error)
        }
    }
}

extension NotificationSendError {
    /// Maps the kit's typed error onto the port's cases.
    init(_ error: OpenPushHubServerError) {
        let reason = error.errorDescription ?? String(describing: error)
        self = switch error {
        case .invalidRequest, .validation: .rejected(reason)
        case .unauthorized: .unauthorized(reason)
        case .rateLimited, .server, .transport: .unavailable(reason)
        case .invalidConfiguration, .notFound, .conflict, .invalidResponse, .timedOut: .failed(reason)
        }
    }
}

/// Counts the operations in flight; once closed, refuses new ones and lets ``close()`` wait for the rest.
final class InFlightGate: Sendable {
    private struct State {
        var isOpen = true
        var inFlight = 0
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    /// Whether ``close()`` was called.
    var isClosed: Bool {
        state.withLock { !$0.isOpen }
    }

    /// Starts an operation; `false` once closed.
    func enter() -> Bool {
        state.withLock { state in
            guard state.isOpen else { return false }

            state.inFlight += 1
            return true
        }
    }

    /// Ends an operation started by a successful ``enter()``.
    func leave() {
        let waiters = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.inFlight -= 1
            guard !state.isOpen, state.inFlight == 0 else { return [] }

            defer { state.waiters.removeAll() }
            return state.waiters
        }
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// Refuses new operations and waits for the current ones.
    func close() async {
        await withCheckedContinuation { continuation in
            let isIdle = state.withLock { state in
                state.isOpen = false
                guard state.inFlight > 0 else { return true }

                state.waiters.append(continuation)
                return false
            }
            if isIdle { continuation.resume() }
        }
    }
}
