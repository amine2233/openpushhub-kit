import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// ``HTTPTransport`` over `URLSession`.
public final class URLSessionHTTPTransport: HTTPTransport, @unchecked Sendable {
    /// URLSession is thread-safe; `@unchecked` only because it is not marked Sendable on every platform.
    private let session: URLSession

    /// Creates a transport.
    ///
    /// - Parameter session: The session to use, an ephemeral one by default (no cookies, no cache).
    public init(session: URLSession = URLSession(configuration: .ephemeral)) {
        self.session = session
    }

    /// Sends the request with `URLSession.data(for:)`.
    public func send(_ request: URLRequest) async throws(PushNotificationError) -> HTTPResponse {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw PushNotificationError.invalidResponse("not an HTTP response")
            }

            var headers: [String: String] = [:]
            for (key, value) in http.allHeaderFields {
                headers[String(describing: key).lowercased()] = String(describing: value)
            }
            return HTTPResponse(statusCode: http.statusCode, headers: headers, body: data)
        } catch let error as PushNotificationError {
            throw error
        } catch let error as URLError {
            throw .network(code: error.code.rawValue, message: error.localizedDescription)
        } catch {
            let nsError = error as NSError
            throw .network(code: nsError.code, message: nsError.localizedDescription)
        }
    }
}

/// ``PushHubAPIClient`` speaking HTTP to PushHub's public API.
///
/// Every request carries `X-PushHub-Client-Key` (identifies the app) and `X-PushHub-App-Id` (the app UUID,
/// for a future server-side consistency check).
public struct PushHubHTTPClient: PushHubAPIClient {
    /// Name of the client key header.
    public static let clientKeyHeader = "X-PushHub-Client-Key"
    /// Name of the app id header.
    public static let appIDHeader = "X-PushHub-App-Id"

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

    // MARK: - PushHubAPIClient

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
        title: String?,
        body: String?
    ) async throws(PushNotificationError) -> PushTestResult {
        let request = try makeRequest(
            method: "POST",
            path: ["v1", "devices", token, "test"],
            body: TestPushRequest(title: title, body: body)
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
        let response = try await transport.send(request)
        guard (200 ..< 300).contains(response.statusCode) else {
            throw Self.mapError(response)
        }

        return response
    }

    // MARK: - Response mapping

    static func mapError(_ response: HTTPResponse) -> PushNotificationError {
        let retryAfter = RetryAfter.parse(response.headers["retry-after"])
        let apiError = if let envelope = try? decoder.decode(ErrorEnvelope.self, from: response.body) {
            PushHubAPIError(
                statusCode: response.statusCode,
                code: PushHubErrorCode(rawValue: envelope.code ?? PushHubErrorCode.unknown.rawValue),
                reason: envelope.reason ?? "HTTP \(response.statusCode)",
                fields: envelope.fields ?? [:],
                retryAfter: retryAfter
            )
        } else {
            PushHubAPIError(
                statusCode: response.statusCode,
                code: .unknown,
                reason: "HTTP \(response.statusCode)",
                retryAfter: retryAfter
            )
        }
        if response.statusCode == 429 || apiError.code == .rateLimited {
            return .rateLimited(retryAfter: retryAfter)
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
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date(text, strategy: .iso8601) { return date }
            if let date = try? Date(
                text,
                strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)
            ) {
                return date
            }
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "invalid ISO-8601 date \(text)"
                )
            )
        }
        return decoder
    }
}

// MARK: - Wire types

private struct Empty: Encodable {}

private struct TestPushRequest: Encodable {
    var title: String?
    var body: String?
}

private struct ErrorEnvelope: Decodable {
    var error: Bool?
    var reason: String?
    var code: String?
    var fields: [String: [String]]?
}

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

/// Parses `Retry-After` (delay in seconds or HTTP date).
enum RetryAfter {
    static func parse(_ value: String?, now: Date = Date()) -> Duration? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }

        if let seconds = Double(value), seconds >= 0 {
            return .milliseconds(Int64(seconds * 1_000))
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: value) else { return nil }

        let delay = max(0, date.timeIntervalSince(now))
        return .milliseconds(Int64(delay * 1_000))
    }
}
