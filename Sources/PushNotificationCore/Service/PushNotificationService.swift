import Foundation

/// Keeps this installation's OpenPushHub device in sync: token, user, opt-out.
///
/// ## Policy
///
/// - ``register(deviceToken:)`` works without a user (an anonymous device receives app-wide pushes). It is
///   cheap to call at every launch: an identical registration made less than ``refreshInterval`` ago is
///   skipped (``PushRegistrationOutcome/unchanged``). A new APNs token is registered with the current user.
/// - ``identify(userId:)`` attaches the user with `PATCH /v1/devices/{token}`. Without a registered token
///   yet, the user is saved and sent with the next registration (``PushRegistrationOutcome/pending``).
/// - ``logout()`` detaches the user (`userId: null`). The device **keeps receiving app-wide pushes**; call
///   ``unregister()`` for "no pushes at all".
/// - When PATCH answers `not_found` (token unknown to OpenPushHub) or `conflict` (device no longer active),
/// the
///   service falls back to a full registration carrying the user.
/// - ``unregister()`` deletes the device and opts out: later tokens are remembered but not sent until
///   ``resumeRegistration()``.
/// - The user and the last registration are persisted in the ``PushTokenStore``, so they survive relaunches.
/// - Operations run one at a time, in call order. Transient failures are retried per ``RetryPolicy``.
public actor PushNotificationService {
    private let configuration: PushNotificationConfiguration
    private let client: any OpenPushHubAPIClient
    private let store: any PushTokenStore
    private let environmentProvider: any APNsEnvironmentProviding
    private let contextProvider: any DeviceContextProviding
    private let retryPolicy: RetryPolicy
    private let logger: any PushNotificationLogging
    private let sleep: @Sendable (Duration) async throws -> Void
    private let now: @Sendable () -> Date
    /// An identical registration younger than this is not sent again.
    public let refreshInterval: TimeInterval

    private var state: PushRegistrationState
    private var tail: Task<Void, Never>?

    /// Creates a service.
    ///
    /// - Parameters:
    ///   - configuration: OpenPushHub URL, app id, client key.
    ///   - client: The OpenPushHub API.
    ///   - store: Where the state persists.
    ///   - environmentProvider: The APNs environment, unless the configuration forces one.
    ///   - contextProvider: Locale, versions, model.
    ///   - retryPolicy: Retries of transient failures.
    ///   - refreshInterval: An identical registration younger than this is skipped (24 h by default).
    ///   - logger: Log sink.
    ///   - sleep: Waits between retries (`Task.sleep` by default).
    ///   - now: The clock.
    public init(
        configuration: PushNotificationConfiguration,
        client: any OpenPushHubAPIClient,
        store: any PushTokenStore,
        environmentProvider: any APNsEnvironmentProviding,
        contextProvider: any DeviceContextProviding,
        retryPolicy: RetryPolicy = .default,
        refreshInterval: TimeInterval = 24 * 60 * 60,
        logger: any PushNotificationLogging = SilentPushNotificationLogger(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.configuration = configuration
        self.client = client
        self.store = store
        self.environmentProvider = environmentProvider
        self.contextProvider = contextProvider
        self.retryPolicy = retryPolicy
        self.refreshInterval = refreshInterval
        self.logger = logger
        self.sleep = sleep
        self.now = now
        var loaded = store.loadState()
        if loaded.scope != Self.scope(of: configuration) {
            // Another OpenPushHub app or instance: what it registered means nothing here.
            loaded.registration = nil
            loaded.registeredAt = nil
            loaded.scope = nil
        }
        self.state = loaded
    }

    /// The current persisted state.
    public var currentState: PushRegistrationState {
        state
    }

    /// The user attached to (or waiting for) the registration.
    public var currentUserID: String? {
        state.userId
    }

    /// The token OpenPushHub knows, `nil` when not registered.
    public var registeredToken: String? {
        state.registration?.token
    }

    // MARK: - Operations

    /// Registers the APNs token (anonymous, or with the current user).
    ///
    /// - Parameter deviceToken: The token from `didRegisterForRemoteNotificationsWithDeviceToken`.
    /// - Returns: ``PushRegistrationOutcome/registered(_:)``, ``PushRegistrationOutcome/unchanged`` or
    ///   ``PushRegistrationOutcome/optedOut``.
    @discardableResult
    public func register(deviceToken: Data) async throws(PushNotificationError) -> PushRegistrationOutcome {
        try await register(tokenHex: deviceToken.pushTokenHex)
    }

    /// Registers a token already in hexadecimal.
    @discardableResult
    public func register(tokenHex: String) async throws(PushNotificationError) -> PushRegistrationOutcome {
        let token = tokenHex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !token.isEmpty else { throw .invalidDeviceToken }

        return try await serialized { service throws(PushNotificationError) in
            service.state.deviceToken = token
            service.persist()
            guard !service.state.isOptedOut else {
                service.logger.log(.info, "Token \(maskedToken(token)) kept, not sent: opted out")
                return .optedOut
            }

            return try await service.performRegistration(token: token, force: false)
        }
    }

    /// Attaches the user to this device.
    ///
    /// - Parameter userId: Your user identifier (1–256 characters). Avoid personal data such as an email.
    /// - Returns: ``PushRegistrationOutcome/registered(_:)``, ``PushRegistrationOutcome/unchanged``,
    ///   ``PushRegistrationOutcome/pending`` (no token yet) or ``PushRegistrationOutcome/optedOut``.
    @discardableResult
    public func identify(userId: String) async throws(PushNotificationError) -> PushRegistrationOutcome {
        let user = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty, user.count <= 256 else { throw .invalidUserID }

        return try await serialized { service throws(PushNotificationError) in
            service.state.userId = user
            service.persist()
            return try await service.syncUser(.set(user))
        }
    }

    /// Detaches the user. The device stays registered and keeps receiving app-wide pushes.
    @discardableResult
    public func logout() async throws(PushNotificationError) -> PushRegistrationOutcome {
        try await serialized { service throws(PushNotificationError) in
            service.state.userId = nil
            service.persist()
            return try await service.syncUser(.clear)
        }
    }

    /// Deletes the device from OpenPushHub (no pushes at all) and opts out until ``resumeRegistration()``.
    public func unregister() async throws(PushNotificationError) {
        try await serialized { service throws(PushNotificationError) in
            if let token = service.state.registration?.token {
                do throws(PushNotificationError) {
                    try await service.withRetry { client throws(PushNotificationError) in
                        try await client.unregisterDevice(token: token)
                    }
                } catch let PushNotificationError.server(error) where error.code == .notFound {
                    // Already gone: same result.
                }
                service.logger.log(.info, "Unregistered \(maskedToken(token))")
            }
            service.state.registration = nil
            service.state.registeredAt = nil
            service.state.scope = nil
            service.state.isOptedOut = true
            service.persist()
        }
    }

    /// Opts back in after ``unregister()`` and registers the latest token, if any.
    @discardableResult
    public func resumeRegistration() async throws(PushNotificationError) -> PushRegistrationOutcome {
        try await serialized { service throws(PushNotificationError) in
            service.state.isOptedOut = false
            service.persist()
            guard let token = service.state.deviceToken else { return .pending }

            return try await service.performRegistration(token: token, force: true)
        }
    }

    /// Sends a test notification described by `request`. Not retried.
    ///
    /// - Throws: ``PushNotificationError/notRegistered`` without a registration,
    ///   ``PushNotificationError/rateLimited(retryAfter:)`` (1 test per device per 10 s),
    ///   ``PushNotificationError/server(_:)`` (422 for a silent test with a title or body, or data over 4
    /// KB).
    public func sendTestNotification(_ request: PushTestRequest) async throws(PushNotificationError)
        -> PushTestResult {
        try await serialized { service throws(PushNotificationError) in
            guard let token = service.state.registration?.token else { throw .notRegistered }

            let result = try await service.client.sendTestNotification(token: token, request)
            service.logger.log(
                .info,
                "Test push \(result.pushID): \(result.deliveryStatus?.rawValue ?? "no delivery") \(result.reason ?? "")"
            )
            return result
        }
    }

    // MARK: - Internals

    private func performRegistration(
        token: String,
        force: Bool
    ) async throws(PushNotificationError) -> PushRegistrationOutcome {
        let registration = makeRegistration(token: token)
        if !force, registration == state.registration, let registeredAt = state.registeredAt,
           now().timeIntervalSince(registeredAt) < refreshInterval {
            return .unchanged
        }
        let device = try await withRetry { client throws(PushNotificationError) in
            try await client.registerDevice(registration)
        }
        state.registration = registration
        state.registeredAt = now()
        state.scope = Self.scope(of: configuration)
        persist()
        logger.log(
            .info,
            "Registered \(maskedToken(token)) \(registration.userId == nil ? "anonymous" : "with a user")"
        )
        return .registered(device)
    }

    private func syncUser(_ update: FieldUpdate<String>) async throws(PushNotificationError)
        -> PushRegistrationOutcome {
        guard !state.isOptedOut else { return .optedOut }
        guard let registration = state.registration else {
            // Never registered here: a known token (an earlier registration failed) is registered now,
            // otherwise the user waits for the token.
            guard let token = state.deviceToken else { return .pending }

            return try await performRegistration(token: token, force: true)
        }

        if registration.userId == state.userId {
            return .unchanged
        }
        let token = registration.token
        do throws(PushNotificationError) {
            let device = try await withRetry { client throws(PushNotificationError) in
                try await client.updateDevice(token: token, DeviceUpdate(userId: update))
            }
            // Read first: in an optional-chaining assignment the right side runs inside the write access.
            let user = state.userId
            state.registration?.userId = user
            state.registeredAt = now()
            persist()
            logger.log(
                .info,
                "Device \(maskedToken(token)) \(state.userId == nil ? "detached from" : "attached to") its user"
            )
            return .registered(device)
        } catch let PushNotificationError.server(error)
            where error.code == .notFound || error.code == .conflict {
            logger.log(.warning, "PATCH \(maskedToken(token)) answered \(error.code): registering again")
            return try await performRegistration(token: token, force: true)
        }
    }

    private func makeRegistration(token: String) -> DeviceRegistration {
        let context = contextProvider.currentContext()
        return DeviceRegistration(
            token: token,
            platform: .ios,
            apnsEnvironment: configuration.apnsEnvironment ?? environmentProvider.currentEnvironment(),
            userId: state.userId,
            locale: context.locale,
            appVersion: context.appVersion,
            osVersion: context.osVersion,
            deviceModel: context.deviceModel
        )
    }

    private func withRetry<T: Sendable>(
        _ operation: (any OpenPushHubAPIClient) async throws(PushNotificationError) -> T
    ) async throws(PushNotificationError) -> T {
        var attempt = 1
        while true {
            do {
                return try await operation(client)
            } catch {
                guard let delay = retryPolicy.delay(after: attempt, for: error) else { throw error }

                logger.log(
                    .warning,
                    "Attempt \(attempt) failed (\(error.localizedDescription)), retrying in \(delay)"
                )
                do {
                    try await sleep(delay)
                } catch {
                    throw .network(code: URLError.cancelled.rawValue, message: "cancelled")
                }
                attempt += 1
            }
        }
    }

    private func persist() {
        store.saveState(state)
    }

    /// Runs operations one after another in call order, even across suspension points.
    private func serialized<T: Sendable>(
        _ operation: @escaping @Sendable (isolated PushNotificationService) async throws(
            PushNotificationError
        )
            -> T
    ) async throws(PushNotificationError) -> T {
        let previous = tail
        let task = Task<T, any Error> {
            await previous?.value
            return try await operation(self)
        }
        tail = Task { _ = await task.result }
        do {
            return try await task.value
        } catch let error as PushNotificationError {
            throw error
        } catch {
            throw .invalidResponse("\(error)")
        }
    }

    static func scope(of configuration: PushNotificationConfiguration) -> String {
        "\(configuration.baseURL.absoluteString)|\(configuration.appID.uuidString)"
    }
}

extension PushNotificationService {
    /// Sends a visible test notification to this device and returns APNs' answer. Not retried.
    ///
    /// - Throws: ``PushNotificationError/notRegistered`` without a registration,
    ///   ``PushNotificationError/rateLimited(retryAfter:)`` (1 test per device per 10 s).
    public func sendTestNotification(
        title: String? = nil,
        body: String? = nil
    ) async throws(PushNotificationError) -> PushTestResult {
        try await sendTestNotification(PushTestRequest(title: title, body: body))
    }

    /// Sends a test notification; `background: true` sends a silent one (no alert) that the app receives
    /// through its background handler. Not retried.
    ///
    /// - Parameters:
    ///   - background: Silent background push instead of an alert.
    ///   - data: Custom data delivered with the push.
    public func sendTestNotification(
        background: Bool,
        data: [String: PushPayloadValue] = [:]
    ) async throws(PushNotificationError) -> PushTestResult {
        try await sendTestNotification(PushTestRequest(isBackground: background, data: data))
    }
}
