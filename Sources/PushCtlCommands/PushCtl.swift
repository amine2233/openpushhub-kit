import ArgumentParser
import Foundation
import PushNotificationServerKit

/// `pushctl`: send OpenPushHub pushes from a terminal or a script, with the app's server key.
///
/// Built on PushNotificationServerKit: same configuration (`OPENPUSHHUB_BASE_URL`, `OPENPUSHHUB_APP_ID`,
/// `OPENPUSHHUB_SERVER_KEY`), same types, same errors.
public struct PushCtl: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "pushctl",
        abstract: "Send OpenPushHub push notifications to an app's users, devices or everyone.",
        discussion: """
        Configuration (highest precedence first): --base-url / --app-id, the environment \
        (OPENPUSHHUB_BASE_URL, OPENPUSHHUB_APP_ID, OPENPUSHHUB_SERVER_KEY), then --env-file \
        (default $OPENPUSHHUB_ENV_FILE). The deprecated PUSHHUB_* names are still read as a fallback. \
        The server key is never a flag value: put it in the environment or the file, or pipe it with \
        --server-key-stdin.

        Exit codes: 0 ok, 1 unexpected, 2 partially failed, 3 failed, 4 cancelled, 5 timeout, 10 not found, \
        11 conflict, 64 usage, 65 rejected notification or data, 66 unreadable file, 69 OpenPushHub unreachable \
        or failing, 75 rate limited, 77 server key refused, 78 configuration.
        """,
        version: PushCtlVersion.current,
        subcommands: [SendCommand.self, StatusCommand.self, CancelCommand.self, ConfigCommand.self]
    )

    public init() {}

    /// Parses `arguments`, runs the command in `context` and returns the exit code. Never exits the process.
    ///
    /// - Parameters:
    ///   - arguments: The arguments, without the executable name.
    ///   - context: The environment, streams and client factory.
    /// - Returns: A ``PushCtlExitCode`` value, or ArgumentParser's code for its own errors.
    public static func run(arguments: [String], context: PushCtlContext = .live) async -> Int32 {
        let wantsJSON = arguments.contains("--json")
        let command: any ParsableCommand
        do {
            command = try parseAsRoot(arguments)
        } catch {
            return reportArgumentError(error, context: context)
        }

        do {
            try await PushCtlContext.$current.withValue(context) {
                if var asyncCommand = command as? any AsyncParsableCommand {
                    try await asyncCommand.run()
                } else {
                    var command = command
                    try command.run()
                }
            }
            return PushCtlExitCode.success.rawValue
        } catch {
            guard let code = PushCtlExitCode.forError(error) else {
                return reportArgumentError(error, context: context)
            }

            report(error, code: code, json: wantsJSON, context: context)
            return code.rawValue
        }
    }

    private static func reportArgumentError(_ error: any Error, context: PushCtlContext) -> Int32 {
        let code = exitCode(for: error)
        let message = fullMessage(for: error)
        if code == .success {
            if !message.isEmpty { context.out(message) }
        } else {
            context.err(message)
        }
        return code.rawValue
    }

    private static func report(
        _ error: any Error,
        code: PushCtlExitCode,
        json: Bool,
        context: PushCtlContext
    ) {
        if case let OpenPushHubServerError.timedOut(receipt) = error {
            context.out(json ? Rendering.json(receipt) : Rendering.summary(receipt))
        }
        // The outcome of a finished push was already printed.
        if case PushCtlError.pushFinished = error { return }

        let message = (error as? any LocalizedError)?.errorDescription ?? String(describing: error)
        guard json else {
            context.err("error: \(message)")
            return
        }

        let fields = (error as? OpenPushHubServerError)?.fields
        context.err(Rendering.json(ErrorReport(
            error: true,
            reason: message,
            code: String(describing: code),
            exitCode: code.rawValue,
            fields: fields?.isEmpty == false ? fields : nil
        )))
    }

    private struct ErrorReport: Encodable {
        var error: Bool
        var reason: String
        var code: String
        var exitCode: Int32
        var fields: [String: [String]]?
    }
}
