import Foundation
@_exported import PushNotificationServerKit
import Synchronization

/// A scriptable ``OpenPushHubServerAPIClient`` that records every push, for backend tests.
///
/// By default a send is accepted (`queued`) and every status read answers it `completed`, every
/// delivery sent. Script outcomes with ``onSend(_:)``, ``onStatus(_:)`` and ``onCancel(_:)``.
///
/// ```swift
/// let openPushHub = FakeOpenPushHubServerClient()
/// let notifier = ChatNotifier(openPushHub: openPushHub)          // depends on `any
/// OpenPushHubServerAPIClient`
/// try await notifier.messageReceived(message)
/// let sent = try #require(openPushHub.sends.first)
/// #expect(sent.target == .users(["u-2"]))
/// #expect(try sent.decodeData(ChatMessagePush.self).conversationID == "c-1")
/// ```
public final class FakeOpenPushHubServerClient: OpenPushHubServerAPIClient, Sendable {
    /// One recorded `send`.
    public struct Send: Sendable, Hashable {
        /// The message as sent.
        public var message: PushMessage
        /// The target.
        public var target: PushTarget
        /// The idempotency key passed by the caller (`nil` when generated).
        public var idempotencyKey: String?
        /// The receipt the fake answered.
        public var receipt: PushReceipt

        /// Decodes the message's custom data as the type shared with the app.
        public func decodeData<T: Decodable>(_ type: T.Type) throws -> T {
            try PushPayloadValue.object(message.data).decode(type)
        }
    }

    /// One recorded call.
    public enum Call: Sendable, Hashable {
        /// `send(_:to:idempotencyKey:)`.
        case send(PushMessage, PushTarget)
        /// `status(of:)`.
        case status(UUID)
        /// `cancel(_:)`.
        case cancel(UUID)
        /// `health()`.
        case health
        /// `verifyCredentials()`.
        case verifyCredentials
    }

    /// Answers a send.
    public typealias SendHandler = @Sendable (PushMessage, PushTarget) throws(OpenPushHubServerError)
        -> PushReceipt
    /// Answers a status read; the second argument counts the reads of this push (1, 2…).
    public typealias StatusHandler = @Sendable (UUID, Int) throws(OpenPushHubServerError) -> PushReceipt
    /// Answers a cancel.
    public typealias CancelHandler = @Sendable (UUID) throws(OpenPushHubServerError) -> PushReceipt

    private struct State {
        var calls: [Call] = []
        var sends: [Send] = []
        var receipts: [UUID: PushReceipt] = [:]
        var statusReads: [UUID: Int] = [:]
        var onSend: SendHandler?
        var onStatus: StatusHandler?
        var onCancel: CancelHandler?
        var health = OpenPushHubHealth(status: "ok", version: "fake")
        var credentialsError: OpenPushHubServerError?
    }

    private let state = Mutex(State())
    /// The app id of the receipts.
    public let appID: UUID

    /// Creates a fake.
    public init(appID: UUID = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!) {
        self.appID = appID
    }

    /// Every call, in order.
    public var calls: [Call] {
        state.withLock { $0.calls }
    }

    /// Every recorded send, in order.
    public var sends: [Send] {
        state.withLock { $0.sends }
    }

    /// Scripts the answer to sends (validation still runs first, like the real client).
    public func onSend(_ handler: @escaping SendHandler) {
        state.withLock { $0.onSend = handler }
    }

    /// Scripts the answer to status reads.
    public func onStatus(_ handler: @escaping StatusHandler) {
        state.withLock { $0.onStatus = handler }
    }

    /// Scripts the answer to cancels.
    public func onCancel(_ handler: @escaping CancelHandler) {
        state.withLock { $0.onCancel = handler }
    }

    /// Sets the `health()` answer.
    public func setHealth(_ health: OpenPushHubHealth) {
        state.withLock { $0.health = health }
    }

    /// Makes `verifyCredentials()` throw `error` (`nil`: accepted).
    public func setCredentialsError(_ error: OpenPushHubServerError?) {
        state.withLock { $0.credentialsError = error }
    }

    // MARK: - OpenPushHubServerAPIClient

    public func send(
        _ message: PushMessage,
        to target: PushTarget,
        idempotencyKey: String?
    ) async throws(OpenPushHubServerError) -> PushReceipt {
        let handler = state.withLock { state in
            state.calls.append(.send(message, target))
            return state.onSend
        }
        do {
            try message.validate()
            try target.validate()
        } catch {
            throw .invalidRequest(error)
        }
        let receipt = try handler?(message, target) ?? PushReceipt.fixture(
            appID: appID,
            status: .queued,
            target: target,
            message: message
        )
        state.withLock { state in
            state.sends.append(Send(
                message: message,
                target: target,
                idempotencyKey: idempotencyKey,
                receipt: receipt
            ))
            state.receipts[receipt.id] = receipt
        }
        return receipt
    }

    public func status(of pushID: UUID) async throws(OpenPushHubServerError) -> PushReceipt {
        let (handler, read, stored) = state.withLock { state in
            state.calls.append(.status(pushID))
            state.statusReads[pushID, default: 0] += 1
            return (state.onStatus, state.statusReads[pushID, default: 1], state.receipts[pushID])
        }
        if let handler { return try handler(pushID, read) }
        guard let stored else {
            throw .notFound(OpenPushHubAPIError(statusCode: 404, code: .notFound, reason: "push not found"))
        }

        return stored.completed()
    }

    public func cancel(_ pushID: UUID) async throws(OpenPushHubServerError) -> PushReceipt {
        let (handler, stored) = state.withLock { state in
            state.calls.append(.cancel(pushID))
            return (state.onCancel, state.receipts[pushID])
        }
        if let handler { return try handler(pushID) }
        guard var stored else {
            throw .notFound(OpenPushHubAPIError(statusCode: 404, code: .notFound, reason: "push not found"))
        }

        stored.status = .cancelled
        stored.progress.cancelled = stored.progress.pending
        stored.progress.pending = 0
        let cancelled = stored
        state.withLock { $0.receipts[pushID] = cancelled }
        return cancelled
    }

    public func health() async throws(OpenPushHubServerError) -> OpenPushHubHealth {
        state.withLock { state in
            state.calls.append(.health)
            return state.health
        }
    }

    public func verifyCredentials() async throws(OpenPushHubServerError) {
        let error = state.withLock { state in
            state.calls.append(.verifyCredentials)
            return state.credentialsError
        }
        if let error { throw error }
    }
}

extension PushReceipt {
    /// A receipt for tests. `total` deliveries, all pending unless the status is final.
    public static func fixture(
        id: UUID = UUID(),
        appID: UUID = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!,
        status: PushStatus = .queued,
        target: PushTarget = .users(["u-1"]),
        message: PushMessage = .alert(title: "Hello", body: "World"),
        progress: PushProgress? = nil,
        countsByPlatform: [String: PushProgress] = [:],
        error: String? = nil
    ) -> PushReceipt {
        PushReceipt(
            id: id,
            appID: appID,
            status: status,
            target: target,
            message: message,
            progress: progress ?? PushProgress(),
            countsByPlatform: countsByPlatform,
            error: error,
            createdAt: Date(timeIntervalSince1970: 1_798_531_200)
        )
    }

    /// This receipt `completed`, every pending delivery sent (one iOS delivery when there was none).
    public func completed() -> PushReceipt {
        var receipt = self
        let total = max(progress.total, 1)
        receipt.status = .completed
        receipt.progress = PushProgress(total: total, sent: total)
        receipt.countsByPlatform = ["ios": PushProgress(total: total, sent: total)]
        receipt.completedAt = receipt.createdAt
        return receipt
    }
}
