import Foundation
import PushNotificationKitTesting
import Testing
@testable import PushCtlCommands

@Suite("pushctl argument parsing")
struct ParsingTests {
    func parseSend(_ arguments: [String]) throws -> SendCommand {
        try #require(try PushCtl.parseAsRoot(["send"] + arguments) as? SendCommand)
    }

    @Test("a full send maps to the PushMessage and the target")
    func fullSend() throws {
        let send = try parseSend([
            "--user", "u-1", "--user", "u-2", "--title", "Hello", "--body", "World", "--subtitle", "Sub",
            "--badge", "3", "--sound", "chime.caf", "--image-url", "https://example.com/a.png",
            "--category", "CHAT", "--thread-id", "c-1", "--data", #"{"orderId":"1234","n":2}"#,
            "--priority", "normal", "--ttl", "3600", "--collapse-id", "order-1234", "--wait", "--timeout",
            "10"
        ])
        #expect(send.target == .users(["u-1", "u-2"]))
        let message = try send.makeMessage()
        #expect(message.title == "Hello")
        #expect(message.body == "World")
        #expect(message.subtitle == "Sub")
        #expect(message.badge == 3)
        #expect(message.sound == .named("chime.caf"))
        #expect(message.imageURL?.absoluteString == "https://example.com/a.png")
        #expect(message.category == "CHAT")
        #expect(message.threadID == "c-1")
        #expect(message.data == ["orderId": .string("1234"), "n": .number(2)])
        #expect(message.priority == .normal)
        #expect(message.timeToLive == .seconds(3_600))
        #expect(message.collapseID == "order-1234")
        #expect(send.wait)
        #expect(send.timeout == 10)
    }

    @Test("--background makes a silent content-available push")
    func background() throws {
        let send = try parseSend(["--all", "--background", "--data", #"{"kind":"refresh"}"#])
        let message = try send.makeMessage()
        #expect(send.target == .all)
        #expect(message.pushType == .background)
        #expect(message.isContentAvailable)
        #expect(message.sound == .silent)
        #expect(message.title == nil)
    }

    @Test("--device takes UUIDs; --silent-sound is silent")
    func devices() throws {
        let id = UUID()
        let send = try parseSend(["--device", id.uuidString, "--body", "x", "--silent-sound"])
        #expect(send.target == .devices([id]))
        #expect(try send.makeMessage().sound == .silent)
    }

    @Test("usage errors", arguments: [
        ["send", "--title", "x"], // no target
        ["send", "--all", "--user", "u", "--title", "x"], // two targets
        ["send", "--all"], // no text
        ["send", "--all", "--background", "--title", "x"], // background with text
        ["send", "--all", "--title", "x", "--sound", "a", "--silent-sound"],
        ["send", "--all", "--title", "x", "--data", "{}", "--data-file", "f.json"],
        ["send", "--device", "not-a-uuid", "--title", "x"],
        ["send", "--all", "--title", "x", "--priority", "urgent"],
        ["send", "--all", "--title", "x", "--image-url", "not a url"],
        ["send", "--all", "--title", "x", "--server-key", "sk_abc"], // the key is never a flag
        ["status", "not-a-uuid"],
        ["cancel"],
        ["nope"]
    ])
    func usageErrors(arguments: [String]) async {
        let invocation = await CLIFixtures.run(arguments)
        #expect(invocation.exitCode == PushCtlExitCode.usage.rawValue, "\(arguments): \(invocation.stderr)")
        #expect(invocation.configurations.isEmpty)
    }

    @Test("--help and --version exit 0 on stdout")
    func help() async {
        let help = await CLIFixtures.run(["send", "--help"])
        #expect(help.exitCode == 0)
        #expect(help.stdout.contains("--server-key-stdin"))
        let version = await CLIFixtures.run(["--version"])
        #expect(version.exitCode == 0)
        #expect(version.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == PushCtlVersion.current)
    }
}

@Suite("pushctl configuration precedence")
struct ConfigurationPrecedenceTests {
    let otherAppID = "6F9619FF-8B86-D011-B42D-00C04FC964FF"

    @Test("flags > environment > env file")
    func precedence() async throws {
        let file = try CLIFixtures.envFile("""
        OPENPUSHHUB_BASE_URL=https://from-file.example.com
        OPENPUSHHUB_APP_ID=\(otherAppID)
        OPENPUSHHUB_SERVER_KEY=sk_fromFile123
        """)
        defer { try? FileManager.default.removeItem(atPath: file) }

        // File only.
        var invocation = await CLIFixtures.run(["config", "check", "--env-file", file], environment: [:])
        #expect(invocation.exitCode == 0, "\(invocation.stderr)")
        var configuration = try #require(invocation.configurations.first)
        #expect(configuration.baseURL.host == "from-file.example.com")
        #expect(configuration.serverKeyHint == "sk_****e123")

        // Environment wins over the file.
        invocation = await CLIFixtures.run(["config", "check", "--env-file", file])
        configuration = try #require(invocation.configurations.first)
        #expect(configuration.baseURL.host == "openpushhub.example.com")
        #expect(configuration.appID.uuidString == CLIFixtures.appID)
        #expect(configuration.serverKeyHint == "sk_****wxyz")
        #expect(invocation.stdout.contains("(environment OPENPUSHHUB_BASE_URL)"))

        // Flags win over the environment.
        invocation = await CLIFixtures.run([
            "config", "check", "--env-file", file, "--base-url", "http://localhost:8097", "--app-id",
            otherAppID
        ])
        configuration = try #require(invocation.configurations.first)
        #expect(configuration.baseURL.absoluteString == "http://localhost:8097")
        #expect(configuration.appID.uuidString == otherAppID)
        #expect(invocation.stdout.contains("(flag --base-url)"))
        #expect(invocation.stdout.contains("(flag --app-id)"))
    }

    @Test("OPENPUSHHUB_ENV_FILE names the default env file")
    func envFileVariable() async throws {
        let file = try CLIFixtures.envFile("""
        OPENPUSHHUB_BASE_URL=https://from-file.example.com
        OPENPUSHHUB_APP_ID=\(otherAppID)
        OPENPUSHHUB_SERVER_KEY=sk_fromFile123
        """)
        defer { try? FileManager.default.removeItem(atPath: file) }
        let invocation = await CLIFixtures.run(
            ["config", "check"],
            environment: ["OPENPUSHHUB_ENV_FILE": file]
        )
        #expect(invocation.exitCode == 0)
        #expect(invocation.configurations.first?.baseURL.host == "from-file.example.com")
        #expect(invocation.stdout.contains("(file \(file))"))
    }

    @Test("the deprecated PUSHHUB_ variables and PUSHHUB_ENV_FILE are still read")
    func legacyVariables() async throws {
        let file = try CLIFixtures.envFile("""
        PUSHHUB_BASE_URL=https://from-file.example.com
        PUSHHUB_APP_ID=\(otherAppID)
        """)
        defer { try? FileManager.default.removeItem(atPath: file) }
        let invocation = await CLIFixtures.run(
            ["config", "check"],
            environment: ["PUSHHUB_ENV_FILE": file, "PUSHHUB_SERVER_KEY": "sk_fromLegacy4321"]
        )
        #expect(invocation.exitCode == 0)
        #expect(invocation.configurations.first?.baseURL.host == "from-file.example.com")
        #expect(invocation.configurations.first?.serverKeyHint == "sk_****4321")
        #expect(invocation.stdout
            .contains("(environment PUSHHUB_SERVER_KEY (deprecated, use OPENPUSHHUB_SERVER_KEY))"))
    }

    @Test("--server-key-stdin wins over the environment")
    func stdin() async {
        let invocation = await CLIFixtures.run(
            ["config", "check", "--server-key-stdin"],
            stdin: "sk_fromStdin9876\n"
        )
        #expect(invocation.exitCode == 0)
        #expect(invocation.configurations.first?.serverKeyHint == "sk_****9876")
        #expect(invocation.stdout.contains("(standard input)"))
        #expect(!invocation.output.contains("sk_fromStdin9876"))
    }

    @Test("missing values exit 78 naming the variable")
    func missing() async {
        let invocation = await CLIFixtures.run(
            ["config", "check"],
            environment: ["OPENPUSHHUB_BASE_URL": "https://x.example.com"]
        )
        #expect(invocation.exitCode == PushCtlExitCode.configuration.rawValue)
        #expect(invocation.stderr.contains("OPENPUSHHUB_APP_ID"))
        let emptyStdin = await CLIFixtures.run(["config", "check", "--server-key-stdin"], stdin: nil)
        #expect(emptyStdin.exitCode == PushCtlExitCode.configuration.rawValue)
    }

    @Test("a client key exits 78 with the explicit message")
    func clientKey() async {
        var environment = CLIFixtures.environment
        environment["OPENPUSHHUB_SERVER_KEY"] = "pk_ClientKey0123456789"
        let invocation = await CLIFixtures.run(["send", "--all", "--title", "x"], environment: environment)
        #expect(invocation.exitCode == PushCtlExitCode.configuration.rawValue)
        #expect(invocation.stderr.contains("client key (pk_"))
        #expect(!invocation.output.contains("pk_ClientKey0123456789"))
    }

    @Test("an unreadable env file exits 66")
    func unreadableFile() async {
        let invocation = await CLIFixtures.run(["config", "check", "--env-file", "/nonexistent/app.env"])
        #expect(invocation.exitCode == PushCtlExitCode.noInput.rawValue)
    }
}

@Suite("pushctl exit codes and output")
struct ExitCodeTests {
    func finalReceipt(_ status: PushStatus, error: String? = nil) -> FakeOpenPushHubServerClient {
        let fake = FakeOpenPushHubServerClient()
        fake.onStatus { id, read in
            read < 2
                ? .fixture(
                    id: id,
                    status: .sending,
                    progress: PushProgress(total: 1, pending: 1),
                    countsByPlatform: ["ios": PushProgress(total: 1, pending: 1)]
                )
                : .fixture(
                    id: id,
                    status: status,
                    progress: PushProgress(total: 1, invalidTokens: 1),
                    countsByPlatform: ["ios": PushProgress(total: 1, invalidTokens: 1)],
                    error: error
                )
        }
        return fake
    }

    @Test("send without --wait: queued, exit 0, follow-up hint")
    func sendQueued() async throws {
        let fake = FakeOpenPushHubServerClient()
        let invocation = await CLIFixtures.run(["send", "--user", "u-123", "--title", "Hi"], client: fake)
        #expect(invocation.exitCode == 0)
        let sent = try #require(fake.sends.first)
        #expect(sent.target == .users(["u-123"]))
        #expect(invocation.stdout.contains("queued → users u-123"))
        #expect(invocation.stdout.contains("pushctl status \(sent.receipt.id.uuidString) --watch"))
    }

    @Test("send --wait: progress per platform on stderr, outcome as exit code", arguments: [
        (PushStatus.completed, PushCtlExitCode.success),
        (.partiallyFailed, .partiallyFailed),
        (.failed, .pushFailed),
        (.cancelled, .cancelled)
    ])
    func sendWait(status: PushStatus, expected: PushCtlExitCode) async {
        let invocation = await CLIFixtures.run(
            ["send", "--user", "server-kit-check", "--title", "Hi", "--wait"],
            client: finalReceipt(status, error: "1 device token invalid")
        )
        #expect(invocation.exitCode == expected.rawValue)
        #expect(invocation.stderr.contains("sending: ios 0 sent, 0 failed, 1 pending"))
        #expect(invocation.stdout.contains("Push "))
        #expect(invocation.stdout.contains(status.rawValue))
        #expect(invocation.stdout.contains("1 invalid tokens"))
        #expect(invocation.stdout.contains("error         1 device token invalid"))
        #expect(!invocation.stderr.contains("error: "), "a finished push is not reported as an error")
    }

    @Test("send --wait --json prints the OpenPushHub Push JSON only")
    func sendWaitJSON() async throws {
        let invocation = await CLIFixtures.run(
            ["send", "--all", "--title", "Hi", "--wait", "--json"],
            client: finalReceipt(.failed, error: "1 device token invalid")
        )
        #expect(invocation.exitCode == PushCtlExitCode.pushFailed.rawValue)
        #expect(invocation.stderr.isEmpty)
        let json = try #require(try JSONSerialization
            .jsonObject(with: Data(invocation.stdout.utf8)) as? [String: Any])
        #expect(json["status"] as? String == "failed")
        #expect(json["invalidTokens"] as? Int == 1)
        #expect(json["error"] as? String == "1 device token invalid")
        #expect((json["countsByPlatform"] as? [String: Any])?["ios"] != nil)
    }

    @Test("--wait timeout exits 5 and prints the last status")
    func timeout() async {
        let fake = FakeOpenPushHubServerClient()
        fake.onStatus { id, _ in .fixture(
            id: id,
            status: .sending,
            progress: PushProgress(total: 2, pending: 2)
        ) }
        let invocation = await CLIFixtures.run(
            ["send", "--all", "--title", "Hi", "--wait", "--timeout", "1"],
            client: fake
        )
        #expect(invocation.exitCode == PushCtlExitCode.timedOut.rawValue)
        #expect(invocation.stdout.contains("sending"))
        #expect(invocation.stderr.contains("stopped waiting"))
    }

    @Test("server errors map to their exit code", arguments: [
        (
            OpenPushHubServerError.unauthorized(OpenPushHubAPIError(
                statusCode: 401,
                code: .unauthorized,
                reason: "bad key"
            )),
            PushCtlExitCode.unauthorized
        ),
        (
            .validation(OpenPushHubAPIError(
                statusCode: 422,
                code: .validationFailed,
                reason: "bad",
                fields: ["title": ["too long"]]
            )),
            .invalidData
        ),
        (.rateLimited(retryAfter: .seconds(5)), .rateLimited),
        (.transport(HTTPTransportError(URLError(.cannotConnectToHost))), .unavailable),
        (.server(OpenPushHubAPIError(statusCode: 500, code: .unknown, reason: "HTTP 500")), .unavailable),
        (.invalidResponse("garbage"), .failure)
    ])
    func serverErrors(error: OpenPushHubServerError, expected: PushCtlExitCode) async {
        let fake = FakeOpenPushHubServerClient()
        fake.onSend { _, _ throws(OpenPushHubServerError) in throw error }
        let invocation = await CLIFixtures.run(["send", "--all", "--title", "Hi"], client: fake)
        #expect(invocation.exitCode == expected.rawValue)
        #expect(invocation.stderr.hasPrefix("error: "))
    }

    @Test("errors with --json are a JSON envelope on stderr")
    func jsonError() async throws {
        let fake = FakeOpenPushHubServerClient()
        fake.onSend { _, _ throws(OpenPushHubServerError) in
            throw .validation(OpenPushHubAPIError(
                statusCode: 422,
                code: .validationFailed,
                reason: "bad",
                fields: ["title": ["too long"]]
            ))
        }
        let invocation = await CLIFixtures.run(["send", "--all", "--title", "Hi", "--json"], client: fake)
        let json = try #require(try JSONSerialization
            .jsonObject(with: Data(invocation.stderr.utf8)) as? [String: Any])
        #expect(json["exitCode"] as? Int == 65)
        #expect(json["code"] as? String == "invalidData")
        #expect(json["fields"] as? NSDictionary == ["title": ["too long"]])
    }

    @Test("invalid --data and unreadable --data-file")
    func dataErrors() async {
        let notObject = await CLIFixtures.run(["send", "--all", "--title", "x", "--data", "[1,2]"])
        #expect(notObject.exitCode == PushCtlExitCode.invalidData.rawValue)
        let notJSON = await CLIFixtures.run(["send", "--all", "--title", "x", "--data", "{oops"])
        #expect(notJSON.exitCode == PushCtlExitCode.invalidData.rawValue)
        let reserved = await CLIFixtures.run(["send", "--all", "--title", "x", "--data", #"{"aps":1}"#])
        #expect(reserved.exitCode == PushCtlExitCode.invalidData.rawValue)
        #expect(reserved.stderr.contains("reserved"))
        let missing = await CLIFixtures.run([
            "send",
            "--all",
            "--title",
            "x",
            "--data-file",
            "/nonexistent.json"
        ])
        #expect(missing.exitCode == PushCtlExitCode.noInput.rawValue)
    }

    @Test("--data-file is read")
    func dataFile() async throws {
        let path = try CLIFixtures.envFile(#"{"kind":"refresh","ids":[1,2]}"#)
        defer { try? FileManager.default.removeItem(atPath: path) }
        let fake = FakeOpenPushHubServerClient()
        let invocation = await CLIFixtures.run(
            ["send", "--all", "--background", "--data-file", path],
            client: fake
        )
        #expect(invocation.exitCode == 0)
        #expect(fake.sends.first?.message.data["kind"] == .string("refresh"))
        #expect(fake.sends.first?.message.pushType == .background)
    }

    @Test("status, status --watch, not found")
    func status() async {
        let fake = FakeOpenPushHubServerClient()
        fake.onStatus { id, _ in .fixture(id: id, status: .partiallyFailed) }
        let id = UUID().uuidString
        let plain = await CLIFixtures.run(["status", id], client: fake)
        #expect(plain.exitCode == 0, "status without --watch only reports")
        #expect(plain.stdout.contains("partiallyFailed"))
        let watched = await CLIFixtures.run(["status", id, "--watch"], client: fake)
        #expect(watched.exitCode == PushCtlExitCode.partiallyFailed.rawValue)
        let unknown = await CLIFixtures.run(["status", id])
        #expect(unknown.exitCode == PushCtlExitCode.notFound.rawValue)
    }

    @Test("cancel: cancelled, or 11 when already finished")
    func cancel() async {
        let fake = FakeOpenPushHubServerClient()
        fake.onCancel { id in .fixture(id: id, status: .cancelled) }
        let cancelled = await CLIFixtures.run(["cancel", UUID().uuidString], client: fake)
        #expect(cancelled.exitCode == 0)
        #expect(cancelled.stdout.contains("cancelled"))

        let finished = FakeOpenPushHubServerClient()
        finished.onCancel { _ throws(OpenPushHubServerError) in
            throw .conflict(OpenPushHubAPIError(
                statusCode: 409,
                code: .conflict,
                reason: "push already completed"
            ))
        }
        let conflict = await CLIFixtures.run(["cancel", UUID().uuidString], client: finished)
        #expect(conflict.exitCode == PushCtlExitCode.conflict.rawValue)
        #expect(conflict.stderr.contains("push already completed"))
    }

    @Test("config check: masked key, health, credentials; 77 when refused")
    func configCheck() async throws {
        let fake = FakeOpenPushHubServerClient()
        fake.setHealth(OpenPushHubHealth(status: "ok", version: "0.1.0"))
        let invocation = await CLIFixtures.run(["config", "check"], client: fake)
        #expect(invocation.exitCode == 0)
        #expect(invocation.stdout.contains("sk_****wxyz"))
        #expect(invocation.stdout.contains("version 0.1.0"))
        #expect(invocation.stdout.contains("accepted"))
        #expect(fake.calls == [.health, .verifyCredentials])

        let json = await CLIFixtures.run(["config", "check", "--json"], client: fake)
        let object = try #require(try JSONSerialization
            .jsonObject(with: Data(json.stdout.utf8)) as? [String: Any])
        #expect(object["serverKey"] as? String == "sk_****wxyz")
        #expect(object["serverKeyAccepted"] as? Bool == true)

        fake.setCredentialsError(.unauthorized(OpenPushHubAPIError(
            statusCode: 401,
            code: .unauthorized,
            reason: "unknown key"
        )))
        let refused = await CLIFixtures.run(["config", "check"], client: fake)
        #expect(refused.exitCode == PushCtlExitCode.unauthorized.rawValue)
    }

    @Test("the server key never appears in any output")
    func neverPrintsTheKey() async {
        let fake = FakeOpenPushHubServerClient()
        for arguments in [
            ["config", "check"], ["config", "check", "--json"],
            ["send", "--all", "--title", "x", "--wait"], ["send", "--all", "--title", "x", "--json"],
            ["status", UUID().uuidString], ["send", "--help"]
        ] {
            let invocation = await CLIFixtures.run(arguments, client: fake)
            #expect(!invocation.output.contains(CLIFixtures.serverKey), "\(arguments)")
        }
    }
}
