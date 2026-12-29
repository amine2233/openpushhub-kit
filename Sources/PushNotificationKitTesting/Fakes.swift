import Foundation
@_spi(Testing) @_exported import PushNotificationCore
import Synchronization

// MARK: - API client

/// A scriptable ``PushHubAPIClient`` that records every call.
///
/// Each endpoint answers with its handler; the defaults succeed with a device built from the request.
public final class FakePushHubAPIClient: PushHubAPIClient, Sendable {
    /// One recorded call.
    public enum Call: Sendable, Hashable {
        /// `POST /v1/devices`.
        case register(DeviceRegistration)
        /// `PATCH /v1/devices/{token}`.
        case update(token: String, DeviceUpdate)
        /// `DELETE /v1/devices/{token}`.
        case unregister(token: String)
        /// `POST /v1/devices/{token}/test`.
        case test(token: String, title: String?, body: String?)
    }

    /// Answers `POST /v1/devices`.
    public typealias RegisterHandler = @Sendable (DeviceRegistration) throws(PushNotificationError)
        -> PushDevice
    /// Answers `PATCH /v1/devices/{token}`.
    public typealias UpdateHandler = @Sendable (String, DeviceUpdate) throws(PushNotificationError)
        -> PushDevice
    /// Answers `DELETE /v1/devices/{token}`.
    public typealias UnregisterHandler = @Sendable (String) throws(PushNotificationError) -> Void
    /// Answers `POST /v1/devices/{token}/test`.
    public typealias TestHandler = @Sendable (String, String?, String?) throws(PushNotificationError)
        -> PushTestResult

    private struct State {
        var calls: [Call] = []
        var register: RegisterHandler
        var update: UpdateHandler
        var unregister: UnregisterHandler
        var test: TestHandler
    }

    private let state: Mutex<State>

    /// The app id of the devices the default handlers return.
    public let appID: UUID

    /// Creates a fake whose endpoints all succeed.
    public init(appID: UUID = UUID()) {
        self.appID = appID
        self.state = Mutex(State(
            register: { registration in PushDevice.fixture(appID: appID, registration: registration) },
            update: { token, update in
                var device = PushDevice.fixture(appID: appID, token: token)
                if case let .set(user) = update.userId { device.userId = user }
                return device
            },
            unregister: { _ in },
            test: { _, _, _ in PushTestResult.fixture() }
        ))
    }

    /// Every call so far, in order.
    public var calls: [Call] {
        state.withLock { $0.calls }
    }

    /// Forgets the recorded calls.
    public func clearCalls() {
        state.withLock { $0.calls.removeAll() }
    }

    /// Replaces the `POST /v1/devices` handler.
    public func onRegister(_ handler: @escaping RegisterHandler) {
        state.withLock { $0.register = handler }
    }

    /// Replaces the `PATCH /v1/devices/{token}` handler.
    public func onUpdate(_ handler: @escaping UpdateHandler) {
        state.withLock { $0.update = handler }
    }

    /// Replaces the `DELETE /v1/devices/{token}` handler.
    public func onUnregister(_ handler: @escaping UnregisterHandler) {
        state.withLock { $0.unregister = handler }
    }

    /// Replaces the test push handler.
    public func onTest(_ handler: @escaping TestHandler) {
        state.withLock { $0.test = handler }
    }

    public func registerDevice(_ registration: DeviceRegistration) async throws(PushNotificationError)
        -> PushDevice {
        let handler = state.withLock { state in
            state.calls.append(.register(registration))
            return state.register
        }
        return try handler(registration)
    }

    public func updateDevice(
        token: String,
        _ update: DeviceUpdate
    ) async throws(PushNotificationError) -> PushDevice {
        let handler = state.withLock { state in
            state.calls.append(.update(token: token, update))
            return state.update
        }
        return try handler(token, update)
    }

    public func unregisterDevice(token: String) async throws(PushNotificationError) {
        let handler = state.withLock { state in
            state.calls.append(.unregister(token: token))
            return state.unregister
        }
        try handler(token)
    }

    public func sendTestNotification(
        token: String,
        title: String?,
        body: String?
    ) async throws(PushNotificationError) -> PushTestResult {
        let handler = state.withLock { state in
            state.calls.append(.test(token: token, title: title, body: body))
            return state.test
        }
        return try handler(token, title, body)
    }
}

// MARK: - Store

/// A ``PushTokenStore`` in memory.
public final class InMemoryPushTokenStore: PushTokenStore, Sendable {
    private let state: Mutex<PushRegistrationState>
    private let saves = Mutex(0)

    /// Creates a store holding `initial`.
    public init(_ initial: PushRegistrationState = PushRegistrationState()) {
        self.state = Mutex(initial)
    }

    /// The stored state.
    public var storedState: PushRegistrationState {
        state.withLock { $0 }
    }

    /// How many times the state was saved.
    public var saveCount: Int {
        saves.withLock { $0 }
    }

    public func loadState() -> PushRegistrationState {
        state.withLock { $0 }
    }

    public func saveState(_ newState: PushRegistrationState) {
        state.withLock { $0 = newState }
        saves.withLock { $0 += 1 }
    }
}

// MARK: - Authorization

/// A scriptable ``PushAuthorizationProviding``.
public final class FakePushAuthorizationProvider: PushAuthorizationProviding, Sendable {
    private struct State {
        var granted: Bool
        var status: PushAuthorizationStatus
        var requestedOptions: [PushAuthorizationOptions] = []
        var remoteRegistrations = 0
    }

    private let state: Mutex<State>

    /// Creates a provider answering `granted` and reporting `status`.
    public init(granted: Bool = true, status: PushAuthorizationStatus = .notDetermined) {
        self.state = Mutex(State(granted: granted, status: status))
    }

    /// The options of every request.
    public var requestedOptions: [PushAuthorizationOptions] {
        state.withLock { $0.requestedOptions }
    }

    /// How many times an APNs token was asked for.
    public var remoteRegistrationCount: Int {
        state.withLock { $0.remoteRegistrations }
    }

    public func requestAuthorization(options: PushAuthorizationOptions) async throws -> Bool {
        state.withLock { state in
            state.requestedOptions.append(options)
            state.status = state.granted ? .authorized : .denied
            return state.granted
        }
    }

    public func authorizationStatus() async -> PushAuthorizationStatus {
        state.withLock { $0.status }
    }

    public func registerForRemoteNotifications() async {
        state.withLock { $0.remoteRegistrations += 1 }
    }
}

// MARK: - Logger

/// A ``PushNotificationLogging`` keeping every message.
public final class RecordingPushLogger: PushNotificationLogging, Sendable {
    private let entries = Mutex<[(PushLogLevel, String)]>([])

    /// Creates the logger.
    public init() {}

    /// The messages, in order.
    public var messages: [String] {
        entries.withLock { $0.map(\.1) }
    }

    public func log(_ level: PushLogLevel, _ message: String) {
        entries.withLock { $0.append((level, message)) }
    }
}

// MARK: - Fixtures

extension PushDevice {
    /// A device for tests and previews.
    public static func fixture(
        id: UUID = UUID(),
        appID: UUID = UUID(),
        token: String = String(repeating: "ab", count: 32),
        userId: String? = nil,
        status: PushDeviceStatus = .active
    ) -> PushDevice {
        PushDevice(
            id: id,
            appId: appID,
            token: token,
            apnsEnvironment: .sandbox,
            userId: userId,
            status: status
        )
    }

    /// The device PushHub would return for `registration`.
    public static func fixture(appID: UUID, registration: DeviceRegistration) -> PushDevice {
        PushDevice(
            id: UUID(),
            appId: appID,
            platform: registration.platform,
            token: registration.token,
            apnsEnvironment: registration.apnsEnvironment,
            userId: registration.userId,
            locale: registration.locale,
            appVersion: registration.appVersion,
            osVersion: registration.osVersion,
            deviceModel: registration.deviceModel
        )
    }
}

extension PushTestResult {
    /// A test result; accepted by APNs unless told otherwise.
    public static func fixture(
        deliveryStatus: PushDeliveryStatus = .sent,
        reason: String? = nil,
        httpStatus: Int? = 200
    ) -> PushTestResult {
        PushTestResult(
            pushID: UUID(),
            pushStatus: deliveryStatus == .sent ? .completed : .failed,
            deliveryStatus: deliveryStatus,
            reason: reason,
            httpStatus: httpStatus,
            providerMessageID: deliveryStatus == .sent ? UUID().uuidString : nil
        )
    }
}

extension PushNotificationConfiguration {
    /// A valid configuration pointing at `https://pushhub.test`.
    public static func fixture(
        baseURL: URL = URL(string: "https://pushhub.test")!,
        appID: UUID = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!,
        apnsEnvironment: APNsEnvironment? = nil
    ) -> PushNotificationConfiguration {
        // The values are valid: force-try is safe here.
        try! PushNotificationConfiguration(
            baseURL: baseURL,
            appID: appID,
            clientKey: "pk_TestClientKey0123456789abcdefgh",
            apnsEnvironment: apnsEnvironment
        )
    }
}

extension PushNotificationDependencies {
    /// Fakes for every dependency: no network, memory store, `sandbox`, a fixed device, no retries.
    public static func fake(
        client: FakePushHubAPIClient = FakePushHubAPIClient(),
        store: InMemoryPushTokenStore = InMemoryPushTokenStore(),
        authorization: FakePushAuthorizationProvider? = FakePushAuthorizationProvider(),
        logger: any PushNotificationLogging = SilentPushNotificationLogger()
    ) -> PushNotificationDependencies {
        PushNotificationDependencies(
            client: client,
            store: store,
            apnsEnvironment: FixedAPNsEnvironmentProvider(.sandbox),
            deviceContext: FixedDeviceContextProvider(DeviceContext(
                locale: "fr-FR",
                appVersion: "1.0 (1)",
                osVersion: "iOS 18.0",
                deviceModel: "iPhone17,1"
            )),
            authorization: authorization,
            retryPolicy: .none,
            logger: logger
        )
    }
}

extension PushNotifications {
    /// Forgets the configuration and finishes the streams so the next test can configure again.
    /// Tests touching ``PushNotifications/shared`` must not run in parallel (use `.serialized`).
    public func resetForTesting() {
        _resetForTesting()
    }
}
