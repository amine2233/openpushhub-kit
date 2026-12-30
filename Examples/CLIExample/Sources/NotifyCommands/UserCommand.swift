import ArgumentParser
import Foundation
import NotifyCore
import PushNotificationServerKit

/// `notify user <id>`: sends a push to every device of one user.
struct UserCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "user",
        abstract: "Send a push to every device of a user."
    )

    @Argument(help: "The user id the app passed to identify(userId:).")
    var userID: String

    @Option(help: "Alert title.")
    var title: String?

    @Option(help: "Alert body.")
    var body: String?

    @Option(help: ArgumentHelp("Custom data, a JSON object, for example '{\"orderId\":\"1234\"}'.", valueName: "json"))
    var data: String?

    @Flag(help: "Send a silent background push (no title, no body; wakes the app with --data).")
    var silent = false

    @Flag(help: "Wait until the push reaches a final status and report it.")
    var wait = false

    @Option(help: "With --wait: give up after this many seconds (the push goes on).")
    var timeout = 30

    @OptionGroup
    var connection: ConnectionOptions

    func validate() throws {
        guard !userID.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw ValidationError("The user id is empty.")
        }
        if silent {
            guard title == nil, body == nil else {
                throw ValidationError("A --silent push has no --title nor --body.")
            }
        } else {
            guard title != nil || body != nil else {
                throw ValidationError("An alert needs --title or --body (or use --silent).")
            }
        }
        guard timeout > 0 else { throw ValidationError("--timeout must be at least 1 second.") }

        _ = try parsedData()
    }

    func run() async throws {
        let context = NotifyContext.current
        let notifier = try connection.makeNotifier()
        let notification = try OutgoingNotification(title: title, body: body, data: parsedData(), isSilent: silent)

        let receipt = try await notifier.notify(userID: userID, notification)
        context.output("Queued \(silent ? "silent push" : "push") \(receipt.id.uuidString) for user \(userID).")
        guard wait else { return }

        let final = try await notifier.waitUntilFinished(receipt.id, timeout: .seconds(timeout))
        context.output(Rendering.summary(final))
        guard final.status == .completed else { throw NotifyError.pushFinished(final.status) }
    }

    /// `--data` as the message's custom data.
    private func parsedData() throws -> [String: PushPayloadValue] {
        guard let data else { return [:] }

        guard let value = try? JSONDecoder().decode(PushPayloadValue.self, from: Data(data.utf8)),
              case let .object(members) = value
        else {
            throw ValidationError("--data expects a JSON object, for example '{\"orderId\":\"1234\"}'.")
        }

        return members
    }
}

/// `notify status <push-id>`: prints the status of a push.
struct StatusCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "status",
        abstract: "Show the status and delivery counters of a push."
    )

    @Argument(
        help: ArgumentHelp("The push id printed by `notify user`.", valueName: "push-id"),
        transform: { text in
            guard let id = UUID(uuidString: text) else {
                throw ValidationError("The push id must be a UUID, got \(text).")
            }

            return id
        }
    )
    var pushID: UUID

    @OptionGroup
    var connection: ConnectionOptions

    func run() async throws {
        let notifier = try connection.makeNotifier()
        let receipt = try await notifier.status(of: pushID)
        NotifyContext.current.output(Rendering.summary(receipt))
    }
}

/// How receipts are printed.
enum Rendering {
    static func summary(_ receipt: NotificationReceipt) -> String {
        var line = "Push \(receipt.id.uuidString): \(receipt.status.rawValue) "
            + "(sent \(receipt.sent), failed \(receipt.failed), pending \(receipt.pending))"
        if let error = receipt.error { line += " - \(error)" }
        return line
    }
}
