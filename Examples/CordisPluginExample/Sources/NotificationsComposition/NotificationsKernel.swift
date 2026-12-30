import Cordis
import Foundation
import NotificationsDomain

/// A plugin failed to start at boot.
public struct NotificationsBootError: Error, CustomStringConvertible {
    /// The plugin name.
    public let plugin: String
    /// Why it failed (never contains the server key).
    public let reason: String

    public var description: String {
        "Plugin \(plugin) failed to start: \(reason)"
    }
}

/// The composition root: the backend is a tree of Cordis plugins.
///
///     root
///      ├─ ImageNotificationsPlugin  → ImageReadyNotifier     waits for NotificationSender
///      └─ PushNotificationsPlugin   → NotificationSender     OpenPushHub, or disabled
///
/// A real backend adds its other plugins (persistence, jobs, an HTTP server bridge…) the same way.
@CordisActor
public final class NotificationsKernel {
    /// The root context; keep it to load more plugins or to `update` one.
    public let root: Context
    /// The push plugin, to toggle it at runtime: `await kernel.push.update(newConfig)`.
    public let push: PluginHandle<PushNotificationsPlugin>

    private init(root: Context, push: PluginHandle<PushNotificationsPlugin>) {
        self.root = root
        self.push = push
    }

    /// Boots the graph and fails fast when a plugin failed to start.
    ///
    /// - Parameter push: The push plugin configuration, usually `.fromEnvironment()`.
    /// - Throws: ``NotificationsBootError``.
    public static func boot(push: PushNotificationsPlugin.Config) async throws -> NotificationsKernel {
        let root = Context.root()
        let failures = FailureLog()
        let listener = root.on(PluginFailed.self) { event in
            let reason = (event.error as? any LocalizedError)?.errorDescription ?? String(describing: event.error)
            failures.append(NotificationsBootError(plugin: event.plugin, reason: reason))
        }

        // Consumers first, providers after: Cordis keeps a consumer pending until its services show up.
        await root.plugin(ImageNotificationsPlugin.self)
        let pushHandle = await root.plugin(PushNotificationsPlugin.self, push)

        await listener()
        if let failure = failures.first {
            await root.dispose()
            throw failure
        }
        return NotificationsKernel(root: root, push: pushHandle)
    }

    /// The use case; throws while its sender is missing (for example after a failed `update`).
    public func imageNotifications() throws -> ImageReadyNotifier {
        try root.require(ImageReadyNotifierKey.self)
    }

    /// Unloads every plugin, children first; the push plugin drains its sends in flight.
    public func shutdown() async {
        await root.dispose()
    }
}

/// Collects the boot failures.
@CordisActor
private final class FailureLog {
    private(set) var errors: [NotificationsBootError] = []

    var first: NotificationsBootError? {
        errors.first
    }

    func append(_ error: NotificationsBootError) {
        errors.append(error)
    }
}
