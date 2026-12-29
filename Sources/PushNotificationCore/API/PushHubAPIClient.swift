import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The PushHub public device API (`/v1/devices`). Only client-key endpoints: the server key never reaches
/// the app.
///
/// ``PushHubHTTPClient`` is the URLSession implementation; inject a fake in tests.
public protocol PushHubAPIClient: Sendable {
    /// `POST /v1/devices`: registers (upserts) the device.
    func registerDevice(_ registration: DeviceRegistration) async throws(PushNotificationError) -> PushDevice

    /// `PATCH /v1/devices/{token}`: attaches / detaches the user, refreshes metadata.
    /// Throws a ``PushHubErrorCode/notFound`` server error when the token was never registered for the app.
    func updateDevice(token: String, _ update: DeviceUpdate) async throws(PushNotificationError) -> PushDevice

    /// `DELETE /v1/devices/{token}`: the device stops receiving pushes.
    func unregisterDevice(token: String) async throws(PushNotificationError)

    /// `POST /v1/devices/{token}/test`: sends a test notification and waits for the provider's answer.
    func sendTestNotification(
        token: String,
        title: String?,
        body: String?
    ) async throws(PushNotificationError) -> PushTestResult
}

/// A minimal HTTP response.
public struct HTTPResponse: Sendable, Hashable {
    /// Status code.
    public var statusCode: Int
    /// Headers, names lowercased.
    public var headers: [String: String]
    /// Body.
    public var body: Data

    /// Creates a response; header names are lowercased.
    public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode
        self.headers = Dictionary(
            headers.map { ($0.key.lowercased(), $0.value) },
            uniquingKeysWith: { _, last in last }
        )
        self.body = body
    }
}

/// Sends HTTP requests. ``URLSessionHTTPTransport`` is the default.
public protocol HTTPTransport: Sendable {
    /// Sends the request and returns the response (any status code). Throws
    /// ``PushNotificationError/network(code:message:)`` when nothing came back.
    func send(_ request: URLRequest) async throws(PushNotificationError) -> HTTPResponse
}
