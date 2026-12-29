import Foundation
import PushNotificationKitTesting
import Testing

/// Runs against a real PushHub when these variables are set (never commit their values):
///
/// - `PUSHHUB_BASE_URL`, `PUSHHUB_APP_ID`, `PUSHHUB_SERVER_KEY`: a throwaway PushHub app (its env file:
///   `set -a; . ~/secrets/app.env; set +a`)
/// - `PUSHHUB_TEST_CLIENT_KEY`: the app's iOS client key, to register a fake device
/// - `PUSHHUB_SERVER_LIVE_USER`: the user id of that fake device, for example `server-kit-check`
///
/// It registers a fake 64-hex token for the user, sends to the user with the server key and waits: APNs
/// answers `BadDeviceToken`, so the push ends `failed` with one invalid token. Then it checks `status`,
/// `cancel` (409 on a finished push), 404 and 401, and unregisters the device. Delete the device rows from
/// the admin afterwards (`DELETE /admin/api/devices/{id}`) to keep the app clean.
@Suite(
    "Live PushHub server API",
    .serialized,
    .enabled(if: ServerLiveEnvironment.current != nil, "set PUSHHUB_* to run")
)
struct ServerLiveIntegrationTests {
    @Test("send to a user (BadDeviceToken) → wait → status → cancel conflict → 404 → 401")
    func liveFlow() async throws {
        let environment = try #require(ServerLiveEnvironment.current)
        let pushHub = try PushHubServerClient.fromEnvironment(environment.variables)

        // A fake iOS device for the user, through the device API (client key).
        let deviceClient = try PushHubHTTPClient(configuration: PushNotificationConfiguration(
            baseURL: pushHub.configuration.baseURL,
            appID: pushHub.configuration.appID,
            clientKey: environment.clientKey
        ))
        let token = (0 ..< 32).map { _ in String(format: "%02x", UInt8.random(in: 0 ... 255)) }.joined()
        let device = try await deviceClient.registerDevice(DeviceRegistration(
            token: token,
            apnsEnvironment: .sandbox,
            userId: environment.userID,
            appVersion: "0.0.0 (server-kit-live-test)",
            deviceModel: "iPhone17,1"
        ))

        try await pushHub.verifyCredentials()
        #expect(try await pushHub.health().isOK)

        struct LivePush: Codable, Equatable { var kind: String; var attempt: Int }
        let receipt = try await pushHub.send(
            .alert(title: "Server kit live test", body: "BadDeviceToken expected"),
            to: .devices([device.id]),
            data: LivePush(kind: "live-test", attempt: 1)
        )
        #expect(receipt.status == .queued)
        #expect(receipt.appID == pushHub.configuration.appID)
        #expect(receipt.message.data["kind"] == .string("live-test"))

        let final = try await pushHub.waitUntilFinished(
            receipt.id,
            timeout: .seconds(60),
            pollInterval: .milliseconds(500)
        )
        #expect(final.status == .failed)
        #expect(final.progress.invalidTokens == 1)
        #expect(final.countsByPlatform["ios"]?.invalidTokens == 1)
        #expect(final.error == "BadDeviceToken", "the push-level error carries the APNs reason")

        let status = try await pushHub.status(of: receipt.id)
        #expect(status.status == .failed)

        do {
            _ = try await pushHub.cancel(receipt.id)
            Issue.record("expected 409: the push already finished")
        } catch .conflict {}
        do {
            _ = try await pushHub.status(of: UUID())
            Issue.record("expected 404")
        } catch .notFound {}

        let wrongKey = try PushHubServerClient(configuration: PushHubServerConfiguration(
            baseURL: pushHub.configuration.baseURL,
            appID: pushHub.configuration.appID,
            serverKey: "sk_" + String(repeating: "0", count: 40)
        ))
        do {
            try await wrongKey.verifyCredentials()
            Issue.record("expected 401")
        } catch .unauthorized {}

        try await deviceClient.unregisterDevice(token: token)
    }
}

struct ServerLiveEnvironment {
    var variables: [String: String]
    var clientKey: String
    var userID: String

    static var current: ServerLiveEnvironment? {
        let environment = ProcessInfo.processInfo.environment
        guard environment["PUSHHUB_SERVER_KEY"]?.isEmpty == false,
              let clientKey = environment["PUSHHUB_TEST_CLIENT_KEY"], !clientKey.isEmpty,
              let userID = environment["PUSHHUB_SERVER_LIVE_USER"], !userID.isEmpty
        else { return nil }

        return ServerLiveEnvironment(variables: environment, clientKey: clientKey, userID: userID)
    }
}
