import Foundation
import PushNotificationKitTesting
import Synchronization
import Testing
@testable import PushNotificationCore

@Suite("Background (silent) notifications")
struct BackgroundNotificationTests {
    struct RefreshPush: Codable, Equatable {
        var kind: String
        var scope: String
    }

    let payload = PushNotificationPayload(userInfo: [
        "aps": ["content-available": 1],
        "kind": "refresh",
        "scope": "inbox"
    ])

    @Test("without handler: published on backgroundNotifications, answered noData")
    func noHandler() async throws {
        let notifications = PushNotifications()
        let stream = notifications.backgroundNotifications
        let result = await notifications.handleBackgroundNotification(payload)
        #expect(result == .noData)

        var iterator = stream.makeAsyncIterator()
        let received = try #require(await iterator.next())
        #expect(received.isContentAvailable)
        #expect(try received.decode(RefreshPush.self) == RefreshPush(kind: "refresh", scope: "inbox"))
    }

    @Test("the handler's result is returned", arguments: PushBackgroundFetchResult.allCases)
    func handlerResult(expected: PushBackgroundFetchResult) async {
        let notifications = PushNotifications()
        let seen = Mutex<[String]>([])
        notifications.onBackgroundNotification { payload in
            let refresh = try? payload.decode(RefreshPush.self)
            seen.withLock { $0.append(refresh?.scope ?? "?") }
            return expected
        }
        #expect(await notifications.handleBackgroundNotification(payload) == expected)
        #expect(seen.withLock { $0 } == ["inbox"])
    }

    @Test("a handler that overruns the timeout is answered failed, on time, and cancelled")
    func timeout() async {
        let notifications = PushNotifications()
        let logger = RecordingPushLogger()
        notifications.configure(.fixture(), dependencies: .fake(logger: logger))
        let wasCancelled = Mutex(false)
        notifications.onBackgroundNotification { _ in
            // Ignores cancellation for a while, like real work would.
            let start = ContinuousClock.now
            while ContinuousClock.now - start < .seconds(2) {
                if Task.isCancelled {
                    wasCancelled.withLock { $0 = true }
                    return .newData
                }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return .newData
        }

        let start = ContinuousClock.now
        let result = await notifications.handleBackgroundNotification(payload, timeout: .milliseconds(50))
        let elapsed = ContinuousClock.now - start

        #expect(result == .failed)
        #expect(elapsed < .seconds(1))
        #expect(logger.messages.contains { $0.contains("timed out") })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(wasCancelled.withLock { $0 })
    }

    @Test("the completion comes exactly once even when the handler finishes right at the timeout")
    func exactlyOnce() async {
        for _ in 0 ..< 50 {
            let notifications = PushNotifications()
            notifications.onBackgroundNotification { _ in
                try? await Task.sleep(for: .milliseconds(2))
                return .newData
            }
            let result = await notifications.handleBackgroundNotification(payload, timeout: .milliseconds(2))
            #expect([.newData, .failed].contains(result))
        }
    }

    @Test("removeBackgroundNotificationHandler goes back to noData")
    func removeHandler() async {
        let notifications = PushNotifications()
        notifications.onBackgroundNotification { _ in .newData }
        notifications.removeBackgroundNotificationHandler()
        #expect(await notifications.handleBackgroundNotification(payload) == .noData)
    }

    @Test("a push received before anyone listens reaches the first subscriber")
    func buffered() async throws {
        let notifications = PushNotifications()
        _ = await notifications.handleBackgroundNotification(payload)
        var iterator = notifications.backgroundNotifications.makeAsyncIterator()
        #expect(try #require(await iterator.next()).data["kind"] == .string("refresh"))
    }
}
