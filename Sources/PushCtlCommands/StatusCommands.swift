import ArgumentParser
import Foundation
import PushNotificationServerKit

/// A push id argument.
struct PushIDArgument: ParsableArguments {
    @Argument(help: ArgumentHelp("The push id printed by `pushctl send`.", valueName: "push-id"))
    var rawPushID: String

    var pushID: UUID {
        UUID(uuidString: rawPushID) ?? UUID()
    }

    func validate() throws {
        guard UUID(uuidString: rawPushID) != nil else {
            throw ValidationError("Expected a push UUID, got \(rawPushID).")
        }
    }
}

/// `pushctl status`.
struct StatusCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "status",
        abstract: "Show the status and the delivery counters of a push.",
        discussion: """
        Exit code 0 when the status was read; with --watch, the push outcome (0 completed, 2 partiallyFailed, \
        3 failed, 4 cancelled, 5 timeout).
        """
    )

    @OptionGroup var push: PushIDArgument
    @OptionGroup var connection: ConnectionOptions

    @Flag(help: "Follow the push until it is final.")
    var watch = false

    @Option(help: ArgumentHelp("Maximum watch, in seconds.", valueName: "seconds"))
    var timeout = 60

    @OptionGroup var output: OutputOptions

    func validate() throws {
        guard timeout > 0 else { throw ValidationError("--timeout must be at least 1 second.") }
    }

    func run() async throws {
        let context = PushCtlContext.current
        let resolved = try connection.resolve(in: context)
        let client = context.makeClient(resolved.configuration)
        guard watch else {
            let receipt = try await client.status(of: push.pushID)
            context.out(output.json ? Rendering.json(receipt) : Rendering.summary(receipt))
            return
        }

        let final = try await waitForPush(
            push.pushID,
            client: client,
            timeout: timeout,
            showsProgress: !output.json,
            context: context
        )
        try reportFinal(final, json: output.json, context: context)
    }
}

/// `pushctl cancel`.
struct CancelCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "cancel",
        abstract: "Cancel the deliveries of a push that were not attempted yet.",
        discussion: "A sent notification cannot be recalled. Exit code 11 when the push already finished."
    )

    @OptionGroup var push: PushIDArgument
    @OptionGroup var connection: ConnectionOptions
    @OptionGroup var output: OutputOptions

    func run() async throws {
        let context = PushCtlContext.current
        let resolved = try connection.resolve(in: context)
        let receipt = try await context.makeClient(resolved.configuration).cancel(push.pushID)
        context.out(output.json ? Rendering.json(receipt) : Rendering.summary(receipt))
    }
}
