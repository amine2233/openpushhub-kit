import Foundation
import PushNotificationServerKit

/// Where `pushctl` writes text.
public protocol PushCtlOutputStream: Sendable {
    /// Writes `text` as is (no newline added).
    func write(_ text: String)
}

/// Everything `pushctl` takes from the outside world, so the commands run unchanged in tests.
public struct PushCtlContext: Sendable {
    /// The process environment.
    public var environment: [String: String]
    /// Results (human summary or JSON).
    public var standardOutput: any PushCtlOutputStream
    /// Errors and the progress line.
    public var standardError: any PushCtlOutputStream
    /// Reads one line of standard input (`--server-key-stdin`).
    public var readStandardInputLine: @Sendable () -> String?
    /// Whether standard error is a terminal: the progress line is then rewritten in place.
    public var isInteractive: Bool
    /// Builds the OpenPushHub client for a resolved configuration.
    public var makeClient: @Sendable (OpenPushHubServerConfiguration) -> any OpenPushHubServerAPIClient
    /// Delay between two status reads of `--wait` / `--watch`.
    public var pollInterval: Duration

    /// Creates a context.
    public init(
        environment: [String: String],
        standardOutput: any PushCtlOutputStream,
        standardError: any PushCtlOutputStream,
        readStandardInputLine: @escaping @Sendable () -> String?,
        isInteractive: Bool,
        makeClient: @escaping @Sendable (OpenPushHubServerConfiguration) -> any OpenPushHubServerAPIClient,
        pollInterval: Duration = .seconds(1)
    ) {
        self.environment = environment
        self.standardOutput = standardOutput
        self.standardError = standardError
        self.readStandardInputLine = readStandardInputLine
        self.isInteractive = isInteractive
        self.makeClient = makeClient
        self.pollInterval = pollInterval
    }

    /// The real process: environment, stdout / stderr, stdin, URLSession client.
    public static var live: PushCtlContext {
        PushCtlContext(
            environment: ProcessInfo.processInfo.environment,
            standardOutput: FileHandleOutputStream(isStandardError: false),
            standardError: FileHandleOutputStream(isStandardError: true),
            readStandardInputLine: { readLine(strippingNewline: true) },
            isInteractive: isatty(STDERR_FILENO) == 1,
            makeClient: { OpenPushHubServerClient(configuration: $0) }
        )
    }

    /// The context of the running command.
    @TaskLocal static var current = PushCtlContext.live

    func out(_ text: String) {
        standardOutput.write(text + "\n")
    }

    func err(_ text: String) {
        standardError.write(text + "\n")
    }
}

/// A ``PushCtlOutputStream`` over a `FileHandle`.
struct FileHandleOutputStream: PushCtlOutputStream {
    /// Standard error when `true`, standard output otherwise.
    let isStandardError: Bool

    func write(_ text: String) {
        let handle: FileHandle = isStandardError ? .standardError : .standardOutput
        handle.write(Data(text.utf8))
    }
}
