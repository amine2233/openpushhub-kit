import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// ``OpenPushHubAPIClient`` speaking HTTP to OpenPushHub's public API.
///
/// Every request carries `X-OpenPushHub-Client-Key` (identifies the app) and `X-OpenPushHub-App-Id` (the app
/// UUID,
/// for a future server-side consistency check).
public struct OpenPushHubHTTPClient: OpenPushHubAPIClient {
    /// Name of the client key header.
    public static let clientKeyHeader = "X-OpenPushHub-Client-Key"
    /// Name of the app id header.
    public static let appIDHeader = "X-OpenPushHub-App-Id"

    private let configuration: PushNotificationConfiguration
    private let transport: any HTTPTransport

    /// Creates a client.
    ///
    /// - Parameters:
    ///   - configuration: Base URL, app id and client key.
    ///   - transport: How requests are sent, `URLSession` by default.
    public init(
        configuration: PushNotificationConfiguration,
        transport: any HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.configuration = configuration
        self.transport = transport
    }

    // MARK: - OpenPushHubAPIClient

    public func registerDevice(_ registration: DeviceRegistration) async throws(PushNotificationError)
        -> PushDevice {
        let request = try makeRequest(method: "POST", path: ["v1", "devices"], body: registration)
        return try await decode(PushDevice.self, from: send(request))
    }

    public func updateDevice(
        token: String,
        _ update: DeviceUpdate
    ) async throws(PushNotificationError) -> PushDevice {
        let request = try makeRequest(method: "PATCH", path: ["v1", "devices", token], body: update)
        return try await decode(PushDevice.self, from: send(request))
    }

    public func unregisterDevice(token: String) async throws(PushNotificationError) {
        let request = try makeRequest(method: "DELETE", path: ["v1", "devices", token], body: Empty?.none)
        _ = try await send(request)
    }

    public func sendTestNotification(
        token: String,
        _ testRequest: PushTestRequest
    ) async throws(PushNotificationError) -> PushTestResult {
        let request = try makeRequest(
            method: "POST",
            path: ["v1", "devices", token, "test"],
            body: testRequest
        )
        let wire = try await decode(TestPushWire.self, from: send(request))
        return PushTestResult(
            pushID: wire.push.id,
            pushStatus: wire.push.status,
            deliveryStatus: wire.delivery?.status,
            reason: wire.delivery?.reason,
            httpStatus: wire.delivery?.httpStatus,
            providerMessageID: wire.delivery?.providerMessageId,
            error: wire.push.error
        )
    }

    // MARK: - Request building

    func makeRequest(
        method: String,
        path: [String],
        body: (some Encodable)?
    ) throws(PushNotificationError) -> URLRequest {
        var url = configuration.baseURL
        for component in path {
            url.appendPathComponent(component)
        }
        var request = URLRequest(url: url, timeoutInterval: configuration.requestTimeout)
        request.httpMethod = method
        request.setValue(configuration.clientKey, forHTTPHeaderField: Self.clientKeyHeader)
        request.setValue(configuration.appID.uuidString, forHTTPHeaderField: Self.appIDHeader)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do {
                request.httpBody = try Self.encoder.encode(body)
            } catch {
                throw .invalidResponse("could not encode the request: \(error)")
            }
        }
        return request
    }

    private func send(_ request: URLRequest) async throws(PushNotificationError) -> HTTPResponse {
        let response: HTTPResponse
        do {
            response = try await transport.send(request)
        } catch {
            throw .network(code: error.code, message: error.message)
        }
        guard (200 ..< 300).contains(response.statusCode) else {
            throw Self.mapError(response)
        }

        return response
    }

    // MARK: - Response mapping

    static func mapError(_ response: HTTPResponse) -> PushNotificationError {
        let apiError = OpenPushHubWire.apiError(from: response)
        if response.statusCode == 429 || apiError.code == .rateLimited {
            return .rateLimited(retryAfter: apiError.retryAfter)
        }
        return .server(apiError)
    }

    private func decode<T: Decodable>(
        _ type: T.Type,
        from response: HTTPResponse
    ) throws(PushNotificationError) -> T {
        do {
            return try Self.decoder.decode(T.self, from: response.body)
        } catch {
            throw .invalidResponse("could not decode \(T.self): \(error)")
        }
    }

    static var encoder: JSONEncoder {
        OpenPushHubWire.makeEncoder()
    }

    static var decoder: JSONDecoder {
        OpenPushHubWire.makeDecoder()
    }
}

// MARK: - Wire types

private struct Empty: Encodable {}

private struct TestPushWire: Decodable {
    struct Push: Decodable {
        var id: UUID
        var status: PushStatus
        var error: String?
    }

    struct Delivery: Decodable {
        var status: PushDeliveryStatus
        var reason: String?
        var httpStatus: Int?
        var providerMessageId: String?
    }

    var push: Push
    var delivery: Delivery?
}
