import Foundation
import PushNotificationKitTesting
import Synchronization
@testable import PushCtlCommands

/// Captures what a command writes.
final class CapturedStream: PushCtlOutputStream {
    private let text = Mutex("")

    var contents: String {
        text.withLock { $0 }
    }

    func write(_ text: String) {
        self.text.withLock { $0 += text }
    }
}

/// The outcome of one `pushctl` invocation.
struct Invocation {
    var exitCode: Int32
    var stdout: String
    var stderr: String
    var configurations: [OpenPushHubServerConfiguration]

    var output: String {
        stdout + stderr
    }
}

enum CLIFixtures {
    static let appID = "838AFBB7-0045-4D85-9BBA-5FF938009546"
    static let serverKey = "sk_ServerKey0123456789abcdefghijABCDEFGHIJwxyz"
    static let environment = [
        "OPENPUSHHUB_BASE_URL": "https://openpushhub.example.com:8445",
        "OPENPUSHHUB_APP_ID": appID,
        "OPENPUSHHUB_SERVER_KEY": serverKey
    ]

    /// Runs `pushctl` with a fake client and captured streams.
    static func run(
        _ arguments: [String],
        environment: [String: String] = CLIFixtures.environment,
        stdin: String? = nil,
        client: FakeOpenPushHubServerClient = FakeOpenPushHubServerClient()
    ) async -> Invocation {
        let stdout = CapturedStream()
        let stderr = CapturedStream()
        let configurations = Mutex<[OpenPushHubServerConfiguration]>([])
        let stdinLine = Mutex(stdin)
        let context = PushCtlContext(
            environment: environment,
            standardOutput: stdout,
            standardError: stderr,
            readStandardInputLine: { stdinLine.withLock { line in defer { line = nil }; return line } },
            isInteractive: false,
            makeClient: { configuration in
                configurations.withLock { $0.append(configuration) }
                return client
            },
            pollInterval: .milliseconds(1)
        )
        let code = await PushCtl.run(arguments: arguments, context: context)
        return Invocation(
            exitCode: code,
            stdout: stdout.contents,
            stderr: stderr.contents,
            configurations: configurations.withLock { $0 }
        )
    }

    /// Writes a temporary env file and returns its path.
    static func envFile(_ contents: String) throws -> String {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pushctl-\(UUID().uuidString).env")
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }
}
