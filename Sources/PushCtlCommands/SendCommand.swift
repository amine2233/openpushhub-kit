import ArgumentParser
import Foundation
import PushNotificationServerKit

/// `--priority high|normal`.
enum PriorityArgument: String, ExpressibleByArgument, CaseIterable {
    case high
    case normal

    var priority: PushPriority {
        switch self {
        case .high: .high
        case .normal: .normal
        }
    }
}

/// `pushctl send`.
struct SendCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "send",
        abstract: "Send a push to every device, some users or some devices.",
        discussion: """
        The push is queued (HTTP 202); add --wait to follow it until OpenPushHub reports its final status.

        Examples:
          pushctl send --env-file ~/secrets/my-app.env --user u-123 --title Hello --body World --wait
          pushctl send --all --title "New version" --body "Update now" --badge 1
          pushctl send --user u-123 --background --data '{"sync":"inbox"}'
        """
    )

    @OptionGroup var connection: ConnectionOptions

    // MARK: Target

    @Flag(name: .long, help: "Every device of the app.")
    var all = false

    @Option(name: .customLong("user"), help: ArgumentHelp("A user id (repeatable).", valueName: "id"))
    var users: [String] = []

    @Option(
        name: .customLong("device"),
        help: ArgumentHelp("An OpenPushHub device UUID (repeatable).", valueName: "uuid")
    )
    var devices: [String] = []

    // MARK: Notification

    @Option(help: "Alert title.")
    var title: String?

    @Option(help: "Alert body.")
    var body: String?

    @Option(help: "Alert subtitle.")
    var subtitle: String?

    @Option(help: "App icon badge (0 clears it).")
    var badge: Int?

    @Option(help: ArgumentHelp(
        "Sound file of the app bundle (default: the system sound).",
        valueName: "name"
    ))
    var sound: String?

    @Flag(name: .customLong("silent-sound"), help: "No sound.")
    var silentSound = false

    @Option(name: .customLong("image-url"), help: "Image shown by the Notification Service Extension.")
    var imageURL: String?

    @Option(help: "Notification category (actions).")
    var category: String?

    @Option(name: .customLong("thread-id"), help: "Thread identifier (grouping).")
    var threadID: String?

    @Option(help: ArgumentHelp("Custom data, a JSON object.", valueName: "json"))
    var data: String?

    @Option(
        name: .customLong("data-file"),
        help: ArgumentHelp("Custom data from a JSON file.", valueName: "path")
    )
    var dataFile: String?

    @Flag(help: "Silent background push (content-available, no title nor body).")
    var background = false

    @Option(help: "Delivery priority.")
    var priority: PriorityArgument?

    @Option(name: .customLong("ttl"), help: ArgumentHelp("Time to live, in seconds.", valueName: "seconds"))
    var timeToLive: Int?

    @Option(name: .customLong("collapse-id"), help: "Notifications with the same id replace each other.")
    var collapseID: String?

    @Option(
        name: .customLong("idempotency-key"),
        help: ArgumentHelp("Idempotency-Key header (default: a new UUID).", valueName: "key")
    )
    var idempotencyKey: String?

    // MARK: Output

    @Flag(help: "Wait until the push is final and exit with its outcome.")
    var wait = false

    @Option(help: ArgumentHelp("Maximum wait, in seconds.", valueName: "seconds"))
    var timeout = 60

    @OptionGroup var output: OutputOptions

    func validate() throws {
        let targets = [all, !users.isEmpty, !devices.isEmpty].filter(\.self).count
        guard targets == 1 else {
            throw ValidationError("Choose exactly one target: --all, --user <id>… or --device <uuid>….")
        }

        if let invalid = devices.first(where: { UUID(uuidString: $0) == nil }) {
            throw ValidationError("--device expects an OpenPushHub device UUID, got \(invalid).")
        }
        if sound != nil, silentSound {
            throw ValidationError("--sound and --silent-sound are mutually exclusive.")
        }
        if data != nil, dataFile != nil {
            throw ValidationError("--data and --data-file are mutually exclusive.")
        }
        if background {
            guard title == nil, body == nil, subtitle == nil else {
                throw ValidationError("A --background push has no --title, --subtitle nor --body.")
            }
        } else if title == nil, body == nil {
            throw ValidationError("An alert needs --title or --body (or use --background).")
        }
        if let imageURL, URL(string: imageURL)?.host == nil {
            throw ValidationError("--image-url expects an absolute http(s) URL.")
        }
        guard timeout > 0 else { throw ValidationError("--timeout must be at least 1 second.") }
    }

    func run() async throws {
        let context = PushCtlContext.current
        let resolved = try connection.resolve(in: context)
        let message = try makeMessage()
        let client = context.makeClient(resolved.configuration)

        let receipt = try await client.send(message, to: target, idempotencyKey: idempotencyKey)
        guard wait else {
            context.out(output.json ? Rendering.json(receipt) : Rendering.accepted(receipt))
            return
        }

        if !output.json { context.err("Push \(receipt.id.uuidString) queued → \(target)") }
        let final = try await waitForPush(
            receipt.id,
            client: client,
            timeout: timeout,
            showsProgress: !output.json,
            context: context
        )
        try reportFinal(final, json: output.json, context: context)
    }

    var target: PushTarget {
        if all { return .all }
        if !users.isEmpty { return .users(users) }
        return .devices(devices.compactMap(UUID.init(uuidString:)))
    }

    func makeMessage() throws -> PushMessage {
        var message = background ? PushMessage.background() : PushMessage.alert(
            title: title,
            body: body,
            subtitle: subtitle
        )
        message.badge = badge
        if let sound { message.sound = sound == "default" ? .default : .named(sound) }
        if silentSound { message.sound = .silent }
        message.imageURL = imageURL.flatMap(URL.init(string:))
        message.category = category
        message.threadID = threadID
        if let priority { message.priority = priority.priority }
        message.timeToLive = timeToLive.map { .seconds($0) }
        message.collapseID = collapseID
        message.data = try customData()
        try message.validate()
        return message
    }

    private func customData() throws -> [String: PushPayloadValue] {
        let json: Data
        let origin: String
        if let data {
            json = Data(data.utf8)
            origin = "--data"
        } else if let dataFile {
            let path = OpenPushHubEnvironmentFile.expandingTilde(dataFile)
            guard let contents = FileManager.default.contents(atPath: path) else {
                throw PushCtlError.unreadableFile(path: dataFile)
            }

            json = contents
            origin = dataFile
        } else {
            return [:]
        }
        guard case let .object(members)? = try? JSONDecoder().decode(PushPayloadValue.self, from: json) else {
            throw PushCtlError
                .invalidData("\(origin) must be a JSON object, for example '{\"orderId\":\"1234\"}'.")
        }

        return members
    }
}
