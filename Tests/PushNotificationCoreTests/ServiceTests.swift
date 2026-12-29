import Foundation
import PushNotificationKitTesting
import Synchronization
import Testing
@testable import PushNotificationCore

/// A clock the test moves by hand.
final class TestClock: Sendable {
    private let current = Mutex(Date(timeIntervalSince1970: 1_798_531_200))
    var now: Date {
        current.withLock { $0 }
    }

    func advance(_ seconds: TimeInterval) {
        current.withLock { $0 = $0.addingTimeInterval(seconds) }
    }
}

/// Records the retry delays instead of sleeping.
final class SleepRecorder: Sendable {
    private let delays = Mutex<[Duration]>([])
    var recorded: [Duration] {
        delays.withLock { $0 }
    }

    func sleep(_ duration: Duration) {
        delays.withLock { $0.append(duration) }
    }
}

struct ServiceHarness {
    let client = FakeOpenPushHubAPIClient()
    let store: InMemoryPushTokenStore
    let clock = TestClock()
    let sleeper = SleepRecorder()
    let configuration: PushNotificationConfiguration
    let service: PushNotificationService

    static let token = Data(repeating: 0xAB, count: 32)
    static var tokenHex: String {
        token.pushTokenHex
    }

    init(
        store: InMemoryPushTokenStore = InMemoryPushTokenStore(),
        configuration: PushNotificationConfiguration = .fixture(),
        retryPolicy: RetryPolicy = RetryPolicy(maxAttempts: 3, initialDelay: .milliseconds(100))
    ) {
        self.store = store
        self.configuration = configuration
        let clock = clock
        let sleeper = sleeper
        self.service = PushNotificationService(
            configuration: configuration,
            client: client,
            store: store,
            environmentProvider: FixedAPNsEnvironmentProvider(.sandbox),
            contextProvider: FixedDeviceContextProvider(DeviceContext(
                locale: "fr-FR", appVersion: "1.0 (1)", osVersion: "iOS 18.0", deviceModel: "iPhone17,1"
            )),
            retryPolicy: retryPolicy,
            refreshInterval: 3_600,
            sleep: { sleeper.sleep($0) },
            now: { clock.now }
        )
    }

    var registrations: [DeviceRegistration] {
        client.calls.compactMap { if case let .register(registration) = $0 { registration } else { nil } }
    }

    var updates: [DeviceUpdate] {
        client.calls.compactMap { if case let .update(_, update) = $0 { update } else { nil } }
    }
}

@Suite("PushNotificationService")
struct ServiceTests {
    // MARK: Register

    @Test("registers an anonymous device with the device context")
    func registerAnonymous() async throws {
        let harness = ServiceHarness()
        let outcome = try await harness.service.register(deviceToken: ServiceHarness.token)

        #expect(outcome.device?.token == ServiceHarness.tokenHex)
        let registration = try #require(harness.registrations.first)
        #expect(registration == DeviceRegistration(
            token: ServiceHarness.tokenHex, platform: .ios, apnsEnvironment: .sandbox, userId: nil,
            locale: "fr-FR", appVersion: "1.0 (1)", osVersion: "iOS 18.0", deviceModel: "iPhone17,1"
        ))
        #expect(harness.store.storedState.registration == registration)
        #expect(harness.store.storedState.deviceToken == ServiceHarness.tokenHex)
    }

    @Test("an empty token is rejected")
    func emptyToken() async {
        let harness = ServiceHarness()
        await #expect(throws: PushNotificationError.invalidDeviceToken) {
            try await harness.service.register(deviceToken: Data())
        }
    }

    @Test("the configuration's environment wins over detection")
    func forcedEnvironment() async throws {
        let harness = ServiceHarness(configuration: .fixture(apnsEnvironment: .production))
        try await harness.service.register(deviceToken: ServiceHarness.token)
        #expect(harness.registrations.first?.apnsEnvironment == .production)
    }

    @Test("the same registration is skipped until the refresh interval elapses")
    func dedup() async throws {
        let harness = ServiceHarness()
        try await harness.service.register(deviceToken: ServiceHarness.token)
        let second = try await harness.service.register(deviceToken: ServiceHarness.token)
        #expect(second == .unchanged)
        #expect(harness.registrations.count == 1)

        harness.clock.advance(3_601)
        let third = try await harness.service.register(deviceToken: ServiceHarness.token)
        #expect(third.device != nil)
        #expect(harness.registrations.count == 2)
    }

    @Test("dedup survives a relaunch (persisted state)")
    func dedupAcrossLaunches() async throws {
        let store = InMemoryPushTokenStore()
        try await ServiceHarness(store: store).service.register(deviceToken: ServiceHarness.token)
        let relaunched = ServiceHarness(store: store)
        #expect(try await relaunched.service.register(deviceToken: ServiceHarness.token) == .unchanged)
        #expect(relaunched.client.calls.isEmpty)
    }

    @Test("a state saved for another OpenPushHub app is ignored")
    func otherScope() async throws {
        let store = InMemoryPushTokenStore()
        try await ServiceHarness(store: store).service.register(deviceToken: ServiceHarness.token)
        let other = ServiceHarness(store: store, configuration: .fixture(appID: UUID()))
        #expect(try await other.service.register(deviceToken: ServiceHarness.token).device != nil)
        #expect(other.registrations.count == 1)
    }

    @Test("a new APNs token is registered with the persisted user")
    func tokenChangeKeepsUser() async throws {
        let store = InMemoryPushTokenStore()
        let first = ServiceHarness(store: store)
        try await first.service.register(deviceToken: ServiceHarness.token)
        try await first.service.identify(userId: "u-42")

        let relaunched = ServiceHarness(store: store)
        let newToken = Data(repeating: 0xCD, count: 32)
        try await relaunched.service.register(deviceToken: newToken)
        let registration = try #require(relaunched.registrations.first)
        #expect(registration.token == newToken.pushTokenHex)
        #expect(registration.userId == "u-42")
    }

    // MARK: Identify / logout

    @Test("identify before any token is pending, then sent with the registration")
    func identifyPending() async throws {
        let harness = ServiceHarness()
        #expect(try await harness.service.identify(userId: "u-1") == .pending)
        #expect(harness.client.calls.isEmpty)
        #expect(harness.store.storedState.userId == "u-1")

        try await harness.service.register(deviceToken: ServiceHarness.token)
        #expect(harness.registrations.first?.userId == "u-1")
        #expect(harness.updates.isEmpty)
    }

    @Test("identify after registration PATCHes the user only")
    func identifyPatches() async throws {
        let harness = ServiceHarness()
        try await harness.service.register(deviceToken: ServiceHarness.token)
        let outcome = try await harness.service.identify(userId: "u-123")

        #expect(outcome.device?.userId == "u-123")
        #expect(harness.updates == [DeviceUpdate(userId: .set("u-123"))])
        #expect(harness.registrations.count == 1)
        #expect(harness.store.storedState.registration?.userId == "u-123")
        #expect(try await harness.service.identify(userId: "u-123") == .unchanged)
        #expect(harness.updates.count == 1)
    }

    @Test("identify validates the user id")
    func identifyValidation() async {
        let harness = ServiceHarness()
        await #expect(throws: PushNotificationError.invalidUserID) {
            try await harness.service.identify(userId: "  ")
        }
        await #expect(throws: PushNotificationError.invalidUserID) {
            try await harness.service.identify(userId: String(repeating: "x", count: 257))
        }
    }

    @Test("PATCH answering not_found or conflict falls back to a full registration", arguments: [
        OpenPushHubAPIError(
            statusCode: 404,
            code: .notFound,
            reason: "device token not registered for this app"
        ),
        OpenPushHubAPIError(
            statusCode: 409,
            code: .conflict,
            reason: "device is not active, register it again"
        )
    ])
    func identifyFallback(error: OpenPushHubAPIError) async throws {
        let harness = ServiceHarness()
        try await harness.service.register(deviceToken: ServiceHarness.token)
        harness.client.onUpdate { _, _ throws(PushNotificationError) in throw .server(error) }

        let outcome = try await harness.service.identify(userId: "u-9")
        #expect(outcome.device?.userId == "u-9")
        #expect(harness.updates.count == 1)
        #expect(harness.registrations.count == 2)
        #expect(harness.registrations.last?.userId == "u-9")
    }

    @Test("logout PATCHes userId null; the device stays registered")
    func logout() async throws {
        let harness = ServiceHarness()
        try await harness.service.register(deviceToken: ServiceHarness.token)
        try await harness.service.identify(userId: "u-1")
        let outcome = try await harness.service.logout()

        #expect(outcome.device != nil)
        #expect(harness.updates.last == DeviceUpdate(userId: .clear))
        #expect(harness.store.storedState.userId == nil)
        #expect(harness.store.storedState.registration != nil)
        #expect(try await harness.service.logout() == .unchanged)
    }

    @Test("logout falls back to registering without a user on not_found")
    func logoutFallback() async throws {
        let harness = ServiceHarness()
        try await harness.service.register(deviceToken: ServiceHarness.token)
        try await harness.service.identify(userId: "u-1")
        harness.client.onUpdate { _, _ throws(PushNotificationError) in
            throw .server(OpenPushHubAPIError(statusCode: 404, code: .notFound, reason: "gone"))
        }
        try await harness.service.logout()
        #expect(harness.registrations.last?.userId == nil)
        #expect(harness.registrations.count == 2)
    }

    @Test("a failed first registration is completed by identify")
    func identifyAfterFailedRegistration() async throws {
        let harness = ServiceHarness(retryPolicy: .none)
        harness.client.onRegister { _ throws(PushNotificationError) in throw .network(
            code: -1_009,
            message: "offline"
        ) }
        await #expect(throws: PushNotificationError.self) {
            try await harness.service.register(deviceToken: ServiceHarness.token)
        }

        harness.client.onRegister { registration throws(PushNotificationError) in
            PushDevice.fixture(appID: UUID(), registration: registration)
        }
        let outcome = try await harness.service.identify(userId: "u-1")
        #expect(outcome.device?.userId == "u-1")
        #expect(harness.registrations.last?.userId == "u-1")
    }

    // MARK: Unregister

    @Test("unregister deletes, opts out, and later tokens are not sent until resumed")
    func unregisterOptOut() async throws {
        let harness = ServiceHarness()
        try await harness.service.register(deviceToken: ServiceHarness.token)
        try await harness.service.unregister()

        #expect(harness.client.calls.last == .unregister(token: ServiceHarness.tokenHex))
        #expect(harness.store.storedState.isOptedOut)
        #expect(harness.store.storedState.registration == nil)

        #expect(try await harness.service.register(deviceToken: ServiceHarness.token) == .optedOut)
        #expect(try await harness.service.identify(userId: "u-1") == .optedOut)
        #expect(harness.registrations.count == 1)
        await #expect(throws: PushNotificationError.notRegistered) {
            try await harness.service.sendTestNotification()
        }

        let resumed = try await harness.service.resumeRegistration()
        #expect(resumed.device?.userId == "u-1")
        #expect(harness.registrations.count == 2)
    }

    @Test("unregister treats not_found as done")
    func unregisterNotFound() async throws {
        let harness = ServiceHarness()
        try await harness.service.register(deviceToken: ServiceHarness.token)
        harness.client.onUnregister { _ throws(PushNotificationError) in
            throw .server(OpenPushHubAPIError(statusCode: 404, code: .notFound, reason: "unknown"))
        }
        try await harness.service.unregister()
        #expect(harness.store.storedState.isOptedOut)
    }

    // MARK: Test push

    @Test("test push before registration throws notRegistered")
    func testNotRegistered() async {
        let harness = ServiceHarness()
        await #expect(throws: PushNotificationError.notRegistered) {
            try await harness.service.sendTestNotification()
        }
        #expect(harness.client.calls.isEmpty)
    }

    @Test("test push returns APNs' outcome", arguments: [
        PushTestResult.fixture(deliveryStatus: .sent),
        PushTestResult.fixture(deliveryStatus: .invalidToken, reason: "BadDeviceToken", httpStatus: 400),
        PushTestResult.fixture(deliveryStatus: .failed, reason: "TopicDisallowed", httpStatus: 400)
    ])
    func testOutcome(expected: PushTestResult) async throws {
        let harness = ServiceHarness()
        try await harness.service.register(deviceToken: ServiceHarness.token)
        harness.client.onTest { _, _ throws(PushNotificationError) in expected }

        let result = try await harness.service.sendTestNotification(title: "T", body: "B")
        #expect(result == expected)
        #expect(result.isAccepted == (expected.deliveryStatus == .sent))
        #expect(harness.client.calls.last == .test(
            token: ServiceHarness.tokenHex,
            PushTestRequest(title: "T", body: "B")
        ))
    }

    @Test("silent test push: background and data reach the client")
    func silentTestPush() async throws {
        let harness = ServiceHarness()
        try await harness.service.register(deviceToken: ServiceHarness.token)
        _ = try await harness.service.sendTestNotification(
            background: true,
            data: ["kind": .string("refresh")]
        )
        #expect(harness.client.calls.last == .test(
            token: ServiceHarness.tokenHex,
            PushTestRequest(isBackground: true, data: ["kind": .string("refresh")])
        ))
    }

    @Test("test push 429 is surfaced with Retry-After, never retried")
    func testRateLimited() async throws {
        let harness = ServiceHarness()
        try await harness.service.register(deviceToken: ServiceHarness.token)
        harness.client
            .onTest { _, _ throws(PushNotificationError) in throw .rateLimited(retryAfter: .seconds(10)) }

        await #expect(throws: PushNotificationError.rateLimited(retryAfter: .seconds(10))) {
            try await harness.service.sendTestNotification()
        }
        #expect(harness.client.calls.count(where: { if case .test = $0 { true } else { false } }) == 1)
        #expect(harness.sleeper.recorded.isEmpty)
    }

    // MARK: Retry

    @Test("transient failures are retried with exponential backoff")
    func retryTransient() async throws {
        let harness = ServiceHarness()
        let failures = Mutex(2)
        harness.client.onRegister { registration throws(PushNotificationError) in
            let shouldFail = failures.withLock { remaining in
                defer { remaining -= 1 }
                return remaining > 0
            }
            if shouldFail {
                throw .server(OpenPushHubAPIError(statusCode: 503, code: .unavailable, reason: "busy"))
            }
            return PushDevice.fixture(appID: UUID(), registration: registration)
        }
        let outcome = try await harness.service.register(deviceToken: ServiceHarness.token)
        #expect(outcome.device != nil)
        #expect(harness.registrations.count == 3)
        #expect(harness.sleeper.recorded == [.milliseconds(100), .milliseconds(200)])
    }

    @Test("Retry-After is honoured when retrying a 429")
    func retryAfterHonoured() async throws {
        let harness = ServiceHarness()
        let failed = Mutex(false)
        harness.client.onRegister { registration throws(PushNotificationError) in
            if !failed
                .withLock({ defer { $0 = true }; return $0 }) { throw .rateLimited(retryAfter: .seconds(2)) }
            return PushDevice.fixture(appID: UUID(), registration: registration)
        }
        try await harness.service.register(deviceToken: ServiceHarness.token)
        #expect(harness.sleeper.recorded == [.seconds(2)])
    }

    @Test("validation errors are not retried")
    func noRetryOnClientError() async {
        let harness = ServiceHarness()
        harness.client.onRegister { _ throws(PushNotificationError) in
            throw .server(OpenPushHubAPIError(statusCode: 422, code: .validationFailed, reason: "bad"))
        }
        await #expect(throws: PushNotificationError.self) {
            try await harness.service.register(deviceToken: ServiceHarness.token)
        }
        #expect(harness.registrations.count == 1)
        #expect(harness.sleeper.recorded.isEmpty)
    }

    @Test("the retry policy gives up after maxAttempts")
    func retryGivesUp() async {
        let harness = ServiceHarness()
        harness.client.onRegister { _ throws(PushNotificationError) in throw .network(
            code: -1_001,
            message: "timeout"
        ) }
        await #expect(throws: PushNotificationError.network(code: -1_001, message: "timeout")) {
            try await harness.service.register(deviceToken: ServiceHarness.token)
        }
        #expect(harness.registrations.count == 3)
    }

    // MARK: Ordering

    @Test("concurrent calls run one at a time, in order")
    func serialized() async throws {
        let harness = ServiceHarness()
        try await harness.service.register(deviceToken: ServiceHarness.token)
        await withTaskGroup(of: Void.self) { group in
            for index in 0 ..< 20 {
                group.addTask { _ = try? await harness.service.identify(userId: "u-\(index)") }
            }
        }
        // Whatever the interleaving, the persisted user is the one OpenPushHub got last.
        let last = harness.updates.last
        let stored = harness.store.storedState
        #expect(try last == DeviceUpdate(userId: .set(#require(stored.userId))))
        #expect(stored.registration?.userId == stored.userId)
    }
}

@Suite("UserDefaultsPushTokenStore")
struct UserDefaultsStoreTests {
    @Test("round-trips the state")
    func roundTrip() throws {
        let suite = "push-notification-kit-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsPushTokenStore(defaults: defaults)
        #expect(store.loadState() == PushRegistrationState())

        let state = PushRegistrationState(
            deviceToken: "abcd",
            userId: "u-1",
            registration: DeviceRegistration(token: "abcd", apnsEnvironment: .production, userId: "u-1"),
            registeredAt: Date(timeIntervalSince1970: 1_798_531_200),
            scope: "https://openpushhub.test|X",
            isOptedOut: true
        )
        store.saveState(state)
        #expect(UserDefaultsPushTokenStore(defaults: defaults).loadState() == state)
    }
}
