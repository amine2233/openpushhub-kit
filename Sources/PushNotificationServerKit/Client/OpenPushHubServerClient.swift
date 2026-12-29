import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sends pushes to an app's users from its backend (Vapor, Hummingbird, a script…), over OpenPushHub's server
/// API with the app's **server key**.
///
/// ```swift
/// let openPushHub = try OpenPushHubServerClient(configuration: .fromEnvironment())
/// let receipt = try await openPushHub.send(.alert(title: "New message", body: "Sarah: hi!"), toUsers:
/// ["u-123"])
/// let final = try await openPushHub.waitUntilFinished(receipt.id)   // optional: completed / failed…
/// ```
///
/// A value type, `Sendable`: create it once (at boot) and share it. Requests go through an injected
/// ``HTTPTransport`` (`URLSession` by default, FoundationNetworking on Linux). Every request carries
/// `Authorization: Bearer sk_…` and `X-OpenPushHub-App-Id`; a send carries an `Idempotency-Key`.
/// Transient failures are retried per ``OpenPushHubServerRetryPolicy`` (never a send that may have been
/// stored).
public struct OpenPushHubServerClient: OpenPushHubServerAPIClient {
    /// Name of the idempotency key header sent with every push.
    public static let idempotencyKeyHeader = "Idempotency-Key"
    /// Name of the app id header.
    public static let appIDHeader = "X-OpenPushHub-App-Id"

    /// Base URL, app id and server key.
    public let configuration: OpenPushHubServerConfiguration
    /// The retry policy.
    public let retryPolicy: OpenPushHubServerRetryPolicy

    private let transport: any HTTPTransport
    private let sleep: @Sendable (Duration) async throws -> Void

    /// Creates a client.
    ///
    /// - Parameters:
    ///   - configuration: Base URL, app id and server key.
    ///   - transport: How requests are sent, `URLSession` by default.
    ///   - retryPolicy: How transient failures are retried.
    public init(
        configuration: OpenPushHubServerConfiguration,
        transport: any HTTPTransport = URLSessionHTTPTransport(),
        retryPolicy: OpenPushHubServerRetryPolicy = .default
    ) {
        self.init(
            configuration: configuration,
            transport: transport,
            retryPolicy: retryPolicy,
            sleep: { try await Task.sleep(for: $0) }
        )
    }

    /// Creates a client whose retry delays go through `sleep` (tests).
    package init(
        configuration: OpenPushHubServerConfiguration,
        transport: any HTTPTransport,
        retryPolicy: OpenPushHubServerRetryPolicy,
        sleep: @escaping @Sendable (Duration) async throws -> Void
    ) {
        self.configuration = configuration
        self.transport = transport
        self.retryPolicy = retryPolicy
        self.sleep = sleep
    }

    /// Creates a client from `OPENPUSHHUB_BASE_URL`, `OPENPUSHHUB_APP_ID` and `OPENPUSHHUB_SERVER_KEY`.
    ///
    /// - Parameter environment: The variables, the process environment by default.
    /// - Throws: ``OpenPushHubServerError/invalidConfiguration(_:)``.
    public static func fromEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws(OpenPushHubServerError) -> OpenPushHubServerClient {
        do {
            return try OpenPushHubServerClient(configuration: .fromEnvironment(environment))
        } catch {
            throw .invalidConfiguration(error)
        }
    }

    // MARK: - OpenPushHubServerAPIClient

    public func send(
        _ message: PushMessage,
        to target: PushTarget,
        idempotencyKey: String?
    ) async throws(OpenPushHubServerError) -> PushReceipt {
        do {
            try message.validate()
            try target.validate()
        } catch {
            throw .invalidRequest(error)
        }
        var request = try makeRequest(
            method: "POST",
            path: ["v1", "pushes"],
            body: SendBody(target: target, notification: message)
        )
        request.setValue(idempotencyKey ?? UUID().uuidString, forHTTPHeaderField: Self.idempotencyKeyHeader)
        return try await decode(PushReceipt.self, from: perform(request, isIdempotent: false))
    }

    public func status(of pushID: UUID) async throws(OpenPushHubServerError) -> PushReceipt {
        let request = try makeRequest(method: "GET", path: ["v1", "pushes", pushID.uuidString])
        return try await decode(PushReceipt.self, from: perform(request, isIdempotent: true))
    }

    public func cancel(_ pushID: UUID) async throws(OpenPushHubServerError) -> PushReceipt {
        let request = try makeRequest(method: "DELETE", path: ["v1", "pushes", pushID.uuidString])
        return try await decode(PushReceipt.self, from: perform(request, isIdempotent: true))
    }

    public func health() async throws(OpenPushHubServerError) -> OpenPushHubHealth {
        var request = try makeRequest(method: "GET", path: ["health"])
        request.setValue(nil, forHTTPHeaderField: "Authorization")
        return try await decode(OpenPushHubHealth.self, from: perform(request, isIdempotent: true))
    }

    /// Reads a push that cannot exist (the nil UUID): OpenPushHub answers 404 when it accepts the key, 401
    /// when
    /// it
    /// does not. Nothing is sent.
    public func verifyCredentials() async throws(OpenPushHubServerError) {
        do {
            _ = try await status(of: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)))
        } catch .notFound {
            return
        }
    }

    // MARK: - HTTP

    func makeRequest(
        method: String,
        path: [String],
        body: (some Encodable)? = String?.none
    ) throws(OpenPushHubServerError) -> URLRequest {
        var url = configuration.baseURL
        for component in path {
            url.appendPathComponent(component)
        }
        var request = URLRequest(url: url, timeoutInterval: configuration.requestTimeout)
        request.httpMethod = method
        request.setValue("Bearer \(configuration.serverKey)", forHTTPHeaderField: "Authorization")
        request.setValue(configuration.appID.uuidString, forHTTPHeaderField: Self.appIDHeader)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do {
                request.httpBody = try OpenPushHubWire.makeEncoder().encode(body)
            } catch {
                throw .invalidResponse("could not encode the request: \(error)")
            }
        }
        return request
    }

    private func perform(_ request: URLRequest, isIdempotent: Bool) async throws(OpenPushHubServerError)
        -> HTTPResponse {
        var attempt = 1
        while true {
            do {
                return try await performOnce(request)
            } catch {
                guard let delay = retryPolicy.delay(after: attempt, for: error, isIdempotent: isIdempotent)
                else {
                    throw error
                }

                do {
                    try await sleep(delay)
                } catch {
                    throw .transport(HTTPTransportError(URLError(.cancelled)))
                }
                attempt += 1
            }
        }
    }

    private func performOnce(_ request: URLRequest) async throws(OpenPushHubServerError) -> HTTPResponse {
        let response: HTTPResponse
        do {
            response = try await transport.send(request)
        } catch {
            throw .transport(error)
        }
        guard (200 ..< 300).contains(response.statusCode) else {
            throw OpenPushHubServerError.from(response)
        }

        return response
    }

    private func decode<T: Decodable>(
        _ type: T.Type,
        from response: HTTPResponse
    ) throws(OpenPushHubServerError) -> T {
        do {
            return try OpenPushHubWire.makeDecoder().decode(T.self, from: response.body)
        } catch {
            throw .invalidResponse("could not decode \(T.self): \(error)")
        }
    }
}

private struct SendBody: Encodable {
    var target: PushTarget
    var notification: PushMessage
}
