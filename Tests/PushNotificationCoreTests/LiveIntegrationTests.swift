import Foundation
import PushNotificationKitTesting
import Testing
@testable import PushNotificationCore

/// Runs against a real OpenPushHub when these variables are set (never commit their values):
///
/// - `OPENPUSHHUB_TEST_BASE_URL`: the public API, e.g. `https://openpushhub.example.ts.net:8445`
/// - `OPENPUSHHUB_TEST_APP_ID`: a throwaway OpenPushHub app
/// - `OPENPUSHHUB_TEST_CLIENT_KEY`: its client key (`pk_…`)
///
/// It registers a fake 64-hex token, so APNs answers `BadDeviceToken`: that proves the whole path
/// (SDK → OpenPushHub → APNs → delivery outcome) without a real device. `OPENPUSHHUB_TEST_TOKEN_FILE`, when
/// set,
/// receives the fake token so a script can inspect / clean the device afterwards.
@Suite(
    "Live OpenPushHub",
    .serialized,
    .enabled(if: LiveEnvironment.current != nil, "set OPENPUSHHUB_TEST_* to run")
)
struct LiveIntegrationTests {
    @Test(
        "register → identify → test push (BadDeviceToken) → logout → unregister",
        .enabled(if: ProcessInfo.processInfo.environment["OPENPUSHHUB_TEST_REGISTER_ONLY_USER"] == nil)
    )
    func liveFlow() async throws {
        let environment = try #require(LiveEnvironment.current)
        let configuration = try PushNotificationConfiguration(
            baseURL: environment.baseURL, appID: environment.appID, clientKey: environment.clientKey
        )
        let logger = RecordingPushLogger()
        let service = PushNotificationService(
            configuration: configuration,
            client: OpenPushHubHTTPClient(configuration: configuration),
            store: InMemoryPushTokenStore(),
            environmentProvider: FixedAPNsEnvironmentProvider(.sandbox),
            contextProvider: FixedDeviceContextProvider(DeviceContext(
                locale: "fr-FR", appVersion: "0.0.0 (sdk-live-test)", osVersion: "iOS 18.0",
                deviceModel: "iPhone17,1"
            )),
            logger: logger
        )
        let token = Data((0 ..< 32).map { _ in UInt8.random(in: 0 ... 255) })
        if let file = ProcessInfo.processInfo.environment["OPENPUSHHUB_TEST_TOKEN_FILE"] {
            try token.pushTokenHex.write(toFile: file, atomically: true, encoding: .utf8)
        }

        let registered = try #require(try await service.register(deviceToken: token).device)
        #expect(registered.token == token.pushTokenHex)
        #expect(registered.userId == nil)
        #expect(registered.apnsEnvironment == .sandbox)
        #expect(registered.status == .active)

        let identified = try #require(try await service.identify(userId: "sdk-live-user").device)
        #expect(identified.userId == "sdk-live-user")
        #expect(identified.deviceModel == "iPhone17,1")
        #expect(identified.appVersion == "0.0.0 (sdk-live-test)")
        #expect(
            logger.messages.contains { $0.contains("attached to its user") },
            "identify must go through PATCH /v1/devices/{token}, not the re-registration fallback"
        )

        let result = try await service.sendTestNotification(
            title: "SDK live test",
            body: "BadDeviceToken expected"
        )
        print(
            "live test push: push=\(result.pushStatus.rawValue) delivery=\(result.deliveryStatus?.rawValue ?? "-") reason=\(result.reason ?? "-") http=\(result.httpStatus.map(String.init) ?? "-")"
        )
        #expect(!result.isAccepted)
        #expect(result.deliveryStatus == .invalidToken || result.deliveryStatus == .failed)

        await #expect(throws: PushNotificationError.self) { try await service.sendTestNotification() }

        if ProcessInfo.processInfo.environment["OPENPUSHHUB_TEST_KEEP_USER"] == nil {
            // The test push made the device invalid: logout falls back to a fresh registration (409 → POST).
            let loggedOut = try await service.logout()
            #expect(loggedOut.device?.userId == nil)
            try await service.unregister()
        }
        #expect(logger.messages
            .allSatisfy { !$0.contains(environment.clientKey) && !$0.contains(token.pushTokenHex) })
    }

    /// A silent self-test (`background: true`): OpenPushHub sends a background push (no alert) and returns
    /// APNs'
    /// answer, `BadDeviceToken` for the fake token. A background test with a title is refused (422).
    @Test(
        "silent test push (background) → BadDeviceToken; with a title → 422",
        .enabled(if: ProcessInfo.processInfo.environment["OPENPUSHHUB_TEST_REGISTER_ONLY_USER"] == nil)
    )
    func liveSilentTest() async throws {
        let environment = try #require(LiveEnvironment.current)
        let configuration = try PushNotificationConfiguration(
            baseURL: environment.baseURL, appID: environment.appID, clientKey: environment.clientKey
        )
        let client = OpenPushHubHTTPClient(configuration: configuration)
        let service = PushNotificationService(
            configuration: configuration,
            client: client,
            store: InMemoryPushTokenStore(),
            environmentProvider: FixedAPNsEnvironmentProvider(.sandbox),
            contextProvider: FixedDeviceContextProvider(DeviceContext(
                appVersion: "0.0.0 (sdk-live-test)",
                deviceModel: "iPhone17,1"
            ))
        )
        let token = Data((0 ..< 32).map { _ in UInt8.random(in: 0 ... 255) })
        try await service.register(deviceToken: token)

        // Checked before the rate limit is consumed.
        do {
            _ = try await service.sendTestNotification(PushTestRequest(title: "x", isBackground: true))
            Issue.record("expected 422")
        } catch let .server(error) {
            #expect(error.statusCode == 422)
            #expect(error.fields["title"] != nil)
        }

        let result = try await service.sendTestNotification(
            background: true,
            data: ["kind": .string("refresh")]
        )
        print(
            "live silent test: push=\(result.pushStatus.rawValue) delivery=\(result.deliveryStatus?.rawValue ?? "-") reason=\(result.reason ?? "-")"
        )
        #expect(result.deliveryStatus == .invalidToken)
        #expect(result.reason == "BadDeviceToken")
        try? await service.unregister()
    }

    /// Leaves an active fake device attached to `OPENPUSHHUB_TEST_REGISTER_ONLY_USER`, so a backend script
    /// can
    /// send to that user (`send-push.sh --user`) and see APNs' `BadDeviceToken`. Clean the device afterwards.
    @Test(
        "register + identify only (for the server-side send test)",
        .enabled(if: ProcessInfo.processInfo.environment["OPENPUSHHUB_TEST_REGISTER_ONLY_USER"] != nil)
    )
    func registerOnly() async throws {
        let environment = try #require(LiveEnvironment.current)
        let user = try #require(ProcessInfo.processInfo.environment["OPENPUSHHUB_TEST_REGISTER_ONLY_USER"])
        let configuration = try PushNotificationConfiguration(
            baseURL: environment.baseURL, appID: environment.appID, clientKey: environment.clientKey
        )
        let service = PushNotificationService(
            configuration: configuration,
            client: OpenPushHubHTTPClient(configuration: configuration),
            store: InMemoryPushTokenStore(),
            environmentProvider: FixedAPNsEnvironmentProvider(.sandbox),
            contextProvider: FixedDeviceContextProvider(DeviceContext(
                appVersion: "0.0.0 (sdk-live-test)",
                deviceModel: "iPhone17,1"
            ))
        )
        let token = Data((0 ..< 32).map { _ in UInt8.random(in: 0 ... 255) })
        if let file = ProcessInfo.processInfo.environment["OPENPUSHHUB_TEST_TOKEN_FILE"] {
            try token.pushTokenHex.write(toFile: file, atomically: true, encoding: .utf8)
        }
        try await service.register(deviceToken: token)
        let device = try #require(try await service.identify(userId: user).device)
        #expect(device.userId == user)
        #expect(device.status == .active)
    }
}

struct LiveEnvironment {
    var baseURL: URL
    var appID: String
    var clientKey: String

    static var current: LiveEnvironment? {
        let environment = ProcessInfo.processInfo.environment
        guard let url = environment["OPENPUSHHUB_TEST_BASE_URL"].flatMap(URL.init(string:)),
              let appID = environment["OPENPUSHHUB_TEST_APP_ID"],
              let key = environment["OPENPUSHHUB_TEST_CLIENT_KEY"]
        else { return nil }

        return LiveEnvironment(baseURL: url, appID: appID, clientKey: key)
    }
}
