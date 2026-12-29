import Foundation
import PushNotificationServerKit
import Testing

@Suite("PushHubServerConfiguration")
struct ServerConfigurationTests {
    static let appID = "838AFBB7-0045-4D85-9BBA-5FF938009546"
    static let serverKey = "sk_ServerKey0123456789abcdefghijABCDEFGHIJwxyz"

    @Test("valid values are accepted and the base URL is normalized")
    func valid() throws {
        let configuration = try PushHubServerConfiguration(
            baseURL: "https://pushhub.example.com:8445/v1/",
            appID: Self.appID,
            serverKey: "  \(Self.serverKey)\n"
        )
        #expect(configuration.baseURL.absoluteString == "https://pushhub.example.com:8445")
        #expect(configuration.appID.uuidString == Self.appID)
        #expect(configuration.serverKeyHint == "sk_****wxyz")
        #expect(configuration.requestTimeout == 30)
    }

    @Test("http is accepted for localhost only", arguments: [
        ("http://localhost:8097", true),
        ("http://127.0.0.1:8097", true),
        ("http://[::1]:8097", true),
        ("http://pushhub.example.com", false)
    ])
    func httpOnlyForLocalhost(url: String, accepted: Bool) {
        let result = Result { () throws(PushHubServerConfigurationError) in
            try PushHubServerConfiguration(baseURL: url, appID: Self.appID, serverKey: Self.serverKey)
        }
        if accepted {
            #expect((try? result.get()) != nil)
        } else {
            #expect(throws: PushHubServerConfigurationError.insecureBaseURL(url)) { try result.get() }
        }
    }

    @Test("invalid base URLs are refused", arguments: [
        "pushhub.example.com", "ftp://pushhub.example.com", "https://user:pass@pushhub.example.com",
        "https://pushhub.example.com/?q=1", ""
    ])
    func invalidBaseURL(url: String) {
        #expect(throws: PushHubServerConfigurationError.self) {
            try PushHubServerConfiguration(baseURL: url, appID: Self.appID, serverKey: Self.serverKey)
        }
    }

    @Test("the app id must be a UUID")
    func invalidAppID() {
        #expect(throws: PushHubServerConfigurationError.invalidAppID("sample-app")) {
            try PushHubServerConfiguration(
                baseURL: "https://pushhub.example.com",
                appID: "sample-app",
                serverKey: Self.serverKey
            )
        }
    }

    @Test("a client key is refused with an explicit error")
    func clientKeyRefused() throws {
        let error = #expect(throws: PushHubServerConfigurationError.clientKeyNotAllowed) {
            try PushHubServerConfiguration(
                baseURL: "https://pushhub.example.com",
                appID: Self.appID,
                serverKey: "pk_ClientKey0123456789abcdefghij"
            )
        }
        #expect(error?.errorDescription?.contains("server key (sk_") == true)
    }

    @Test("malformed server keys are refused", arguments: ["sk_", "sk_with space", "secret", "sk_ab-cd"])
    func invalidServerKey(key: String) {
        #expect(throws: PushHubServerConfigurationError.invalidServerKey) {
            try PushHubServerConfiguration(
                baseURL: "https://pushhub.example.com",
                appID: Self.appID,
                serverKey: key
            )
        }
    }

    @Test("description, debugDescription and dump never show the key")
    func redaction() throws {
        let configuration = try PushHubServerConfiguration(
            baseURL: "https://pushhub.example.com",
            appID: Self.appID,
            serverKey: Self.serverKey
        )
        var dumped = ""
        dump(configuration, to: &dumped)
        for text in [configuration.description, configuration.debugDescription, "\(configuration)", dumped] {
            #expect(!text.contains(Self.serverKey))
            #expect(text.contains("sk_****wxyz"))
        }
        #expect(String(reflecting: configuration).contains(Self.serverKey) == false)
    }

    @Test("fromEnvironment reads the three PUSHHUB_ variables")
    func fromEnvironment() throws {
        let configuration = try PushHubServerConfiguration.fromEnvironment([
            "PUSHHUB_BASE_URL": "https://pushhub.example.com",
            "PUSHHUB_APP_ID": Self.appID,
            "PUSHHUB_SERVER_KEY": Self.serverKey
        ])
        #expect(configuration.baseURL.host == "pushhub.example.com")
    }

    @Test("fromEnvironment names the first missing variable")
    func missingVariable() {
        #expect(throws: PushHubServerConfigurationError.missingValue(name: "PUSHHUB_SERVER_KEY")) {
            try PushHubServerConfiguration.fromEnvironment([
                "PUSHHUB_BASE_URL": "https://pushhub.example.com",
                "PUSHHUB_APP_ID": Self.appID,
                "PUSHHUB_SERVER_KEY": "  "
            ])
        }
        #expect(throws: PushHubServerConfigurationError.missingValue(name: "PUSHHUB_BASE_URL")) {
            try PushHubServerConfiguration.fromEnvironment([:])
        }
    }
}

@Suite("PushHubEnvironmentFile")
struct EnvironmentFileTests {
    @Test("comments, export, quotes and blank lines")
    func parse() throws {
        let values = try PushHubEnvironmentFile.parse("""
        # PushHub app "sample-app"

        PUSHHUB_BASE_URL=https://pushhub.example.com:8445
        export PUSHHUB_APP_ID = "838AFBB7-0045-4D85-9BBA-5FF938009546"
        PUSHHUB_SERVER_KEY='sk_abc123'
        EMPTY=
        """)
        #expect(values == [
            "PUSHHUB_BASE_URL": "https://pushhub.example.com:8445",
            "PUSHHUB_APP_ID": "838AFBB7-0045-4D85-9BBA-5FF938009546",
            "PUSHHUB_SERVER_KEY": "sk_abc123",
            "EMPTY": ""
        ])
    }

    @Test("a malformed line is reported by number, without its content")
    func malformed() {
        let error = #expect(throws: PushHubServerConfigurationError.malformedEnvironmentFile(
            path: "app.env",
            line: 2
        )) {
            try PushHubEnvironmentFile.parse("A=1\nsk_secretwithoutname\n", path: "app.env")
        }
        #expect(error?.errorDescription?.contains("sk_secret") == false)
    }

    @Test("a missing file is unreadable")
    func missingFile() {
        #expect(throws: PushHubServerConfigurationError.unreadableEnvironmentFile(
            path: "/nonexistent/app.env",
            reason: "no such file"
        )) {
            try PushHubEnvironmentFile.load(path: "/nonexistent/app.env")
        }
    }

    @Test("fromEnvironmentFile loads a real file")
    func load() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pushhub-\(UUID().uuidString).env")
        try """
        PUSHHUB_BASE_URL=http://127.0.0.1:8097
        PUSHHUB_APP_ID=838AFBB7-0045-4D85-9BBA-5FF938009546
        PUSHHUB_SERVER_KEY=sk_abc123
        """.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        let configuration = try PushHubServerConfiguration.fromEnvironmentFile(url.path)
        #expect(configuration.baseURL.absoluteString == "http://127.0.0.1:8097")
    }

    @Test("~/ expands to the home directory")
    func tilde() {
        #expect(PushHubEnvironmentFile.expandingTilde("~/x.env").hasSuffix("/x.env"))
        #expect(!PushHubEnvironmentFile.expandingTilde("~/x.env").hasPrefix("~"))
        #expect(PushHubEnvironmentFile.expandingTilde("/abs/x.env") == "/abs/x.env")
    }
}
