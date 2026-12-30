import AppPushes
import Cordis
import CordisTesting
import Foundation
import NotificationsComposition
import NotificationsDomain
import NotificationsOpenPushHub
import PushNotificationKitTesting
import Synchronization
import Testing

@Suite("PushNotificationsPlugin")
struct PushNotificationsPluginTests {
    @Test("disabled: a no-op sender, no OpenPushHub configuration needed, no client built")
    func disabled() async throws {
        let built = Mutex(0)
        let config = PushNotificationsPlugin.Config(isEnabled: false) { _ in
            built.withLock { $0 += 1 }
            return FakeOpenPushHubServerClient()
        }
        let kernel = try await NotificationsKernel.boot(push: config)
        let notifications = try await kernel.imageNotifications()

        let alert = try await notifications.imageReady(Fixtures.image, owner: "u-1")
        let silent = try await notifications.prefetch(Fixtures.image, owner: "u-1")

        #expect(alert == .skipped(reason: DisabledNotificationSender.reason))
        #expect(silent == .skipped(reason: DisabledNotificationSender.reason))
        #expect(built.withLock { $0 } == 0)
        await kernel.shutdown()
    }

    @Test("enabled: the alert carries the shared ImageReadyPush payload")
    func enabledAlert() async throws {
        let client = FakeOpenPushHubServerClient()
        let kernel = try await NotificationsKernel.boot(push: Fixtures.enabled(client: client))

        let outcome = try await kernel.imageNotifications().imageReady(Fixtures.image, owner: "u-1")

        let sent = try #require(client.sends.first)
        #expect(outcome == .queued(id: sent.receipt.id))
        #expect(sent.target == .users(["u-1"]))
        #expect(sent.message.pushType == .alert)
        #expect(sent.message.title == "Your image is ready")
        #expect(sent.message.body == "sunset.jpg finished processing.")
        #expect(sent.message.imageURL == Fixtures.image.thumbnailURL)
        #expect(sent.message.threadID == "images")
        #expect(try sent.decodeData(ImageReadyPush.self) == ImageReadyPush(
            imageID: "img-42",
            imageURL: Fixtures.image.url,
            readyAt: Fixtures.image.readyAt
        ))
        await kernel.shutdown()
    }

    @Test("enabled: the prefetch is a silent push with the same payload")
    func enabledSilent() async throws {
        let client = FakeOpenPushHubServerClient()
        let kernel = try await NotificationsKernel.boot(push: Fixtures.enabled(client: client))

        _ = try await kernel.imageNotifications().prefetch(Fixtures.image, owner: "u-1")

        let sent = try #require(client.sends.first)
        #expect(sent.message.pushType == .background)
        #expect(sent.message.isContentAvailable)
        #expect(sent.message.title == nil && sent.message.body == nil)
        #expect(try sent.decodeData(ImageReadyPush.self).imageID == "img-42")
        await kernel.shutdown()
    }

    @Test("enabled without configuration: boot fails, naming the plugin and the variable")
    func missingConfiguration() async throws {
        let error = await #expect(throws: NotificationsBootError.self) {
            try await NotificationsKernel.boot(push: Fixtures.enabled(client: FakeOpenPushHubServerClient(), environment: [:]))
        }
        #expect(error?.plugin == "PushNotificationsPlugin")
        #expect(error?.reason.contains("OPENPUSHHUB_BASE_URL") == true)
    }

    @Test("a failed plugin provides nothing: its dependents stay pending instead of dropping pushes")
    func failedPluginLeavesDependentsPending() async throws {
        try await withTestApp { app, events in
            let use = await app.plugin(ImageNotificationsPlugin.self)
            let push = await app.plugin(
                PushNotificationsPlugin.self,
                Fixtures.enabled(client: FakeOpenPushHubServerClient(), environment: [:])
            )

            #expect(app[NotificationSenderKey.self] == nil)
            #expect(app[ImageReadyNotifierKey.self] == nil)
            #expect(use.status == .pending)
            guard case .failed = push.status else {
                Issue.record("expected failed, got \(push.status)")
                return
            }
            #expect(events.ofType(PluginFailed.self).map(\.plugin) == ["PushNotificationsPlugin"])

            // Fixing the configuration at runtime brings the use case up.
            let outcome = await push.update(Fixtures.enabled(client: FakeOpenPushHubServerClient()))
            guard case .applied = outcome else {
                Issue.record("expected applied, got \(outcome)")
                return
            }
            #expect(use.status == .active)
            _ = try app.require(ImageReadyNotifierKey.self)
        }
    }

    @Test("toggling the feature flag at runtime swaps the sender under the use case")
    func toggleAtRuntime() async throws {
        let client = FakeOpenPushHubServerClient()
        let kernel = try await NotificationsKernel.boot(push: Fixtures.enabled(client: client))
        #expect(try await kernel.imageNotifications().imageReady(Fixtures.image, owner: "u-1") != .skipped(
            reason: DisabledNotificationSender.reason
        ))

        await kernel.push.update(PushNotificationsPlugin.Config(isEnabled: false))

        let outcome = try await kernel.imageNotifications().imageReady(Fixtures.image, owner: "u-1")
        #expect(outcome == .skipped(reason: DisabledNotificationSender.reason))
        #expect(client.sends.count == 1)
        await kernel.shutdown()
    }

    @Test("shutdown withdraws the sender, and a sender still referenced refuses new pushes")
    func shutdown() async throws {
        let client = FakeOpenPushHubServerClient()
        let kernel = try await NotificationsKernel.boot(push: Fixtures.enabled(client: client))
        let sender = try #require(await kernel.root[NotificationSenderKey.self] as? OpenPushHubNotificationSender)

        await kernel.shutdown()

        #expect(sender.isShutDown)
        #expect(await kernel.root[NotificationSenderKey.self] == nil)
        await #expect(throws: NotificationSendError.shutDown) {
            try await sender.sendSilent(["imageID": Fixtures.image.id], toUser: "u-1")
        }
        #expect(client.calls.isEmpty)
    }

    @Test(
        "the feature flag",
        arguments: [
            ("true", true), ("1", true), ("YES", true), (" on ", true),
            ("false", false), ("0", false), ("", false), ("enabled", false)
        ]
    )
    func featureFlag(value: String, isEnabled: Bool) {
        #expect(PushNotificationsPlugin.Config.fromEnvironment(["PUSH_NOTIFICATIONS_ENABLED": value]).isEnabled == isEnabled)
    }

    @Test("the flag is off when the variable is absent")
    func featureFlagDefault() {
        #expect(!PushNotificationsPlugin.Config.fromEnvironment([:]).isEnabled)
    }
}

@Suite("OpenPushHubNotificationSender")
struct OpenPushHubNotificationSenderTests {
    @Test("shutdown waits for the sends in flight")
    func shutdownDrains() async throws {
        let client = BlockingClient()
        let sender = OpenPushHubNotificationSender(client: client)

        let sending = Task { try await sender.sendSilent(["kind": "refresh"], toUser: "u-1") }
        await client.waitUntilSending()
        let shuttingDown = Task {
            await sender.shutdown()
            client.record("shutdown returned")
        }
        while !sender.isShutDown { await Task.yield() }

        #expect(client.log.isEmpty)   // shutdown is waiting for the send
        await #expect(throws: NotificationSendError.shutDown) {
            try await sender.sendSilent(["kind": "refresh"], toUser: "u-2")
        }

        client.release()
        _ = try await sending.value
        await shuttingDown.value
        #expect(client.log == ["client returned", "shutdown returned"])
    }

    @Test("OpenPushHub errors map to the port's cases")
    func errorMapping() async {
        let client = FakeOpenPushHubServerClient()
        let sender = OpenPushHubNotificationSender(client: client)

        client.onSend { _, _ throws(OpenPushHubServerError) in throw .rateLimited(retryAfter: .seconds(5)) }
        let rateLimited = await #expect(throws: NotificationSendError.self) {
            try await sender.sendSilent(["kind": "refresh"], toUser: "u-1")
        }
        #expect(rateLimited?.isRetryable == true)

        client.onSend { _, _ throws(OpenPushHubServerError) in
            throw .unauthorized(OpenPushHubAPIError(statusCode: 401, code: .unauthorized, reason: "invalid server key"))
        }
        let unauthorized = await #expect(throws: NotificationSendError.self) {
            try await sender.sendSilent(["kind": "refresh"], toUser: "u-1")
        }
        #expect(unauthorized == .unauthorized("OpenPushHub refused the server key (401): invalid server key"))
        #expect(unauthorized?.isRetryable == false)
    }

    @Test("a payload using a reserved key is rejected before anything is sent")
    func reservedKey() async {
        struct BadPayload: Codable, Sendable { var aps = "oops" }
        let client = FakeOpenPushHubServerClient()
        let sender = OpenPushHubNotificationSender(client: client)

        let error = await #expect(throws: NotificationSendError.self) {
            try await sender.send(UserNotification(title: "Hi", body: "There"), payload: BadPayload(), toUser: "u-1")
        }
        guard case .rejected = error else {
            Issue.record("expected rejected, got \(String(describing: error))")
            return
        }
        #expect(client.sends.isEmpty)
    }
}
