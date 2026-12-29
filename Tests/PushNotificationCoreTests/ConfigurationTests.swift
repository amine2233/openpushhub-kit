import Foundation
import Testing
@testable import PushNotificationCore

@Suite("PushNotificationConfiguration")
struct ConfigurationTests {
    let appID = "838AFBB7-0045-4D85-9BBA-5FF938009546"
    let clientKey = "pk_AbCdEf0123456789AbCdEf0123456789"

    @Test("accepts an https URL, a UUID and a client key")
    func valid() throws {
        let configuration = try PushNotificationConfiguration(
            baseURL: #require(URL(string: "https://inlet.example.ts.net:8445")),
            appID: appID,
            clientKey: clientKey
        )
        #expect(configuration.baseURL.absoluteString == "https://inlet.example.ts.net:8445")
        #expect(configuration.appID == UUID(uuidString: appID))
        #expect(configuration.clientKey == clientKey)
        #expect(configuration.apnsEnvironment == nil)
    }

    @Test("rejects a server key with an explicit message")
    func serverKeyRejected() throws {
        let error = #expect(throws: PushNotificationConfigurationError.self) {
            try PushNotificationConfiguration(
                baseURL: #require(URL(string: "https://openpushhub.test")),
                appID: appID,
                clientKey: "sk_0123456789012345678901234567890123456789"
            )
        }
        #expect(error == .serverKeyNotAllowed)
        #expect(error?.errorDescription?.contains("server key must never ship in an app") == true)
    }

    @Test(
        "rejects keys that are not client keys",
        arguments: ["", "pk_", "abc", "pk_with space", "pk_tiret-6", " sk_abc"]
    )
    func invalidClientKey(key: String) throws {
        #expect(throws: PushNotificationConfigurationError.self) {
            try PushNotificationConfiguration(
                baseURL: #require(URL(string: "https://openpushhub.test")),
                appID: appID,
                clientKey: key
            )
        }
    }

    @Test("the description masks the client key")
    func masked() throws {
        let configuration = try PushNotificationConfiguration(
            baseURL: #require(URL(string: "https://openpushhub.test")), appID: appID, clientKey: clientKey
        )
        #expect(!configuration.description.contains(clientKey))
        #expect(configuration.description.contains("pk_****6789"))
    }

    @Test("rejects an app id that is not a UUID")
    func invalidAppID() throws {
        let error = #expect(throws: PushNotificationConfigurationError.self) {
            try PushNotificationConfiguration(
                baseURL: #require(URL(string: "https://openpushhub.test")),
                appID: "app-1",
                clientKey: clientKey
            )
        }
        #expect(error == .invalidAppID("app-1"))
    }

    @Test("requires https", arguments: ["http://openpushhub.test", "http://192.168.0.2:8097"])
    func requiresHTTPS(url: String) throws {
        let error = #expect(throws: PushNotificationConfigurationError.self) {
            try PushNotificationConfiguration(
                baseURL: #require(URL(string: url)),
                appID: appID,
                clientKey: clientKey
            )
        }
        #expect(error == .insecureBaseURL(url))
    }

    @Test(
        "allows http for localhost only in DEBUG",
        arguments: ["http://localhost:8097", "http://127.0.0.1:8097"]
    )
    func localhost(url: String) throws {
        let debug = try PushNotificationConfiguration(
            baseURL: #require(URL(string: url)), appID: UUID(), clientKey: clientKey,
            apnsEnvironment: nil,
            allowsInsecureLocalhost: true
        )
        #expect(debug.baseURL.absoluteString == url)
        #expect(throws: PushNotificationConfigurationError.insecureBaseURL(url)) {
            try PushNotificationConfiguration(
                baseURL: #require(URL(string: url)), appID: UUID(), clientKey: clientKey,
                apnsEnvironment: nil, allowsInsecureLocalhost: false
            )
        }
    }

    @Test(
        "rejects other schemes, queries and missing hosts",
        arguments: ["ftp://openpushhub.test", "https://openpushhub.test?x=1", "openpushhub.test"]
    )
    func invalidURL(url: String) throws {
        #expect(throws: PushNotificationConfigurationError.self) {
            try PushNotificationConfiguration(
                baseURL: #require(URL(string: url)),
                appID: appID,
                clientKey: clientKey
            )
        }
    }

    @Test("drops a trailing slash or /v1", arguments: [
        ("https://openpushhub.test/", "https://openpushhub.test"),
        ("https://openpushhub.test/v1", "https://openpushhub.test"),
        ("https://openpushhub.test/v1/", "https://openpushhub.test"),
        ("https://proxy.test/openpushhub/", "https://proxy.test/openpushhub")
    ])
    func normalisesPath(input: String, expected: String) throws {
        let configuration = try PushNotificationConfiguration(
            baseURL: #require(URL(string: input)),
            appID: appID,
            clientKey: clientKey
        )
        #expect(configuration.baseURL.absoluteString == expected)
    }

    @Test("reads Info.plist keys, trimming whitespace")
    func infoPlist() throws {
        let configuration = try PushNotificationConfiguration(infoDictionary: [
            "OpenPushHubBaseURL": " https://openpushhub.test ",
            "OpenPushHubAppID": appID,
            "OpenPushHubClientKey": "\(clientKey)\n",
            "OpenPushHubAPNsEnvironment": "production"
        ])
        #expect(configuration.baseURL.absoluteString == "https://openpushhub.test")
        #expect(configuration.clientKey == clientKey)
        #expect(configuration.apnsEnvironment == .production)
    }

    @Test("falls back to the deprecated PushHub* Info.plist keys, the new keys win")
    func legacyInfoPlist() throws {
        let legacy = try PushNotificationConfiguration(infoDictionary: [
            "PushHubBaseURL": "https://legacy.test",
            "PushHubAppID": appID,
            "PushHubClientKey": clientKey,
            "PushHubAPNsEnvironment": "sandbox"
        ])
        #expect(legacy.baseURL.absoluteString == "https://legacy.test")
        #expect(legacy.apnsEnvironment == .sandbox)

        let mixed = try PushNotificationConfiguration(infoDictionary: [
            "OpenPushHubBaseURL": "https://openpushhub.test",
            "PushHubBaseURL": "https://legacy.test",
            "OpenPushHubAppID": "$(OPENPUSHHUB_APP_ID)",
            "PushHubAppID": appID,
            "OpenPushHubClientKey": clientKey
        ])
        #expect(mixed.baseURL.absoluteString == "https://openpushhub.test")
        #expect(mixed.appID.uuidString == appID)
    }

    @Test("reports the missing Info.plist key, including unset xcconfig variables")
    func infoPlistMissing() {
        #expect(throws: PushNotificationConfigurationError.missingValue(key: "OpenPushHubClientKey")) {
            try PushNotificationConfiguration(infoDictionary: [
                "OpenPushHubBaseURL": "https://openpushhub.test", "OpenPushHubAppID": appID
            ])
        }
        #expect(throws: PushNotificationConfigurationError.missingValue(key: "OpenPushHubAppID")) {
            try PushNotificationConfiguration(infoDictionary: [
                "OpenPushHubBaseURL": "https://openpushhub.test", "OpenPushHubAppID": "$(OPENPUSHHUB_APP_ID)",
                "OpenPushHubClientKey": clientKey
            ])
        }
        #expect(throws: PushNotificationConfigurationError.missingValue(key: "OpenPushHubBaseURL")) {
            try PushNotificationConfiguration(infoDictionary: [
                "OpenPushHubBaseURL": "", "OpenPushHubAppID": appID, "OpenPushHubClientKey": clientKey
            ])
        }
    }

    @Test("rejects a server key coming from Info.plist")
    func infoPlistServerKey() {
        #expect(throws: PushNotificationConfigurationError.serverKeyNotAllowed) {
            try PushNotificationConfiguration(infoDictionary: [
                "OpenPushHubBaseURL": "https://openpushhub.test", "OpenPushHubAppID": appID,
                "OpenPushHubClientKey": "sk_secret"
            ])
        }
    }
}
