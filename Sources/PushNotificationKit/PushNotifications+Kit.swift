#if canImport(UserNotifications)
import Foundation
import PushNotificationCore
import UserNotifications

/// Platform options of `PushNotifications.configure(_:options:)`.
public struct PushNotificationOptions: Sendable {
    /// How notifications are presented while the app is in the foreground.
    public var foregroundPresentationOptions: UNNotificationPresentationOptions
    /// Install ``PushNotificationCenterDelegate`` as the `UNUserNotificationCenter` delegate.
    public var installsNotificationCenterDelegate: Bool
    /// Where the registration state persists, `UserDefaults.standard` by default.
    public var store: (any PushTokenStore)?
    /// Log sink, `os.Logger` by default.
    public var logger: (any PushNotificationLogging)?

    /// Creates options.
    public init(
        foregroundPresentationOptions: UNNotificationPresentationOptions = [.banner, .list, .sound, .badge],
        installsNotificationCenterDelegate: Bool = true,
        store: (any PushTokenStore)? = nil,
        logger: (any PushNotificationLogging)? = nil
    ) {
        self.foregroundPresentationOptions = foregroundPresentationOptions
        self.installsNotificationCenterDelegate = installsNotificationCenterDelegate
        self.store = store
        self.logger = logger
    }
}

extension PushNotificationDependencies {
    /// ``standard(for:)`` plus the `UNUserNotificationCenter` authorization provider.
    public static func platform(
        for configuration: PushNotificationConfiguration,
        options: PushNotificationOptions = PushNotificationOptions()
    ) -> PushNotificationDependencies {
        var dependencies = PushNotificationDependencies.standard(for: configuration)
        dependencies.authorization = UserNotificationsAuthorizationProvider()
        if let store = options.store { dependencies.store = store }
        if let logger = options.logger { dependencies.logger = logger }
        return dependencies
    }
}

extension PushNotifications {
    /// Configures the shared instance with the platform defaults. Call it once, at launch (in your
    /// `App.init` or `application(_:didFinishLaunchingWithOptions:)`), before the first notification
    /// can be tapped.
    ///
    /// - Parameters:
    ///   - configuration: OpenPushHub URL, app id and client key.
    ///   - options: Foreground presentation, delegate installation, store, logger.
    public static func configure(
        _ configuration: PushNotificationConfiguration,
        options: PushNotificationOptions = PushNotificationOptions()
    ) {
        let accepted = configure(configuration, dependencies: .platform(for: configuration, options: options))
        guard accepted, options.installsNotificationCenterDelegate else { return }

        PushNotificationCenterDelegate.shared.presentationOptions = options.foregroundPresentationOptions
        UNUserNotificationCenter.current().delegate = PushNotificationCenterDelegate.shared
    }

    /// Configures the shared instance from `Info.plist` (`OpenPushHubBaseURL`, `OpenPushHubAppID`,
    /// `OpenPushHubClientKey`), typically filled from an xcconfig file per build configuration.
    ///
    /// - Parameters:
    ///   - bundle: The bundle holding the keys, the main bundle by default.
    ///   - options: Foreground presentation, delegate installation, store, logger.
    /// - Throws: ``PushNotificationConfigurationError`` when a key is missing or invalid.
    public static func configure(
        bundle: Bundle = .main,
        options: PushNotificationOptions = PushNotificationOptions()
    ) throws(PushNotificationConfigurationError) {
        let configuration: PushNotificationConfiguration
        do {
            configuration = try PushNotificationConfiguration(bundle: bundle)
        } catch let error as PushNotificationConfigurationError {
            throw error
        } catch {
            throw .missingValue(key: PushNotificationConfiguration.baseURLInfoKey)
        }
        configure(configuration, options: options)
    }
}
#endif
