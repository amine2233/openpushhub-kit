import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The OpenPushHub public device API (`/v1/devices`). Only client-key endpoints: the server key never reaches
/// the app.
///
/// ``OpenPushHubHTTPClient`` is the URLSession implementation; inject a fake in tests.
public protocol OpenPushHubAPIClient: Sendable {
    /// `POST /v1/devices`: registers (upserts) the device.
    func registerDevice(_ registration: DeviceRegistration) async throws(PushNotificationError) -> PushDevice

    /// `PATCH /v1/devices/{token}`: attaches / detaches the user, refreshes metadata.
    /// Throws an ``OpenPushHubErrorCode/notFound`` server error when the token was never registered for the
    /// app.
    func updateDevice(token: String, _ update: DeviceUpdate) async throws(PushNotificationError) -> PushDevice

    /// `DELETE /v1/devices/{token}`: the device stops receiving pushes.
    func unregisterDevice(token: String) async throws(PushNotificationError)

    /// `POST /v1/devices/{token}/test`: sends a test notification (visible or silent) and waits for the
    /// provider's answer.
    func sendTestNotification(
        token: String,
        _ request: PushTestRequest
    ) async throws(PushNotificationError) -> PushTestResult
}

extension OpenPushHubAPIClient {
    /// Sends a visible test notification.
    public func sendTestNotification(
        token: String,
        title: String?,
        body: String?
    ) async throws(PushNotificationError) -> PushTestResult {
        try await sendTestNotification(token: token, PushTestRequest(title: title, body: body))
    }
}
