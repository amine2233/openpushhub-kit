import Foundation

/// What happened to a test notification sent with `POST /v1/devices/{token}/test`.
///
/// The endpoint is synchronous: the result already holds the provider's answer, so the app can show
/// "Apple accepted it" (``isAccepted``) or the exact APNs error (``reason``, ``httpStatus``).
public struct PushTestResult: Sendable, Hashable {
    /// The OpenPushHub push identifier (visible in the admin, Pushes).
    public var pushID: UUID
    /// The final status of the push.
    public var pushStatus: PushStatus
    /// The delivery outcome; `nil` when no delivery was attempted (see ``error``).
    public var deliveryStatus: PushDeliveryStatus?
    /// The provider's reason, for example `BadDeviceToken`, `DeviceTokenNotForTopic`, `TopicDisallowed`.
    public var reason: String?
    /// The HTTP status APNs (or FCM) answered.
    public var httpStatus: Int?
    /// The `apns-id` of the notification, when APNs accepted it.
    public var providerMessageID: String?
    /// The push-level error, for example `1 device token invalid`.
    public var error: String?

    /// Whether APNs accepted the notification. Acceptance does not guarantee display: the user may have
    /// disabled notifications, or the device may be offline.
    public var isAccepted: Bool {
        deliveryStatus == .sent
    }

    /// Creates a result (mostly for tests and previews).
    public init(
        pushID: UUID,
        pushStatus: PushStatus,
        deliveryStatus: PushDeliveryStatus?,
        reason: String? = nil,
        httpStatus: Int? = nil,
        providerMessageID: String? = nil,
        error: String? = nil
    ) {
        self.pushID = pushID
        self.pushStatus = pushStatus
        self.deliveryStatus = deliveryStatus
        self.reason = reason
        self.httpStatus = httpStatus
        self.providerMessageID = providerMessageID
        self.error = error
    }
}

/// What ``PushNotificationService`` did with a registration-related call.
public enum PushRegistrationOutcome: Sendable, Hashable {
    /// OpenPushHub stored the device; the value is its current state.
    case registered(PushDevice)
    /// Nothing to send: OpenPushHub already has exactly this state (no network call).
    case unchanged
    /// Saved locally and sent with the next registration (no APNs token yet).
    case pending
    /// Saved locally only: the app called `unregister()`. Call `resumeRegistration()` to opt back in.
    case optedOut

    /// The device OpenPushHub returned, when a call was made.
    public var device: PushDevice? {
        if case let .registered(device) = self { return device }
        return nil
    }
}
