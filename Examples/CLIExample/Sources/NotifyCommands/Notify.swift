import ArgumentParser
import Foundation
import NotifyCore

/// `notify`: the root command.
///
/// ```bash
/// notify user u-123 --title "Order shipped" --body "On its way" --data '{"orderId":"1234"}' --wait
/// notify user u-123 --silent --data '{"kind":"refresh"}'
/// notify status 5B1F…
/// ```
public struct Notify: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "notify",
        abstract: "Send OpenPushHub pushes to this project's users.",
        discussion: """
        Configuration: OPENPUSHHUB_BASE_URL, OPENPUSHHUB_APP_ID and OPENPUSHHUB_SERVER_KEY from the \
        environment, then from --env-file (default $OPENPUSHHUB_ENV_FILE); the environment wins. The server \
        key is never a flag.

        Exit codes: 0 ok, 1 unexpected, 2 partially failed, 3 failed, 4 cancelled, 5 timeout, 10 not found, \
        64 usage, 65 rejected, 69 unreachable or rate limited, 77 server key refused, 78 configuration.
        """,
        subcommands: [UserCommand.self, StatusCommand.self]
    )

    public init() {}

    /// Parses `arguments`, runs the command in `context` and returns the exit code. Never exits the process.
    ///
    /// - Parameters:
    ///   - arguments: The arguments, without the executable name.
    ///   - context: The environment, the notifier factory and the output streams.
    public static func run(arguments: [String], context: NotifyContext = .live) async -> Int32 {
        let command: any ParsableCommand
        do {
            command = try parseAsRoot(arguments)
        } catch {
            return reportArgumentParserError(error, context: context)
        }

        do {
            try await NotifyContext.$current.withValue(context) {
                if var asyncCommand = command as? any AsyncParsableCommand {
                    try await asyncCommand.run()
                } else {
                    var command = command
                    try command.run()
                }
            }
            return NotifyExitCode.success.rawValue
        } catch {
            guard let code = NotifyExitCode(error) else {
                return reportArgumentParserError(error, context: context)
            }

            // A finished push was already summarised on stdout: only the exit code is left.
            if case NotifyError.pushFinished = error { return code.rawValue }

            let message = (error as? any LocalizedError)?.errorDescription ?? String(describing: error)
            context.errorOutput("error: \(message)")
            return code.rawValue
        }
    }

    /// Help, `--version`, usage errors: ArgumentParser's own message and exit code.
    private static func reportArgumentParserError(_ error: any Error, context: NotifyContext) -> Int32 {
        let code = exitCode(for: error)
        let message = fullMessage(for: error)
        if code == .success {
            if !message.isEmpty { context.output(message) }
        } else {
            context.errorOutput(message)
        }
        return code.rawValue
    }
}

/// Options shared by the commands that talk to OpenPushHub.
struct ConnectionOptions: ParsableArguments {
    @Option(
        name: .customLong("env-file"),
        help: ArgumentHelp(
            "File defining OPENPUSHHUB_BASE_URL, OPENPUSHHUB_APP_ID and OPENPUSHHUB_SERVER_KEY.",
            discussion: "Default: $OPENPUSHHUB_ENV_FILE. Keep it out of the repository, chmod 600.",
            valueName: "path"
        )
    )
    var envFile: String?

    /// Resolves the configuration and builds the notifier of the running context.
    func makeNotifier() throws -> any Notifier {
        let context = NotifyContext.current
        let configuration = try NotifyConfiguration.resolve(environment: context.environment, envFile: envFile)
        return context.makeNotifier(configuration)
    }
}
