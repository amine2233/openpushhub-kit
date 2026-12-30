import Foundation
import NotifyCore
import PushNotificationServerKit

/// Everything the commands take from the outside world, so that they run unchanged in tests.
public struct NotifyContext: Sendable {
    /// The process environment (configuration lookup).
    public var environment: [String: String]
    /// Builds the ``Notifier`` for a resolved configuration: the composition point.
    public var makeNotifier: @Sendable (OpenPushHubServerConfiguration) -> any Notifier
    /// Writes one line of results.
    public var output: @Sendable (String) -> Void
    /// Writes one line of diagnostics.
    public var errorOutput: @Sendable (String) -> Void

    /// Creates a context.
    public init(
        environment: [String: String],
        makeNotifier: @escaping @Sendable (OpenPushHubServerConfiguration) -> any Notifier,
        output: @escaping @Sendable (String) -> Void,
        errorOutput: @escaping @Sendable (String) -> Void
    ) {
        self.environment = environment
        self.makeNotifier = makeNotifier
        self.output = output
        self.errorOutput = errorOutput
    }

    /// The real process: its environment, stdout / stderr, and the kit's URLSession client.
    public static var live: NotifyContext {
        NotifyContext(
            environment: ProcessInfo.processInfo.environment,
            makeNotifier: { configuration in
                OpenPushHubNotifier(client: OpenPushHubServerClient(configuration: configuration))
            },
            output: { FileHandle.standardOutput.write(Data(($0 + "\n").utf8)) },
            errorOutput: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
        )
    }

    /// The context of the running command.
    @TaskLocal static var current = NotifyContext.live
}
