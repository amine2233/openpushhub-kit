import Cordis
import Foundation
import NotificationsDomain
import NotificationsOpenPushHub
import PushNotificationServerKit

// Cordis service keys. Values are ports (protocols), so a plugin can swap the implementation and every
// dependent restarts with the new one.

/// The ``NotificationSender`` of the graph.
public enum NotificationSenderKey: ServiceKey {
    public typealias Value = any NotificationSender
}

/// The ``ImageReadyNotifier`` use case.
public enum ImageReadyNotifierKey: ServiceKey {
    public typealias Value = ImageReadyNotifier
}

/// Provides the ``NotificationSender`` port under ``NotificationSenderKey``.
///
/// - Feature flag off (``Config/isEnabled`` `false`, the default): ``DisabledNotificationSender``, no
///   OpenPushHub configuration needed, nothing leaves the process.
/// - On: reads `OPENPUSHHUB_BASE_URL`, `OPENPUSHHUB_APP_ID` and `OPENPUSHHUB_SERVER_KEY` from
///   ``Config/environment`` and provides an ``OpenPushHubNotificationSender``. An invalid configuration
///   makes the plugin fail (`PluginFailed`): nothing is provided, so the dependents stay pending instead of
///   silently dropping pushes.
///
/// Unloading the plugin (kernel shutdown, `PluginHandle.dispose()`, or `update` with a new config)
/// withdraws the sender first (dependents stop), then waits for the sends in flight.
public enum PushNotificationsPlugin: ServicePlugin {
    public typealias Key = NotificationSenderKey

    /// The plugin configuration.
    public struct Config: Sendable {
        /// The feature flag variable read by ``fromEnvironment(_:)``.
        public static let enabledVariable = "PUSH_NOTIFICATIONS_ENABLED"

        /// The feature flag.
        public var isEnabled: Bool
        /// Where the OpenPushHub variables are read (the process environment, a secret store…).
        public var environment: [String: String]
        /// Builds the kit client; tests return a `FakeOpenPushHubServerClient`.
        public var makeClient: @Sendable (OpenPushHubServerConfiguration) -> any OpenPushHubServerAPIClient

        /// Creates a configuration.
        public init(
            isEnabled: Bool,
            environment: [String: String] = [:],
            makeClient: @escaping @Sendable (OpenPushHubServerConfiguration) -> any OpenPushHubServerAPIClient = {
                OpenPushHubServerClient(configuration: $0)
            }
        ) {
            self.isEnabled = isEnabled
            self.environment = environment
            self.makeClient = makeClient
        }

        /// The feature flag from ``enabledVariable`` (`true`, `1`, `yes`, `on`; anything else is off) and the
        /// OpenPushHub variables from the same environment.
        public static func fromEnvironment(
            _ environment: [String: String] = ProcessInfo.processInfo.environment
        ) -> Config {
            let flag = environment[enabledVariable]?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
            return Config(isEnabled: ["true", "1", "yes", "on"].contains(flag), environment: environment)
        }
    }

    public static func make(_ ctx: Context, config: Config) async throws -> any NotificationSender {
        guard config.isEnabled else { return DisabledNotificationSender() }

        // Throws OpenPushHubServerConfigurationError (never contains the key): the plugin fails.
        let configuration = try OpenPushHubServerConfiguration.fromEnvironment(config.environment)
        let sender = OpenPushHubNotificationSender(client: config.makeClient(configuration))
        // Registered before `ServicePlugin` provides the sender; teardowns run in reverse order, so on
        // unload the service is withdrawn first, then the sends in flight are drained.
        ctx.onDispose { await sender.shutdown() }
        return sender
    }
}

/// Assembles the ``ImageReadyNotifier`` use case once a ``NotificationSender`` is available, and rebuilds
/// it whenever the sender changes (feature flag toggled, configuration rotated).
public enum ImageNotificationsPlugin: ServicePlugin {
    public typealias Key = ImageReadyNotifierKey

    public static let inject = Inject(required: [NotificationSenderKey.self])

    public static func make(_ ctx: Context, config: Void) async throws -> ImageReadyNotifier {
        try ImageReadyNotifier(sender: ctx.require(NotificationSenderKey.self))
    }
}
