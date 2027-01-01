import Foundation
import PushNotificationServerKit
import Testing

@Suite("OpenPushHubServerConfiguration")
struct ServerConfigurationTests {
    static let appID = "3F2504E0-4F89-41D3-9A0C-0305E82C3301"
    static let serverKey = "sk_ServerKey0123456789abcdefghijABCDEFGHIJwxyz"

    @Test("valid values are accepted and the base URL is normalized")
    func valid() throws {
        let configuration = try OpenPushHubServerConfiguration(
            baseURL: "https://openpushhub.example.com:8445/v1/",
            appID: Self.appID,
            serverKey: "  \(Self.serverKey)\n"
        )
        #expect(configuration.baseURL.absoluteString == "https://openpushhub.example.com:8445")
        #expect(configuration.appID.uuidString == Self.appID)
        #expect(configuration.serverKeyHint == "sk_****wxyz")
        #expect(configuration.requestTimeout == 30)
    }

    @Test("http is accepted for localhost and private service names only", arguments: [
        ("http://localhost:8097", true),
        ("http://127.0.0.1:8097", true),
        ("http://[::1]:8097", true),
        ("http://openpushhub:8097", true),
        ("http://openpushhub.example.com", false),
        ("http://openpushhub.internal:8097", false),
        ("http://10.0.0.5:8097", false)
    ])
    func httpOnlyForLocalhost(url: String, accepted: Bool) {
        let result = Result { () throws(OpenPushHubServerConfigurationError) in
            try OpenPushHubServerConfiguration(baseURL: url, appID: Self.appID, serverKey: Self.serverKey)
        }
        if accepted {
            #expect((try? result.get()) != nil)
        } else {
            #expect(throws: OpenPushHubServerConfigurationError.insecureBaseURL(url)) { try result.get() }
        }
    }

    @Test("invalid base URLs are refused", arguments: [
        "openpushhub.example.com", "ftp://openpushhub.example.com",
        "https://user:pass@openpushhub.example.com",
        "https://openpushhub.example.com/?q=1", ""
    ])
    func invalidBaseURL(url: String) {
        #expect(throws: OpenPushHubServerConfigurationError.self) {
            try OpenPushHubServerConfiguration(baseURL: url, appID: Self.appID, serverKey: Self.serverKey)
        }
    }

    @Test("the app id must be a UUID")
    func invalidAppID() {
        #expect(throws: OpenPushHubServerConfigurationError.invalidAppID("sample-app")) {
            try OpenPushHubServerConfiguration(
                baseURL: "https://openpushhub.example.com",
                appID: "sample-app",
                serverKey: Self.serverKey
            )
        }
    }

    @Test("a client key is refused with an explicit error")
    func clientKeyRefused() throws {
        let error = #expect(throws: OpenPushHubServerConfigurationError.clientKeyNotAllowed) {
            try OpenPushHubServerConfiguration(
                baseURL: "https://openpushhub.example.com",
                appID: Self.appID,
                serverKey: "pk_ClientKey0123456789abcdefghij"
            )
        }
        #expect(error?.errorDescription?.contains("server key (sk_") == true)
    }

    @Test("malformed server keys are refused", arguments: ["sk_", "sk_with space", "secret", "sk_ab-cd"])
    func invalidServerKey(key: String) {
        #expect(throws: OpenPushHubServerConfigurationError.invalidServerKey) {
            try OpenPushHubServerConfiguration(
                baseURL: "https://openpushhub.example.com",
                appID: Self.appID,
                serverKey: key
            )
        }
    }

    @Test("description, debugDescription and dump never show the key")
    func redaction() throws {
        let configuration = try OpenPushHubServerConfiguration(
            baseURL: "https://openpushhub.example.com",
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

    @Test("fromEnvironment reads the three OPENPUSHHUB_ variables")
    func fromEnvironment() throws {
        let configuration = try OpenPushHubServerConfiguration.fromEnvironment([
            "OPENPUSHHUB_BASE_URL": "https://openpushhub.example.com",
            "OPENPUSHHUB_APP_ID": Self.appID,
            "OPENPUSHHUB_SERVER_KEY": Self.serverKey
        ])
        #expect(configuration.baseURL.host == "openpushhub.example.com")
    }

    @Test("fromEnvironment falls back to the deprecated PUSHHUB_ variables, the new ones win")
    func legacyEnvironment() throws {
        let configuration = try OpenPushHubServerConfiguration.fromEnvironment([
            "OPENPUSHHUB_BASE_URL": "https://openpushhub.example.com",
            "PUSHHUB_BASE_URL": "https://legacy.example.com",
            "PUSHHUB_APP_ID": Self.appID,
            "OPENPUSHHUB_SERVER_KEY": " ",
            "PUSHHUB_SERVER_KEY": Self.serverKey
        ])
        #expect(configuration.baseURL.host == "openpushhub.example.com")
        #expect(configuration.serverKeyHint == "sk_****wxyz")
        #expect(OpenPushHubServerConfiguration.legacyVariable(for: "OPENPUSHHUB_APP_ID") == "PUSHHUB_APP_ID")
    }

    @Test("fromEnvironment names the first missing variable")
    func missingVariable() {
        #expect(throws: OpenPushHubServerConfigurationError.missingValue(name: "OPENPUSHHUB_SERVER_KEY")) {
            try OpenPushHubServerConfiguration.fromEnvironment([
                "OPENPUSHHUB_BASE_URL": "https://openpushhub.example.com",
                "OPENPUSHHUB_APP_ID": Self.appID,
                "OPENPUSHHUB_SERVER_KEY": "  "
            ])
        }
        #expect(throws: OpenPushHubServerConfigurationError.missingValue(name: "OPENPUSHHUB_BASE_URL")) {
            try OpenPushHubServerConfiguration.fromEnvironment([:])
        }
    }
}

@Suite("OpenPushHubEnvironmentFile")
struct EnvironmentFileTests {
    @Test("comments, export, quotes and blank lines")
    func parse() throws {
        let values = try OpenPushHubEnvironmentFile.parse("""
        # OpenPushHub app "sample-app"

        OPENPUSHHUB_BASE_URL=https://openpushhub.example.com:8445
        export OPENPUSHHUB_APP_ID = "3F2504E0-4F89-41D3-9A0C-0305E82C3301"
        OPENPUSHHUB_SERVER_KEY='sk_abc123'
        EMPTY=
        """)
        #expect(values == [
            "OPENPUSHHUB_BASE_URL": "https://openpushhub.example.com:8445",
            "OPENPUSHHUB_APP_ID": "3F2504E0-4F89-41D3-9A0C-0305E82C3301",
            "OPENPUSHHUB_SERVER_KEY": "sk_abc123",
            "EMPTY": ""
        ])
    }

    @Test("a malformed line is reported by number, without its content")
    func malformed() {
        let error = #expect(throws: OpenPushHubServerConfigurationError.malformedEnvironmentFile(
            path: "app.env",
            line: 2
        )) {
            try OpenPushHubEnvironmentFile.parse("A=1\nsk_secretwithoutname\n", path: "app.env")
        }
        #expect(error?.errorDescription?.contains("sk_secret") == false)
    }

    @Test("a missing file is unreadable")
    func missingFile() {
        #expect(throws: OpenPushHubServerConfigurationError.unreadableEnvironmentFile(
            path: "/nonexistent/app.env",
            reason: "no such file"
        )) {
            try OpenPushHubEnvironmentFile.load(path: "/nonexistent/app.env")
        }
    }

    @Test("fromEnvironmentFile loads a real file")
    func load() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openpushhub-\(UUID().uuidString).env")
        try """
        OPENPUSHHUB_BASE_URL=http://127.0.0.1:8097
        OPENPUSHHUB_APP_ID=3F2504E0-4F89-41D3-9A0C-0305E82C3301
        OPENPUSHHUB_SERVER_KEY=sk_abc123
        """.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        let configuration = try OpenPushHubServerConfiguration.fromEnvironmentFile(url.path)
        #expect(configuration.baseURL.absoluteString == "http://127.0.0.1:8097")
    }

    @Test("~/ expands to the home directory")
    func tilde() {
        #expect(OpenPushHubEnvironmentFile.expandingTilde("~/x.env").hasSuffix("/x.env"))
        #expect(!OpenPushHubEnvironmentFile.expandingTilde("~/x.env").hasPrefix("~"))
        #expect(OpenPushHubEnvironmentFile.expandingTilde("/abs/x.env") == "/abs/x.env")
    }
}
