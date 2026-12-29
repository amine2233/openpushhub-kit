import Foundation
import Testing
@testable import PushNotificationCore

@Suite("OpenPushHubHTTPClient")
struct HTTPClientTests {
    let registration = DeviceRegistration(
        token: Fixtures.token,
        apnsEnvironment: .sandbox,
        userId: nil,
        locale: "fr-FR",
        appVersion: "1.0 (1)",
        osVersion: "iOS 18.0",
        deviceModel: "iPhone17,1"
    )

    // MARK: Request building

    @Test("POST /v1/devices sends both headers and the SPEC field names")
    func registerRequest() async throws {
        let baseURL = MockURLProtocol.register { _ in StubResponse(status: 200, json: Fixtures.deviceJSON()) }
        let device = try await Fixtures.client(baseURL: baseURL).registerDevice(registration)

        let request = try #require(MockURLProtocol.requests(for: baseURL).first)
        #expect(request.method == "POST")
        #expect(request.url.path == "/v1/devices")
        #expect(request.header("X-OpenPushHub-Client-Key") == "pk_TestClientKey0123456789abcdefgh")
        #expect(request.header("X-OpenPushHub-App-Id") == Fixtures.appID)
        #expect(request.header("Content-Type") == "application/json")
        #expect(request.header("Authorization") == nil)
        let json = try #require(request.json)
        #expect(Set(json.keys) == [
            "token",
            "platform",
            "apnsEnvironment",
            "locale",
            "appVersion",
            "osVersion",
            "deviceModel"
        ])
        #expect(json["token"] as? String == Fixtures.token)
        #expect(json["platform"] as? String == "ios")
        #expect(json["apnsEnvironment"] as? String == "sandbox")
        #expect(json["userId"] == nil, "an anonymous registration omits userId")

        #expect(device.token == Fixtures.token)
        #expect(device.status == .active)
        #expect(device.updatedAt != nil, "fractional-second dates decode")
    }

    @Test("POST /v1/devices carries userId when identified")
    func registerWithUser() async throws {
        let baseURL = MockURLProtocol.register { _ in StubResponse(
            status: 200,
            json: Fixtures.deviceJSON(userId: "u-1")
        ) }
        var withUser = registration
        withUser.userId = "u-1"
        _ = try await Fixtures.client(baseURL: baseURL).registerDevice(withUser)
        let json = try #require(MockURLProtocol.requests(for: baseURL).first?.json)
        #expect(json["userId"] as? String == "u-1")
    }

    @Test("PATCH sends userId, or an explicit null to detach")
    func updateRequest() async throws {
        let baseURL = MockURLProtocol.register { _ in StubResponse(status: 200, json: Fixtures.deviceJSON()) }
        let client = Fixtures.client(baseURL: baseURL)
        _ = try await client.updateDevice(token: Fixtures.token, DeviceUpdate(userId: .set("u-123")))
        _ = try await client.updateDevice(token: Fixtures.token, DeviceUpdate(userId: .clear))

        let requests = MockURLProtocol.requests(for: baseURL)
        #expect(requests.count == 2)
        #expect(requests
            .allSatisfy { $0.method == "PATCH" && $0.url.path == "/v1/devices/\(Fixtures.token)" })
        #expect(String(decoding: requests[0].body, as: UTF8.self) == #"{"userId":"u-123"}"#)
        #expect(String(decoding: requests[1].body, as: UTF8.self) == #"{"userId":null}"#)
    }

    @Test("DELETE /v1/devices/{token} has no body and accepts 204")
    func unregisterRequest() async throws {
        let baseURL = MockURLProtocol.register { _ in StubResponse(status: 204, json: "") }
        try await Fixtures.client(baseURL: baseURL).unregisterDevice(token: Fixtures.token)
        let request = try #require(MockURLProtocol.requests(for: baseURL).first)
        #expect(request.method == "DELETE")
        #expect(request.url.path == "/v1/devices/\(Fixtures.token)")
        #expect(request.body.isEmpty)
        #expect(request.header("X-OpenPushHub-Client-Key") != nil)
    }

    @Test("POST /v1/devices/{token}/test sends title and body and decodes APNs' answer")
    func pushSent() async throws {
        let baseURL = MockURLProtocol.register { _ in
            StubResponse(
                status: 200,
                json: Fixtures.testPushJSON(status: "sent", reason: nil, httpStatus: 200)
            )
        }
        let result = try await Fixtures.client(baseURL: baseURL).sendTestNotification(
            token: Fixtures.token,
            title: "Hi",
            body: "There"
        )
        let request = try #require(MockURLProtocol.requests(for: baseURL).first)
        #expect(request.url.path == "/v1/devices/\(Fixtures.token)/test")
        #expect(String(decoding: request.body, as: UTF8.self) == #"{"body":"There","title":"Hi"}"#)
        #expect(result.isAccepted)
        #expect(result.pushID == UUID(uuidString: "1B4E28BA-2FA1-11D2-883F-0016D3CCA427"))
        #expect(result.httpStatus == 200)
        #expect(result.providerMessageID != nil)
    }

    @Test("a silent test sends background and data, without title nor body")
    func silentTest() async throws {
        let baseURL = MockURLProtocol.register { _ in
            StubResponse(
                status: 200,
                json: Fixtures.testPushJSON(status: "sent", reason: nil, httpStatus: 200)
            )
        }
        _ = try await Fixtures.client(baseURL: baseURL).sendTestNotification(
            token: Fixtures.token,
            .silent(data: ["kind": .string("refresh")])
        )
        let request = try #require(MockURLProtocol.requests(for: baseURL).first)
        #expect(String(decoding: request.body, as: UTF8.self) ==
            #"{"background":true,"data":{"kind":"refresh"}}"#)
    }

    @Test("a plain test still sends an empty body object")
    func defaultTestBody() async throws {
        let baseURL = MockURLProtocol.register { _ in
            StubResponse(
                status: 200,
                json: Fixtures.testPushJSON(status: "sent", reason: nil, httpStatus: 200)
            )
        }
        _ = try await Fixtures.client(baseURL: baseURL).sendTestNotification(
            token: Fixtures.token,
            PushTestRequest()
        )
        let request = try #require(MockURLProtocol.requests(for: baseURL).first)
        #expect(String(decoding: request.body, as: UTF8.self) == "{}")
    }

    @Test("a BadDeviceToken outcome is a result, not an error")
    func pushBadDeviceToken() async throws {
        let baseURL = MockURLProtocol.register { _ in
            StubResponse(
                status: 200,
                json: Fixtures.testPushJSON(
                    status: "invalidToken",
                    reason: "BadDeviceToken",
                    httpStatus: 400,
                    pushStatus: "failed"
                )
            )
        }
        let result = try await Fixtures.client(baseURL: baseURL).sendTestNotification(
            token: Fixtures.token,
            title: nil,
            body: nil
        )
        #expect(!result.isAccepted)
        #expect(result.deliveryStatus == .invalidToken)
        #expect(result.pushStatus == .failed)
        #expect(result.reason == "BadDeviceToken")
        #expect(result.httpStatus == 400)
        #expect(result.error == "1 device token invalid")
        let request = try #require(MockURLProtocol.requests(for: baseURL).first)
        #expect(String(decoding: request.body, as: UTF8.self) == "{}")
    }

    // MARK: Error mapping

    @Test("422 maps the envelope with its fields")
    func validationError() async throws {
        let baseURL = MockURLProtocol.register { _ in
            StubResponse(
                status: 422,
                json: Fixtures.errorJSON(
                    code: "validation_failed",
                    reason: "invalid",
                    fields: #"{"userId":["too long (256 max)"]}"#
                )
            )
        }
        let error = await #expect(throws: PushNotificationError.self) {
            try await Fixtures.client(baseURL: baseURL).registerDevice(registration)
        }
        guard case let .server(apiError) = error else {
            Issue.record("expected a server error, got \(String(describing: error))")
            return
        }

        #expect(apiError.statusCode == 422)
        #expect(apiError.code == .validationFailed)
        #expect(apiError.reason == "invalid")
        #expect(apiError.fields == ["userId": ["too long (256 max)"]])
        #expect(error?.isTransient == false)
    }

    @Test("401, 404, 409 keep their codes", arguments: [
        (401, "unauthorized", OpenPushHubErrorCode.unauthorized),
        (404, "not_found", OpenPushHubErrorCode.notFound),
        (409, "conflict", OpenPushHubErrorCode.conflict)
    ])
    func codes(status: Int, code: String, expected: OpenPushHubErrorCode) async throws {
        let baseURL = MockURLProtocol.register { _ in StubResponse(
            status: status,
            json: Fixtures.errorJSON(code: code, reason: "nope")
        ) }
        let error = await #expect(throws: PushNotificationError.self) {
            try await Fixtures.client(baseURL: baseURL).updateDevice(
                token: Fixtures.token,
                DeviceUpdate(userId: .clear)
            )
        }
        #expect(error == .server(OpenPushHubAPIError(statusCode: status, code: expected, reason: "nope")))
    }

    @Test("429 becomes rateLimited with the Retry-After delay")
    func rateLimited() async throws {
        let baseURL = MockURLProtocol.register { _ in
            StubResponse(
                status: 429,
                headers: ["Content-Type": "application/json", "Retry-After": "10"],
                json: Fixtures.errorJSON(code: "rate_limited", reason: "1 test push per device every 10 s")
            )
        }
        let error = await #expect(throws: PushNotificationError.self) {
            try await Fixtures.client(baseURL: baseURL).sendTestNotification(
                token: Fixtures.token,
                title: nil,
                body: nil
            )
        }
        #expect(error == .rateLimited(retryAfter: .seconds(10)))
    }

    @Test("a non-JSON 502 is a transient server error with code unknown")
    func badGateway() async throws {
        let baseURL = MockURLProtocol.register { _ in
            StubResponse(
                status: 502,
                headers: ["Content-Type": "text/html"],
                json: "<html>Bad Gateway</html>"
            )
        }
        let error = await #expect(throws: PushNotificationError.self) {
            try await Fixtures.client(baseURL: baseURL).registerDevice(registration)
        }
        #expect(error == .server(OpenPushHubAPIError(statusCode: 502, code: .unknown, reason: "HTTP 502")))
        #expect(error?.isTransient == true)
    }

    @Test("an unreadable 200 is an invalidResponse")
    func undecodable() async throws {
        let baseURL = MockURLProtocol
            .register { _ in StubResponse(status: 200, json: #"{"unexpected":true}"#) }
        let error = await #expect(throws: PushNotificationError.self) {
            try await Fixtures.client(baseURL: baseURL).registerDevice(registration)
        }
        guard case .invalidResponse = error else {
            Issue.record("expected invalidResponse, got \(String(describing: error))")
            return
        }
    }

    @Test("Retry-After parses seconds and HTTP dates")
    func retryAfterParsing() {
        #expect(RetryAfter.parse("10") == .seconds(10))
        #expect(RetryAfter.parse("1.5") == .milliseconds(1_500))
        #expect(RetryAfter.parse(nil) == nil)
        #expect(RetryAfter.parse("soon") == nil)
        let now = Date(timeIntervalSince1970: 1_798_531_200) // Tue, 29 Dec 2026 08:00:00 GMT
        #expect(RetryAfter.parse("Tue, 29 Dec 2026 08:00:30 GMT", now: now) == .seconds(30))
    }
}

@Suite("Token hex")
struct TokenHexTests {
    @Test("encodes bytes as lowercase hex, two characters per byte")
    func hex() {
        #expect(Data([0x00, 0x0F, 0xA0, 0xFF]).pushTokenHex == "000fa0ff")
        #expect(Data().pushTokenHex.isEmpty)
        let token = Data((0 ..< 32).map { UInt8($0 * 7 % 256) })
        #expect(token.pushTokenHex.count == 64)
        #expect(token.pushTokenHex.allSatisfy { "0123456789abcdef".contains($0) })
    }
}
