import Foundation
import PushNotificationKitTesting
import Synchronization
import Testing
@testable import PushNotificationCore

/// Counts misuse reports instead of trapping.
final class MisuseRecorder: Sendable {
    private let messages = Mutex<[String]>([])
    var recorded: [String] {
        messages.withLock { $0 }
    }

    func record(_ message: String) {
        messages.withLock { $0.append(message) }
    }
}

@Suite("PushNotifications singleton")
struct PushNotificationsTests {
    func makeInstance() -> (PushNotifications, MisuseRecorder) {
        let recorder = MisuseRecorder()
        return (PushNotifications(misuse: { recorder.record($0) }), recorder)
    }

    @Test("every async method throws notConfigured before configure")
    func notConfigured() async {
        let (notifications, _) = makeInstance()
        #expect(!notifications.isConfigured)
        #expect(notifications.configuration == nil)
        await #expect(throws: PushNotificationError.notConfigured) {
            try await notifications.register(deviceToken: Data([1]))
        }
        await #expect(throws: PushNotificationError.notConfigured) {
            try await notifications.identify(userId: "u")
        }
        await #expect(throws: PushNotificationError.notConfigured) { try await notifications.logout() }
        await #expect(throws: PushNotificationError.notConfigured) { try await notifications.unregister() }
        await #expect(throws: PushNotificationError.notConfigured) {
            try await notifications.sendTestNotification()
        }
        await #expect(throws: PushNotificationError.notConfigured) {
            try await notifications.requestAuthorization()
        }
        await #expect(throws: PushNotificationError.notConfigured) {
            try await notifications.authorizationStatus()
        }
    }

    @Test("configure works once; a second call is reported and ignored")
    func configureOnce() async throws {
        let (notifications, misuse) = makeInstance()
        let first = FakeOpenPushHubAPIClient()
        let second = FakeOpenPushHubAPIClient()
        #expect(notifications.configure(.fixture(), dependencies: .fake(client: first)))
        #expect(!notifications.configure(.fixture(appID: UUID()), dependencies: .fake(client: second)))

        #expect(misuse.recorded.count == 1)
        #expect(notifications.configuration == .fixture())
        try await notifications.register(deviceToken: Data(repeating: 1, count: 32))
        #expect(first.calls.count == 1)
        #expect(second.calls.isEmpty)
    }

    @Test("concurrent configure calls: exactly one wins")
    func concurrentConfigure() async {
        let (notifications, misuse) = makeInstance()
        let wins = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
            for _ in 0 ..< 50 {
                group.addTask { notifications.configure(.fixture(), dependencies: .fake()) }
            }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(wins == 1)
        #expect(misuse.recorded.count == 49)
    }

    @Test("concurrent use from many tasks is safe")
    func concurrentAccess() async throws {
        let (notifications, _) = makeInstance()
        let client = FakeOpenPushHubAPIClient()
        notifications.configure(.fixture(), dependencies: .fake(client: client))
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0 ..< 100 {
                group.addTask {
                    _ = notifications.isConfigured
                    switch index % 3 {
                    case 0: try await notifications.register(deviceToken: Data(repeating: 7, count: 32))
                    case 1: try await notifications.identify(userId: "u-\(index % 5)")
                    default: _ = try await notifications.currentState()
                    }
                }
            }
            try await group.waitForAll()
        }
        let state = try await notifications.currentState()
        #expect(state.registration != nil)
        #expect(state.registration?.userId == state.userId)
    }

    @Test("requestAuthorization asks, then registers for remote notifications when granted")
    func authorization() async throws {
        let (notifications, _) = makeInstance()
        let granted = FakePushAuthorizationProvider(granted: true)
        notifications.configure(.fixture(), dependencies: .fake(authorization: granted))
        #expect(try await notifications.requestAuthorization())
        #expect(granted.requestedOptions == [.standard])
        #expect(granted.remoteRegistrationCount == 1)
        #expect(try await notifications.authorizationStatus() == .authorized)

        let (refusing, _) = makeInstance()
        let denied = FakePushAuthorizationProvider(granted: false)
        refusing.configure(.fixture(), dependencies: .fake(authorization: denied))
        #expect(try await refusing.requestAuthorization(options: [.alert]) == false)
        #expect(denied.remoteRegistrationCount == 0)
    }

    @Test("without an authorization provider, permission calls say so")
    func noAuthorization() async {
        let (notifications, _) = makeInstance()
        notifications.configure(.fixture(), dependencies: .fake(authorization: nil))
        await #expect(throws: PushNotificationError.authorizationUnavailable) {
            try await notifications.requestAuthorization()
        }
    }

    @Test(
        "a tap before anyone listens is delivered to the first subscriber; later taps reach every subscriber"
    )
    func openedStream() async {
        let (notifications, _) = makeInstance()
        let coldLaunch = PushNotificationPayload(title: "Cold", data: ["orderId": .string("1")])
        notifications.handleOpenedNotification(coldLaunch)

        var first = notifications.notifications.makeAsyncIterator()
        #expect(await first.next() == coldLaunch)

        var second = notifications.notifications.makeAsyncIterator()
        let live = PushNotificationPayload(title: "Live")
        notifications.handleOpenedNotification(live)
        #expect(await first.next() == live)
        #expect(await second.next() == live)
    }

    @Test("forwarded tokens publish their outcome on registrationEvents")
    func registrationEvents() async {
        let (notifications, _) = makeInstance()
        notifications.configure(.fixture(), dependencies: .fake())
        var events = notifications.registrationEvents.makeAsyncIterator()

        notifications.handleDeviceToken(Data(repeating: 2, count: 32))
        guard case let .outcome(outcome)? = await events.next() else {
            Issue.record("expected an outcome")
            return
        }

        #expect(outcome.device?.token == Data(repeating: 2, count: 32).pushTokenHex)

        struct APNsFailure: Error,
            LocalizedError { var errorDescription: String? {
            "no valid aps-environment"
        } }
        notifications.handleRegistrationFailure(APNsFailure())
        #expect(await events.next() == .failure(.apnsRegistrationFailed("no valid aps-environment")))
    }

    @Test("the shared instance resets for tests")
    func sharedReset() async throws {
        PushNotifications.shared.resetForTesting()
        defer { PushNotifications.shared.resetForTesting() }
        await #expect(throws: PushNotificationError.notConfigured) {
            try await PushNotifications.shared.logout()
        }
        #expect(PushNotifications.configure(.fixture(), dependencies: .fake()))
        #expect(PushNotifications.shared.isConfigured)
        PushNotifications.shared.resetForTesting()
        #expect(!PushNotifications.shared.isConfigured)
    }
}
