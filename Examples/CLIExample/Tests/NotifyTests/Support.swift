import Foundation
import NotifyCommands
import NotifyCore
import PushNotificationKitTesting
import Synchronization

/// Captures the lines a command writes.
final class CapturedLines: Sendable {
    private let lines = Mutex<[String]>([])

    var text: String {
        lines.withLock { $0.joined(separator: "\n") }
    }

    func append(_ line: String) {
        lines.withLock { $0.append(line) }
    }
}

/// The outcome of one `notify` invocation.
struct Invocation {
    var exitCode: Int32
    var stdout: String
    var stderr: String
    /// How many notifiers the command built (0 when it failed before resolving the configuration).
    var notifiersBuilt: Int
}

enum Fixtures {
    // Placeholders: not a real app nor a real key.
    static let appID = "3F2504E0-4F89-41D3-9A0C-0305E82C3301"
    static let serverKey = "sk_ExampleServerKey0123456789abcdefghijABCD"
    static let environment = [
        "OPENPUSHHUB_BASE_URL": "https://push.example.com",
        "OPENPUSHHUB_APP_ID": appID,
        "OPENPUSHHUB_SERVER_KEY": serverKey
    ]

    /// Runs `notify` in-process: the real command and adapter layers over the kit's fake client.
    static func run(
        _ arguments: [String],
        environment: [String: String] = Fixtures.environment,
        client: FakeOpenPushHubServerClient = FakeOpenPushHubServerClient()
    ) async -> Invocation {
        let stdout = CapturedLines()
        let stderr = CapturedLines()
        let built = Mutex(0)
        let context = NotifyContext(
            environment: environment,
            makeNotifier: { _ in
                built.withLock { $0 += 1 }
                return OpenPushHubNotifier(client: client, pollInterval: .milliseconds(1))
            },
            output: { stdout.append($0) },
            errorOutput: { stderr.append($0) }
        )
        let code = await Notify.run(arguments: arguments, context: context)
        return Invocation(
            exitCode: code,
            stdout: stdout.text,
            stderr: stderr.text,
            notifiersBuilt: built.withLock { $0 }
        )
    }

    /// Writes a temporary env file and returns its path.
    static func envFile(_ contents: String) throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("notify-\(UUID().uuidString).env")
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }
}
