import Foundation

/// Notification permission options (mirrors `UNAuthorizationOptions` without importing UserNotifications).
public struct PushAuthorizationOptions: OptionSet, Sendable, Hashable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    /// Badge the app icon.
    public static let badge = PushAuthorizationOptions(rawValue: 1 << 0)
    /// Play sounds.
    public static let sound = PushAuthorizationOptions(rawValue: 1 << 1)
    /// Show alerts.
    public static let alert = PushAuthorizationOptions(rawValue: 1 << 2)
    /// CarPlay.
    public static let carPlay = PushAuthorizationOptions(rawValue: 1 << 3)
    /// Critical alerts (needs an Apple entitlement).
    public static let criticalAlert = PushAuthorizationOptions(rawValue: 1 << 4)
    /// The app has its own notification settings screen.
    public static let providesAppNotificationSettings = PushAuthorizationOptions(rawValue: 1 << 5)
    /// Deliver quietly without asking first.
    public static let provisional = PushAuthorizationOptions(rawValue: 1 << 6)

    /// `alert`, `badge` and `sound`.
    public static let standard: PushAuthorizationOptions = [.alert, .badge, .sound]
}

/// The notification permission state (mirrors `UNAuthorizationStatus`).
public enum PushAuthorizationStatus: String, Sendable, Hashable {
    /// The user was not asked yet.
    case notDetermined
    /// The user refused.
    case denied
    /// The user accepted.
    case authorized
    /// Quiet delivery, without asking.
    case provisional
    /// App Clip, limited time.
    case ephemeral
}

/// Asks for notification permission and for an APNs token. PushNotificationKit implements it with
/// `UNUserNotificationCenter` and `UIApplication` / `NSApplication`.
public protocol PushAuthorizationProviding: Sendable {
    /// Asks the user (only the first time; later calls return the stored answer).
    func requestAuthorization(options: PushAuthorizationOptions) async throws -> Bool
    /// The current permission.
    func authorizationStatus() async -> PushAuthorizationStatus
    /// Asks APNs for a token; it arrives in the app delegate.
    func registerForRemoteNotifications() async
}

/// Everything ``PushNotifications`` builds its ``PushNotificationService`` from. Replace any member to
/// customise or fake it.
public struct PushNotificationDependencies: Sendable {
    /// The OpenPushHub API.
    public var client: any OpenPushHubAPIClient
    /// Where the state persists.
    public var store: any PushTokenStore
    /// APNs environment detection.
    public var apnsEnvironment: any APNsEnvironmentProviding
    /// Device metadata.
    public var deviceContext: any DeviceContextProviding
    /// Permission and APNs registration, `nil` without UserNotifications.
    public var authorization: (any PushAuthorizationProviding)?
    /// Retries.
    public var retryPolicy: RetryPolicy
    /// An identical registration younger than this is skipped.
    public var refreshInterval: TimeInterval
    /// Log sink.
    public var logger: any PushNotificationLogging

    /// Creates dependencies.
    public init(
        client: any OpenPushHubAPIClient,
        store: any PushTokenStore,
        apnsEnvironment: any APNsEnvironmentProviding,
        deviceContext: any DeviceContextProviding,
        authorization: (any PushAuthorizationProviding)? = nil,
        retryPolicy: RetryPolicy = .default,
        refreshInterval: TimeInterval = 24 * 60 * 60,
        logger: any PushNotificationLogging = SilentPushNotificationLogger()
    ) {
        self.client = client
        self.store = store
        self.apnsEnvironment = apnsEnvironment
        self.deviceContext = deviceContext
        self.authorization = authorization
        self.retryPolicy = retryPolicy
        self.refreshInterval = refreshInterval
        self.logger = logger
    }

    /// The Foundation-only defaults: URLSession client, `UserDefaults.standard` store, provisioning-profile
    /// environment detection, system device context, `os.Logger` when available. No authorization provider:
    /// PushNotificationKit adds it.
    public static func standard(for configuration: PushNotificationConfiguration)
        -> PushNotificationDependencies {
#if canImport(os)
        let logger: any PushNotificationLogging = OSPushNotificationLogger()
#else
        let logger: any PushNotificationLogging = SilentPushNotificationLogger()
#endif
        return PushNotificationDependencies(
            client: OpenPushHubHTTPClient(configuration: configuration),
            store: UserDefaultsPushTokenStore(),
            apnsEnvironment: ProvisioningProfileAPNsEnvironmentProvider(),
            deviceContext: SystemDeviceContextProvider(),
            logger: logger
        )
    }
}
