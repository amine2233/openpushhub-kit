import Foundation
import PushNotificationKitTesting
import Synchronization
import Testing
@testable import PushNotificationCore

/// The real HTTP client and service against a mocked URLProtocol, emulating OpenPushHub's behaviour.
@Suite("Service over HTTP (mocked URLProtocol)")
struct EndToEndTests {
    /// A tiny in-memory OpenPushHub: devices by token, PATCH needs a known active device, 1 test per 10 s.
    final class FakeOpenPushHub: Sendable {
        private let devices = Mutex<[String: (userId: String?, active: Bool)]>([:])
        private let tests = Mutex(0)

        func handle(_ request: RecordedRequest) -> StubResponse {
            let parts = request.url.pathComponents.filter { $0 != "/" }
            guard request.header("X-OpenPushHub-Client-Key") == "pk_TestClientKey0123456789abcdefgh" else {
                return StubResponse(
                    status: 401,
                    json: Fixtures.errorJSON(code: "unauthorized", reason: "unknown client key")
                )
            }

            switch (request.method, parts.count) {
            case ("POST", 2):
                let json = request.json ?? [:]
                let token = json["token"] as? String ?? ""
                let user = json["userId"] as? String
                devices.withLock { $0[token] = (user, true) }
                return StubResponse(status: 200, json: Fixtures.deviceJSON(token: token, userId: user))
            case ("PATCH", 3):
                let token = parts[2]
                guard let device = devices.withLock({ $0[token] }) else {
                    return StubResponse(
                        status: 404,
                        json: Fixtures.errorJSON(
                            code: "not_found",
                            reason: "device token not registered for this app"
                        )
                    )
                }
                guard device.active else {
                    return StubResponse(
                        status: 409,
                        json: Fixtures.errorJSON(
                            code: "conflict",
                            reason: "device is not active, register it again"
                        )
                    )
                }

                let json = request.json ?? [:]
                let user = json["userId"] as? String
                devices.withLock { $0[token] = (user, true) }
                return StubResponse(status: 200, json: Fixtures.deviceJSON(token: token, userId: user))
            case ("DELETE", 3):
                let token = parts[2]
                guard devices.withLock({ $0[token] }) != nil else {
                    return StubResponse(
                        status: 404,
                        json: Fixtures.errorJSON(code: "not_found", reason: "unknown")
                    )
                }

                devices.withLock { $0[token]?.active = false }
                return StubResponse(status: 204, json: "")
            case ("POST", 4):
                let count = tests.withLock { count in
                    count += 1
                    return count
                }
                if count > 1 {
                    return StubResponse(
                        status: 429,
                        headers: ["Content-Type": "application/json", "Retry-After": "10"],
                        json: Fixtures.errorJSON(
                            code: "rate_limited",
                            reason: "1 test push per device every 10 s"
                        )
                    )
                }
                return StubResponse(
                    status: 200,
                    json: Fixtures.testPushJSON(
                        status: "invalidToken",
                        reason: "BadDeviceToken",
                        httpStatus: 400,
                        pushStatus: "failed"
                    )
                )
            default:
                return StubResponse(
                    status: 404,
                    json: Fixtures.errorJSON(code: "not_found", reason: "Not Found")
                )
            }
        }

        func user(of token: String) -> String?? {
            devices.withLock { $0[token].map(\.userId) }
        }

        func isActive(_ token: String) -> Bool? {
            devices.withLock { $0[token]?.active }
        }

        func forget(_ token: String) {
            _ = devices.withLock { $0.removeValue(forKey: token) }
        }
    }

    @Test("anonymous register → identify → test push → logout → unregister")
    func fullFlow() async throws {
        let hub = FakeOpenPushHub()
        let baseURL = MockURLProtocol.register { hub.handle($0) }
        let store = InMemoryPushTokenStore()
        let service = try PushNotificationService(
            configuration: PushNotificationConfiguration(
                baseURL: baseURL,
                appID: Fixtures.appID,
                clientKey: "pk_TestClientKey0123456789abcdefgh"
            ),
            client: Fixtures.client(baseURL: baseURL),
            store: store,
            environmentProvider: FixedAPNsEnvironmentProvider(.sandbox),
            contextProvider: SystemDeviceContextProvider(
                infoDictionary: ["CFBundleShortVersionString": "1.0"]
            ),
            retryPolicy: .none
        )
        let token = Data(repeating: 0x5A, count: 32)
        let hex = token.pushTokenHex

        let registered = try await service.register(deviceToken: token)
        #expect(registered.device?.userId == nil)
        #expect(hub.user(of: hex) == .some(nil))

        try await service.identify(userId: "u-123")
        #expect(hub.user(of: hex) == .some("u-123"))

        let result = try await service.sendTestNotification(title: "Test", body: "Hello")
        #expect(result.deliveryStatus == .invalidToken)
        #expect(result.reason == "BadDeviceToken")
        await #expect(throws: PushNotificationError.rateLimited(retryAfter: .seconds(10))) {
            try await service.sendTestNotification()
        }

        try await service.logout()
        #expect(hub.user(of: hex) == .some(nil))

        try await service.unregister()
        #expect(hub.isActive(hex) == false)

        let methods = MockURLProtocol.requests(for: baseURL).map { "\($0.method) \($0.url.path)" }
        #expect(methods == [
            "POST /v1/devices",
            "PATCH /v1/devices/\(hex)",
            "POST /v1/devices/\(hex)/test",
            "POST /v1/devices/\(hex)/test",
            "PATCH /v1/devices/\(hex)",
            "DELETE /v1/devices/\(hex)"
        ])
    }

    @Test("a device OpenPushHub forgot is registered again with the user on identify")
    func forgottenDevice() async throws {
        let hub = FakeOpenPushHub()
        let baseURL = MockURLProtocol.register { hub.handle($0) }
        let service = try PushNotificationService(
            configuration: PushNotificationConfiguration(
                baseURL: baseURL,
                appID: Fixtures.appID,
                clientKey: "pk_TestClientKey0123456789abcdefgh"
            ),
            client: Fixtures.client(baseURL: baseURL),
            store: InMemoryPushTokenStore(),
            environmentProvider: FixedAPNsEnvironmentProvider(.sandbox),
            contextProvider: FixedDeviceContextProvider(DeviceContext()),
            retryPolicy: .none
        )
        let token = Data(repeating: 0x33, count: 32)
        try await service.register(deviceToken: token)
        hub.forget(token.pushTokenHex)

        let outcome = try await service.identify(userId: "u-7")
        #expect(outcome.device?.userId == "u-7")
        #expect(hub.user(of: token.pushTokenHex) == .some("u-7"))
        let methods = MockURLProtocol.requests(for: baseURL).map(\.method)
        #expect(methods == ["POST", "PATCH", "POST"])
    }
}
