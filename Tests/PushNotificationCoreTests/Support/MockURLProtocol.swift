import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PushNotificationCore
import Synchronization

/// A recorded request, with its body read from `httpBody` or `httpBodyStream`.
struct RecordedRequest: Sendable {
    var method: String
    var url: URL
    var headers: [String: String]
    var body: Data

    func header(_ name: String) -> String? {
        headers.first { $0.key.lowercased() == name.lowercased() }?.value
    }

    var json: [String: Any]? {
        (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
    }
}

/// Stubbed answer.
struct StubResponse: Sendable {
    var status: Int
    var headers: [String: String] = ["Content-Type": "application/json"]
    var body: Data

    init(status: Int, headers: [String: String] = ["Content-Type": "application/json"], json: String) {
        self.status = status
        self.headers = headers
        self.body = Data(json.utf8)
    }
}

/// A `URLProtocol` answering from per-host handlers, so suites running in parallel do not collide:
/// each test uses its own host.
final class MockURLProtocol: URLProtocol {
    typealias Handler = @Sendable (RecordedRequest) -> StubResponse

    private static let handlers = Mutex<[String: Handler]>([:])
    private static let recorded = Mutex<[String: [RecordedRequest]]>([:])

    /// Registers a handler for a fresh host and returns that host's base URL.
    static func register(_ handler: @escaping Handler) -> URL {
        let host = "openpushhub-\(UUID().uuidString.lowercased()).test"
        handlers.withLock { $0[host] = handler }
        return URL(string: "https://\(host)")!
    }

    static func requests(for baseURL: URL) -> [RecordedRequest] {
        recorded.withLock { $0[baseURL.host ?? ""] ?? [] }
    }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let host = request.url?.host ?? ""
        let recordedRequest = RecordedRequest(
            method: request.httpMethod ?? "GET",
            url: request.url!,
            headers: request.allHTTPHeaderFields ?? [:],
            body: Self.body(of: request)
        )
        Self.recorded.withLock { $0[host, default: []].append(recordedRequest) }
        guard let handler = Self.handlers.withLock({ $0[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }

        let stub = handler(recordedRequest)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: stub.status,
            httpVersion: "HTTP/1.1",
            headerFields: stub.headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }

        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }

            data.append(buffer, count: count)
        }
        return data
    }
}

enum Fixtures {
    static let appID = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
    static let token = String(repeating: "0a1b", count: 16)

    static func deviceJSON(
        token: String = token,
        userId: String? = nil,
        status: String = "active"
    ) -> String {
        let user = userId.map { "\"\($0)\"" } ?? "null"
        return """
        {"id":"C56A4180-65AA-42EC-A945-5FD21DEC0538","appId":"\(appID)","platform":"ios","token":"\(token)",
         "apnsEnvironment":"sandbox","userId":\(
             user
         ),"locale":"fr-FR","appVersion":"1.0 (1)","osVersion":"iOS 18.0",
         "deviceModel":"iPhone17,1","status":"\(
             status
         )","invalidReason":null,"createdAt":"2026-12-29T08:00:00Z",
         "updatedAt":"2026-12-29T08:00:00.123Z","lastSeenAt":"2026-12-29T08:00:00Z"}
        """
    }

    static func testPushJSON(
        status: String,
        reason: String?,
        httpStatus: Int?,
        pushStatus: String = "completed"
    ) -> String {
        let reasonJSON = reason.map { "\"\($0)\"" } ?? "null"
        let http = httpStatus.map(String.init) ?? "null"
        return """
        {"push":{"id":"1B4E28BA-2FA1-11D2-883F-0016D3CCA427","appId":"\(appID)","source":"test","status":"\(
            pushStatus
        )",
          "target":{"type":"devices","deviceIds":["C56A4180-65AA-42EC-A945-5FD21DEC0538"]},
          "notification":{"title":"Test","body":"Hello","contentAvailable":false,"mutableContent":false,"pushType":"alert","priority":"high"},
          "targeted":1,"sent":\(status == "sent" ? 1 : 0),"failed":\(status == "failed" ? 1 :
            0),"invalidTokens":\(status == "invalidToken" ? 1 : 0),
          "error":\(status == "invalidToken" ? "\"1 device token invalid\"" : "null"),
          "createdAt":"2026-12-29T08:00:00Z","startedAt":"2026-12-29T08:00:00Z","completedAt":"2026-12-29T08:00:01Z"},
         "delivery":{"id":"2D5C5E7A-3B65-4C1C-9A39-0C3D8E0F5A11","pushId":"1B4E28BA-2FA1-11D2-883F-0016D3CCA427",
          "deviceId":"C56A4180-65AA-42EC-A945-5FD21DEC0538","platform":"ios","status":"\(status)",
          "providerMessageId":\(status == "sent" ? "\"8C4B0B8E-0000-0000-0000-000000000001\"" : "null"),
          "reason":\(reasonJSON),"httpStatus":\(http),"attemptedAt":"2026-12-29T08:00:01Z"}}
        """
    }

    static func errorJSON(code: String, reason: String, fields: String? = nil) -> String {
        if let fields {
            return #"{"error":true,"reason":"\#(reason)","code":"\#(code)","fields":\#(fields)}"#
        }
        return #"{"error":true,"reason":"\#(reason)","code":"\#(code)"}"#
    }

    static func client(baseURL: URL) -> OpenPushHubHTTPClient {
        let configuration = try! PushNotificationConfiguration(
            baseURL: baseURL, appID: appID, clientKey: "pk_TestClientKey0123456789abcdefgh"
        )
        return OpenPushHubHTTPClient(
            configuration: configuration,
            transport: URLSessionHTTPTransport(session: MockURLProtocol.session())
        )
    }
}
