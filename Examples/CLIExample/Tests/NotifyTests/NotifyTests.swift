import Foundation
import NotifyCore
import PushNotificationKitTesting
import Testing

@Suite("notify user")
struct UserCommandTests {
    @Test("an alert goes to every device of the user, with its data")
    func sendsAlert() async throws {
        let client = FakeOpenPushHubServerClient()
        let result = await Fixtures.run(
            ["user", "u-123", "--title", "Order shipped", "--body", "On its way", "--data", #"{"orderId":"1234"}"#],
            client: client
        )

        #expect(result.exitCode == 0, "\(result.stderr)")
        let sent = try #require(client.sends.first)
        #expect(sent.target == .users(["u-123"]))
        #expect(sent.message.title == "Order shipped")
        #expect(sent.message.body == "On its way")
        #expect(sent.message.pushType == .alert)
        #expect(sent.message.data == ["orderId": .string("1234")])
        #expect(result.stdout.contains("Queued push \(sent.receipt.id.uuidString) for user u-123."))
    }

    @Test("--silent sends a background push with content-available and no alert")
    func sendsSilentPush() async throws {
        struct RefreshPush: Codable, Equatable { var kind: String }
        let client = FakeOpenPushHubServerClient()
        let result = await Fixtures.run(["user", "u-123", "--silent", "--data", #"{"kind":"refresh"}"#], client: client)

        #expect(result.exitCode == 0, "\(result.stderr)")
        let sent = try #require(client.sends.first)
        #expect(sent.message.pushType == .background)
        #expect(sent.message.isContentAvailable)
        #expect(sent.message.title == nil && sent.message.body == nil)
        #expect(try sent.decodeData(RefreshPush.self) == RefreshPush(kind: "refresh"))
        #expect(result.stdout.contains("Queued silent push"))
    }

    @Test("--wait reports the final status")
    func waitsForCompletion() async throws {
        let result = await Fixtures.run(["user", "u-123", "--body", "Hi", "--wait"])

        #expect(result.exitCode == 0, "\(result.stderr)")
        #expect(result.stdout.contains(": completed (sent 1, failed 0, pending 0)"))
    }

    @Test("--wait exits 3 when every delivery failed")
    func waitReportsFailure() async throws {
        let client = FakeOpenPushHubServerClient()
        client.onStatus { id, _ in
            .fixture(id: id, status: .failed, progress: .init(total: 1, invalidTokens: 1), error: "1 device token invalid")
        }
        let result = await Fixtures.run(["user", "u-123", "--body", "Hi", "--wait"], client: client)

        #expect(result.exitCode == 3)
        #expect(result.stdout.contains(": failed (sent 0, failed 1, pending 0) - 1 device token invalid"))
        #expect(result.stderr.isEmpty)
    }

    @Test("--wait exits 5 when the push is still running after --timeout")
    func waitTimesOut() async throws {
        let client = FakeOpenPushHubServerClient()
        client.onStatus { id, _ in .fixture(id: id, status: .sending, progress: .init(total: 2, pending: 2)) }
        let result = await Fixtures.run(["user", "u-123", "--body", "Hi", "--wait", "--timeout", "1"], client: client)

        #expect(result.exitCode == 5)
        #expect(result.stderr.contains("is still sending (2 pending): stopped waiting."))
    }

    @Test(
        "invalid input is refused before anything is sent",
        arguments: [
            ["user", "u-123"],                                              // neither title nor body
            ["user", "u-123", "--silent", "--title", "Hi"],                 // silent with a title
            ["user", "u-123", "--body", "Hi", "--data", "[1, 2]"],          // data is not an object
            ["user", "u-123", "--body", "Hi", "--data", "{oops"],           // data is not JSON
            ["user", "u-123", "--body", "Hi", "--server-key", "sk_abc123"]  // the key is never a flag
        ]
    )
    func refusesInvalidInput(arguments: [String]) async {
        let client = FakeOpenPushHubServerClient()
        let result = await Fixtures.run(arguments, client: client)

        #expect(result.exitCode == 64, "\(result.stderr)")
        #expect(client.calls.isEmpty)
        #expect(result.notifiersBuilt == 0)
    }

    @Test("a refused server key exits 77 and is never echoed")
    func unauthorized() async {
        let client = FakeOpenPushHubServerClient()
        client.onSend { _, _ throws(OpenPushHubServerError) in
            throw .unauthorized(OpenPushHubAPIError(statusCode: 401, code: .unauthorized, reason: "invalid server key"))
        }
        let result = await Fixtures.run(["user", "u-123", "--body", "Hi"], client: client)

        #expect(result.exitCode == 77)
        #expect(result.stderr.contains("invalid server key"))
        #expect(!(result.stdout + result.stderr).contains(Fixtures.serverKey))
    }

    @Test("a rate-limited send exits 69: retry later")
    func rateLimited() async {
        let client = FakeOpenPushHubServerClient()
        client.onSend { _, _ throws(OpenPushHubServerError) in throw .rateLimited(retryAfter: .seconds(5)) }
        let result = await Fixtures.run(["user", "u-123", "--body", "Hi"], client: client)

        #expect(result.exitCode == 69)
    }
}

@Suite("notify status")
struct StatusCommandTests {
    @Test("prints the status and counters of a push")
    func printsStatus() async throws {
        let client = FakeOpenPushHubServerClient()
        let pushID = UUID()
        client.onStatus { id, _ in
            .fixture(id: id, status: .partiallyFailed, progress: .init(total: 3, sent: 2, failed: 1))
        }
        let result = await Fixtures.run(["status", pushID.uuidString], client: client)

        #expect(result.exitCode == 0, "\(result.stderr)")
        #expect(result.stdout == "Push \(pushID.uuidString): partiallyFailed (sent 2, failed 1, pending 0)")
        #expect(client.calls == [.status(pushID)])
    }

    @Test("an unknown push exits 10")
    func unknownPush() async {
        let result = await Fixtures.run(["status", UUID().uuidString])

        #expect(result.exitCode == 10)
        #expect(result.stderr.contains("push not found"))
    }

    @Test("a push id that is not a UUID is a usage error")
    func invalidPushID() async {
        let result = await Fixtures.run(["status", "not-a-uuid"])

        #expect(result.exitCode == 64)
        #expect(result.stderr.contains("The push id must be a UUID"))
    }
}

@Suite("configuration")
struct ConfigurationTests {
    @Test("missing configuration exits 78 and names the variable")
    func missingConfiguration() async {
        let result = await Fixtures.run(["user", "u-123", "--body", "Hi"], environment: [:])

        #expect(result.exitCode == 78)
        #expect(result.stderr.contains("OPENPUSHHUB_BASE_URL"))
        #expect(result.notifiersBuilt == 0)
    }

    @Test("--env-file provides the values; the environment wins")
    func envFile() throws {
        let path = try Fixtures.envFile("""
        # placeholder values
        OPENPUSHHUB_BASE_URL=https://file.example.com
        OPENPUSHHUB_APP_ID=\(Fixtures.appID)
        export OPENPUSHHUB_SERVER_KEY="\(Fixtures.serverKey)"
        """)
        defer { try? FileManager.default.removeItem(atPath: path) }

        let fromFile = try NotifyConfiguration.resolve(environment: [:], envFile: path)
        #expect(fromFile.baseURL.absoluteString == "https://file.example.com")

        let overridden = try NotifyConfiguration.resolve(
            environment: ["OPENPUSHHUB_BASE_URL": "https://push.example.com", "OPENPUSHHUB_APP_ID": ""],
            envFile: path
        )
        #expect(overridden.baseURL.absoluteString == "https://push.example.com")
        #expect(overridden.appID.uuidString == Fixtures.appID)   // an empty variable does not hide the file

        let viaVariable = try NotifyConfiguration.resolve(environment: ["OPENPUSHHUB_ENV_FILE": path], envFile: nil)
        #expect(viaVariable == fromFile)
    }

    @Test("an unreadable env file exits 78")
    func unreadableEnvFile() async {
        let result = await Fixtures.run(
            ["user", "u-123", "--body", "Hi", "--env-file", "/nonexistent/notify.env"],
            environment: [:]
        )

        #expect(result.exitCode == 78)
        #expect(result.stderr.contains("Cannot read the environment file /nonexistent/notify.env: no such file"))
    }

    @Test("--help prints the usage and exits 0")
    func help() async {
        let result = await Fixtures.run(["user", "--help"])

        #expect(result.exitCode == 0)
        #expect(result.stdout.contains("--silent"))
        #expect(!result.stdout.contains("--server-key"))
    }
}
