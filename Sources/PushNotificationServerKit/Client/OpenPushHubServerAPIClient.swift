import Foundation

/// OpenPushHub's server API (`/v1/pushes`, server key). ``OpenPushHubServerClient`` speaks HTTP; depend on
/// this
/// protocol in your use cases and inject `FakeOpenPushHubServerClient` (PushNotificationKitTesting) in tests.
///
/// The conveniences (``send(_:toUsers:)``, ``sendToAll(_:)``, ``sendSilent(data:to:)``,
/// ``waitUntilFinished(_:timeout:pollInterval:onProgress:)``…) are built on the five requirements.
public protocol OpenPushHubServerAPIClient: Sendable {
    /// `POST /v1/pushes`: validates the message and the target, then queues the push (HTTP 202).
    ///
    /// - Parameters:
    ///   - message: The notification.
    ///   - target: Who receives it.
    ///   - idempotencyKey: Sent as `Idempotency-Key`; one is generated when `nil`. OpenPushHub does not
    ///     deduplicate on it yet (see ``OpenPushHubServerRetryPolicy``).
    /// - Returns: The queued push; its final outcome comes later (``status(of:)``).
    func send(
        _ message: PushMessage,
        to target: PushTarget,
        idempotencyKey: String?
    ) async throws(OpenPushHubServerError) -> PushReceipt

    /// `GET /v1/pushes/{id}`: the current status and counters of a push of this app.
    func status(of pushID: UUID) async throws(OpenPushHubServerError) -> PushReceipt

    /// `DELETE /v1/pushes/{id}`: cancels the deliveries not attempted yet (a sent notification cannot be
    /// recalled). Idempotent on a cancelled push; ``OpenPushHubServerError/conflict(_:)`` when it already
    /// finished.
    func cancel(_ pushID: UUID) async throws(OpenPushHubServerError) -> PushReceipt

    /// `GET /health` (no key).
    func health() async throws(OpenPushHubServerError) -> OpenPushHubHealth

    /// Checks that OpenPushHub accepts the server key without sending anything.
    ///
    /// - Throws: ``OpenPushHubServerError/unauthorized(_:)`` for a wrong or rotated key.
    func verifyCredentials() async throws(OpenPushHubServerError)
}

extension OpenPushHubServerAPIClient {
    /// Sends `message` to `target` with a generated idempotency key.
    public func send(
        _ message: PushMessage,
        to target: PushTarget
    ) async throws(OpenPushHubServerError) -> PushReceipt {
        try await send(message, to: target, idempotencyKey: nil)
    }

    /// Sends `message` with `data`, a `Codable` value shared with the app, as custom data.
    ///
    /// The app decodes the same type with `PushNotificationPayload.decode(_:)`.
    public func send(
        _ message: PushMessage,
        to target: PushTarget,
        data: some Encodable
    ) async throws(OpenPushHubServerError) -> PushReceipt {
        let message = try Self.attach(data, to: message)
        return try await send(message, to: target, idempotencyKey: nil)
    }

    /// Sends `message` to every device of these users.
    public func send(_ message: PushMessage, toUsers userIDs: [String]) async throws(OpenPushHubServerError)
        -> PushReceipt {
        try await send(message, to: .users(userIDs), idempotencyKey: nil)
    }

    /// Sends `message` with typed `data` to every device of these users.
    public func send(
        _ message: PushMessage,
        toUsers userIDs: [String],
        data: some Encodable
    ) async throws(OpenPushHubServerError) -> PushReceipt {
        try await send(message, to: .users(userIDs), data: data)
    }

    /// Sends `message` to these OpenPushHub device ids.
    public func send(_ message: PushMessage, toDevices deviceIDs: [UUID]) async throws(OpenPushHubServerError)
        -> PushReceipt {
        try await send(message, to: .devices(deviceIDs), idempotencyKey: nil)
    }

    /// Sends `message` to every device of the app.
    public func sendToAll(_ message: PushMessage) async throws(OpenPushHubServerError) -> PushReceipt {
        try await send(message, to: .all, idempotencyKey: nil)
    }

    /// Sends a silent background push (`content-available`, no alert) carrying `data`.
    ///
    /// iOS wakes the app at its discretion (low power, app force-quit…): never rely on it for something the
    /// user must see.
    public func sendSilent(data: some Encodable, to target: PushTarget) async throws(OpenPushHubServerError)
        -> PushReceipt {
        try await send(.background(), to: target, data: data)
    }

    /// Polls ``status(of:)`` until the push is final.
    ///
    /// - Parameters:
    ///   - pushID: The push.
    ///   - timeout: When to give up (the push goes on).
    ///   - pollInterval: Delay between two reads.
    ///   - onProgress: Called with every status that differs from the previous one, the final one included.
    /// - Returns: The final receipt.
    /// - Throws: ``OpenPushHubServerError/timedOut(_:)`` with the last receipt, or the error of a read.
    public func waitUntilFinished(
        _ pushID: UUID,
        timeout: Duration = .seconds(60),
        pollInterval: Duration = .seconds(1),
        onProgress: (@Sendable (PushReceipt) async -> Void)? = nil
    ) async throws(OpenPushHubServerError) -> PushReceipt {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        var previous: PushReceipt?
        while true {
            let receipt = try await status(of: pushID)
            if receipt != previous { await onProgress?(receipt) }
            previous = receipt
            if receipt.isFinished { return receipt }

            let now = clock.now
            guard now < deadline else { throw .timedOut(receipt) }

            do {
                try await Task.sleep(for: min(pollInterval, now.duration(to: deadline)))
            } catch {
                throw .transport(HTTPTransportError(URLError(.cancelled)))
            }
        }
    }

    static func attach(
        _ data: some Encodable,
        to message: PushMessage
    ) throws(OpenPushHubServerError) -> PushMessage {
        do {
            return try message.withData(data)
        } catch {
            throw .invalidRequest(error)
        }
    }
}
