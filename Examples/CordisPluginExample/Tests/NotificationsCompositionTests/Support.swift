import Foundation
import NotificationsComposition
import NotificationsDomain
import PushNotificationKitTesting
import Synchronization

enum Fixtures {
    // Placeholders: not a real app nor a real key.
    static let environment = [
        "OPENPUSHHUB_BASE_URL": "https://push.example.com",
        "OPENPUSHHUB_APP_ID": "3F2504E0-4F89-41D3-9A0C-0305E82C3301",
        "OPENPUSHHUB_SERVER_KEY": "sk_ExampleServerKey0123456789abcdefghijABCD"
    ]

    static let image = ProcessedImage(
        id: "img-42",
        name: "sunset.jpg",
        url: URL(string: "https://cdn.example.com/images/img-42.jpg")!,
        thumbnailURL: URL(string: "https://cdn.example.com/images/img-42-thumb.jpg")!,
        // Whole seconds: payload dates travel as ISO-8601 without fractions.
        readyAt: Date(timeIntervalSince1970: 1_798_531_200)
    )

    /// An enabled configuration whose client is `client`.
    static func enabled(
        client: any OpenPushHubServerAPIClient,
        environment: [String: String] = Fixtures.environment
    ) -> PushNotificationsPlugin.Config {
        PushNotificationsPlugin.Config(isEnabled: true, environment: environment) { _ in client }
    }
}

/// A kit client whose sends block until ``release()``, to observe the shutdown drain.
final class BlockingClient: OpenPushHubServerAPIClient {
    private let inner = FakeOpenPushHubServerClient()
    private let entered: AsyncStream<Void>
    private let enteredContinuation: AsyncStream<Void>.Continuation
    private let released: AsyncStream<Void>
    private let releasedContinuation: AsyncStream<Void>.Continuation
    private let events = Mutex<[String]>([])

    init() {
        (entered, enteredContinuation) = AsyncStream.makeStream()
        (released, releasedContinuation) = AsyncStream.makeStream()
    }

    /// What happened, in order.
    var log: [String] {
        events.withLock { $0 }
    }

    func record(_ event: String) {
        events.withLock { $0.append(event) }
    }

    /// Returns once a send is blocked in the client.
    func waitUntilSending() async {
        for await _ in entered { return }
    }

    /// Lets the blocked send finish.
    func release() {
        releasedContinuation.yield()
    }

    func send(
        _ message: PushMessage,
        to target: PushTarget,
        idempotencyKey: String?
    ) async throws(OpenPushHubServerError) -> PushReceipt {
        enteredContinuation.yield()
        for await _ in released { break }
        record("client returned")
        return try await inner.send(message, to: target, idempotencyKey: idempotencyKey)
    }

    func status(of pushID: UUID) async throws(OpenPushHubServerError) -> PushReceipt {
        try await inner.status(of: pushID)
    }

    func cancel(_ pushID: UUID) async throws(OpenPushHubServerError) -> PushReceipt {
        try await inner.cancel(pushID)
    }

    func health() async throws(OpenPushHubServerError) -> OpenPushHubHealth {
        try await inner.health()
    }

    func verifyCredentials() async throws(OpenPushHubServerError) {
        try await inner.verifyCredentials()
    }
}
