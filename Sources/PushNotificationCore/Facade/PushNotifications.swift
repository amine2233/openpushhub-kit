import Foundation
import Synchronization

/// A registration-related event, for UI that wants to follow what the app delegate forwarded.
public enum PushRegistrationEvent: Sendable, Hashable {
    /// A device token was handled.
    case outcome(PushRegistrationOutcome)
    /// Registering failed (APNs or OpenPushHub).
    case failure(PushNotificationError)
}

/// The SDK's single entry point, Firebase Messaging style.
///
/// Configure it exactly once at launch, then use ``shared`` everywhere:
///
/// ```swift
/// PushNotifications.configure(try PushNotificationConfiguration(bundle: .main))   // PushNotificationKit
/// try await PushNotifications.shared.requestAuthorization()
/// try await PushNotifications.shared.identify(userId: "u-123")
/// ```
///
/// - Calling `configure` a second time is a programming error: `assertionFailure` in DEBUG builds, ignored
///   (the first configuration stays) in release builds.
/// - Using ``shared`` before `configure` never crashes: the async methods throw
///   ``PushNotificationError/notConfigured``.
/// - The type is `Sendable` and every member may be called from any thread or task. It is a thin facade
///   over ``PushNotificationService``, built at configure time from ``PushNotificationDependencies``.
public final class PushNotifications: Sendable {
    /// The shared instance.
    public static let shared = PushNotifications()

    private struct Storage {
        var configuration: PushNotificationConfiguration?
        var service: PushNotificationService?
        var authorization: (any PushAuthorizationProviding)?
        var logger: any PushNotificationLogging = SilentPushNotificationLogger()
        var backgroundHandler: PushBackgroundNotificationHandler?
    }

    private let storage = Mutex(Storage())
    private let misuse: @Sendable (String) -> Void
    private let opened = EventBroadcaster<PushNotificationPayload>()
    private let received = EventBroadcaster<PushNotificationPayload>()
    private let background = EventBroadcaster<PushNotificationPayload>()
    private let registration = EventBroadcaster<PushRegistrationEvent>(capacity: 8)

    init(misuse: @escaping @Sendable (String) -> Void = { message in assertionFailure(message) }) {
        self.misuse = misuse
    }

    // MARK: - Configuration

    /// Configures the shared instance with explicit dependencies (custom store, fakes, Linux…).
    /// PushNotificationKit adds `configure(_:)` and `configure()` with the platform defaults.
    ///
    /// - Parameters:
    ///   - configuration: OpenPushHub URL, app id, client key.
    ///   - dependencies: The implementations to use.
    /// - Returns: `false` when the instance was already configured (the call is ignored).
    @discardableResult
    public static func configure(
        _ configuration: PushNotificationConfiguration,
        dependencies: PushNotificationDependencies
    ) -> Bool {
        shared.configure(configuration, dependencies: dependencies)
    }

    /// Configures this instance; a second call is reported to `misuse` and ignored.
    @discardableResult
    func configure(
        _ configuration: PushNotificationConfiguration,
        dependencies: PushNotificationDependencies
    ) -> Bool {
        let service = PushNotificationService(
            configuration: configuration,
            client: dependencies.client,
            store: dependencies.store,
            environmentProvider: dependencies.apnsEnvironment,
            contextProvider: dependencies.deviceContext,
            retryPolicy: dependencies.retryPolicy,
            refreshInterval: dependencies.refreshInterval,
            logger: dependencies.logger
        )
        let accepted = storage.withLock { storage in
            guard storage.service == nil else { return false }

            storage.configuration = configuration
            storage.service = service
            storage.authorization = dependencies.authorization
            storage.logger = dependencies.logger
            return true
        }
        if accepted {
            dependencies.logger.log(.info, "Configured \(configuration)")
        } else {
            misuse(
                "PushNotifications.configure(_:) was called more than once; the first configuration is kept."
            )
        }
        return accepted
    }

    /// Whether `configure` was called.
    public var isConfigured: Bool {
        storage.withLock { $0.service != nil }
    }

    /// The active configuration, `nil` before `configure`.
    public var configuration: PushNotificationConfiguration? {
        storage.withLock { $0.configuration }
    }

    /// The underlying service.
    ///
    /// - Throws: ``PushNotificationError/notConfigured``.
    public func service() throws(PushNotificationError) -> PushNotificationService {
        guard let service = storage.withLock({ $0.service }) else { throw .notConfigured }

        return service
    }

    // MARK: - Permission

    /// Asks for notification permission, then for an APNs token when granted.
    ///
    /// - Parameter options: What to ask for, alert + badge + sound by default.
    /// - Returns: Whether the user granted it.
    @discardableResult
    public func requestAuthorization(options: PushAuthorizationOptions =
        .standard) async throws(PushNotificationError) -> Bool {
        let authorization = try authorizationProvider()
        let granted: Bool
        do {
            granted = try await authorization.requestAuthorization(options: options)
        } catch {
            throw .apnsRegistrationFailed(error.localizedDescription)
        }
        if granted {
            await authorization.registerForRemoteNotifications()
        }
        return granted
    }

    /// The current notification permission.
    public func authorizationStatus() async throws(PushNotificationError) -> PushAuthorizationStatus {
        try await (authorizationProvider()).authorizationStatus()
    }

    /// Asks APNs for a token without asking for permission (silent pushes, or permission already given).
    public func registerForRemoteNotifications() async throws(PushNotificationError) {
        try await (authorizationProvider()).registerForRemoteNotifications()
    }

    private func authorizationProvider() throws(PushNotificationError) -> any PushAuthorizationProviding {
        let (configured, authorization) = storage.withLock { ($0.service != nil, $0.authorization) }
        guard configured else { throw .notConfigured }
        guard let authorization else { throw .authorizationUnavailable }

        return authorization
    }

    // MARK: - Registration

    /// Registers the APNs token. See ``PushNotificationService/register(deviceToken:)``.
    @discardableResult
    public func register(deviceToken: Data) async throws(PushNotificationError) -> PushRegistrationOutcome {
        try await service().register(deviceToken: deviceToken)
    }

    /// Attaches the user. See ``PushNotificationService/identify(userId:)``.
    @discardableResult
    public func identify(userId: String) async throws(PushNotificationError) -> PushRegistrationOutcome {
        try await service().identify(userId: userId)
    }

    /// Detaches the user; the device keeps receiving app-wide pushes. See
    /// ``PushNotificationService/logout()``.
    @discardableResult
    public func logout() async throws(PushNotificationError) -> PushRegistrationOutcome {
        try await service().logout()
    }

    /// Deletes the device (no pushes at all) and opts out. See ``PushNotificationService/unregister()``.
    public func unregister() async throws(PushNotificationError) {
        try await service().unregister()
    }

    /// Opts back in after ``unregister()``.
    @discardableResult
    public func resumeRegistration() async throws(PushNotificationError) -> PushRegistrationOutcome {
        try await service().resumeRegistration()
    }

    /// Sends a test notification to this device and returns APNs' answer.
    ///
    /// - Throws: ``PushNotificationError/notConfigured``, ``PushNotificationError/notRegistered``,
    ///   ``PushNotificationError/rateLimited(retryAfter:)``, ``PushNotificationError/server(_:)``.
    public func sendTestNotification(
        title: String? = nil,
        body: String? = nil
    ) async throws(PushNotificationError) -> PushTestResult {
        try await service().sendTestNotification(title: title, body: body)
    }

    /// Sends a test notification to this device; `background: true` sends a **silent** push (no alert, APNs
    /// priority 5) that comes back through ``onBackgroundNotification(_:)`` / ``backgroundNotifications``.
    ///
    /// ```swift
    /// let result = try await PushNotifications.shared.sendTestNotification(background: true, data: ["kind":
    /// .string("refresh")])
    /// ```
    ///
    /// `result` is APNs' answer; whether iOS wakes the app is up to iOS (see Apple's limits on silent
    /// pushes).
    public func sendTestNotification(
        background: Bool,
        data: [String: PushPayloadValue] = [:]
    ) async throws(PushNotificationError) -> PushTestResult {
        try await service().sendTestNotification(background: background, data: data)
    }

    /// Sends the test notification described by `request` (visible or silent, with custom data).
    public func sendTestNotification(_ request: PushTestRequest) async throws(PushNotificationError)
        -> PushTestResult {
        try await service().sendTestNotification(request)
    }

    /// The persisted registration state.
    public func currentState() async throws(PushNotificationError) -> PushRegistrationState {
        let service = try service()
        return await service.currentState
    }

    // MARK: - App delegate forwarding

    /// Forwards a token from `didRegisterForRemoteNotificationsWithDeviceToken` (fire and forget). The
    /// outcome or the error is published on ``registrationEvents``.
    public func handleDeviceToken(_ deviceToken: Data) {
        Task {
            do throws(PushNotificationError) {
                let outcome = try await register(deviceToken: deviceToken)
                registration.send(.outcome(outcome))
            } catch {
                log(.error, "Registration failed: \(error.localizedDescription)")
                registration.send(.failure(error))
            }
        }
    }

    /// Forwards `didFailToRegisterForRemoteNotificationsWithError` (published on ``registrationEvents``).
    public func handleRegistrationFailure(_ error: any Error) {
        log(.error, "APNs registration failed: \(error.localizedDescription)")
        registration.send(.failure(.apnsRegistrationFailed(error.localizedDescription)))
    }

    /// Forwards a tapped notification (published on ``notifications``).
    public func handleOpenedNotification(_ payload: PushNotificationPayload) {
        opened.send(payload)
    }

    /// Forwards a notification received while the app is in the foreground (published on
    /// ``foregroundNotifications``).
    public func handleForegroundNotification(_ payload: PushNotificationPayload) {
        received.send(payload)
    }

    // MARK: - Background (silent) notifications

    /// How long ``handleBackgroundNotification(_:timeout:)`` waits for the handler before answering iOS
    /// (iOS gives about 30 s and throttles apps that overrun).
    public static let backgroundHandlingTimeout: Duration = .seconds(25)

    /// Sets the work to do when a background notification arrives (`content-available`, for example
    /// `sendSilent(data:to:)` from PushNotificationServerKit). Replaces the previous handler.
    ///
    /// ```swift
    /// PushNotifications.shared.onBackgroundNotification { payload in
    ///     guard let refresh = try? payload.decode(RefreshPush.self) else { return .noData }
    ///     return await store.refresh(refresh.scope) ? .newData : .noData
    /// }
    /// ```
    ///
    /// Set it at launch (`App.init`): iOS may launch the app in the background only to deliver the push. The
    /// handler gets ``backgroundHandlingTimeout``; past it the SDK answers
    /// ``PushBackgroundFetchResult/failed``
    /// and cancels the handler's task.
    public func onBackgroundNotification(_ handler: @escaping PushBackgroundNotificationHandler) {
        storage.withLock { $0.backgroundHandler = handler }
    }

    /// Removes the handler set with ``onBackgroundNotification(_:)``.
    public func removeBackgroundNotificationHandler() {
        storage.withLock { $0.backgroundHandler = nil }
    }

    /// Forwards a remote notification delivered to the app delegate
    /// (`application(_:didReceiveRemoteNotification:fetchCompletionHandler:)`): publishes it on
    /// ``backgroundNotifications``, runs the handler and returns what to tell iOS.
    ///
    /// `PushNotificationsAppDelegate` calls it; call it yourself from your own app delegate.
    ///
    /// - Parameters:
    ///   - payload: The notification.
    ///   - timeout: How long the handler may run, ``backgroundHandlingTimeout`` by default.
    /// - Returns: The handler's result; ``PushBackgroundFetchResult/noData`` without handler,
    ///   ``PushBackgroundFetchResult/failed`` when it timed out.
    public func handleBackgroundNotification(
        _ payload: PushNotificationPayload,
        timeout: Duration = PushNotifications.backgroundHandlingTimeout
    ) async -> PushBackgroundFetchResult {
        background.send(payload)
        guard let handler = storage.withLock({ $0.backgroundHandler }) else { return .noData }

        let once = ResumeOnce<PushBackgroundFetchResult>()
        var work: Task<Void, Never>?
        var timer: Task<Void, Never>?
        let result = await withCheckedContinuation { continuation in
            once.install(continuation)
            work = Task {
                await once.resume(with: handler(payload))
            }
            timer = Task { [weak self] in
                do {
                    try await Task.sleep(for: timeout)
                } catch {
                    return
                }
                guard let winner = once.claim() else { return }

                self?.log(
                    .error,
                    "Background notification handler timed out after \(timeout); answered failed."
                )
                winner.resume(returning: .failed)
            }
        }
        work?.cancel()
        timer?.cancel()
        return result
    }

    // MARK: - Streams

    /// Notifications the user tapped (or acted on). Each access returns a new stream; taps that happen
    /// before anyone listens (cold launch) are delivered to the first subscriber.
    public var notifications: AsyncStream<PushNotificationPayload> {
        opened.stream()
    }

    /// Notifications received while the app is in the foreground.
    public var foregroundNotifications: AsyncStream<PushNotificationPayload> {
        received.stream()
    }

    /// Remote notifications delivered to the app delegate, typically silent pushes (`content-available`):
    /// they wake the app in the background without showing anything. Each access returns a new stream;
    /// pushes received before anyone listens are delivered to the first subscriber.
    ///
    /// To do work and tell iOS when it is done, use ``onBackgroundNotification(_:)`` instead: a stream
    /// cannot keep the app awake.
    public var backgroundNotifications: AsyncStream<PushNotificationPayload> {
        background.stream()
    }

    /// Outcomes of the tokens forwarded by ``handleDeviceToken(_:)`` and APNs failures.
    public var registrationEvents: AsyncStream<PushRegistrationEvent> {
        registration.stream()
    }

    // MARK: - Testing

    /// Forgets the configuration and finishes every stream, so a test can configure again.
    /// Use `PushNotifications.shared.resetForTesting()` from PushNotificationKitTesting.
    @_spi(Testing)
    public func _resetForTesting() {
        storage.withLock { $0 = Storage() }
        opened.reset()
        received.reset()
        background.reset()
        registration.reset()
    }

    private func log(_ level: PushLogLevel, _ message: String) {
        storage.withLock { $0.logger }.log(level, message)
    }
}
