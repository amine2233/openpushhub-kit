import Foundation

/// The status of a push on PushHub.
public enum PushStatus: String, Sendable, Hashable, Codable {
    /// Stored, waiting to be sent.
    case queued
    /// Being sent.
    case sending
    /// Every targeted device accepted it.
    case completed
    /// Some deliveries failed.
    case partiallyFailed
    /// Nothing was delivered, or a fatal error happened (missing credential, no active device…).
    case failed
    /// A status this SDK version does not know.
    case unknown

    /// Decodes unknown values as ``unknown`` instead of failing.
    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PushStatus(rawValue: raw) ?? .unknown
    }
}

/// The outcome of one delivery to one device.
public enum PushDeliveryStatus: String, Sendable, Hashable, Codable {
    /// Not attempted yet.
    case pending
    /// APNs (or FCM) accepted the notification.
    case sent
    /// The provider refused it, see ``PushTestResult/reason``.
    case failed
    /// The provider said the token is invalid (`BadDeviceToken`, `Unregistered`, …): the device became
    /// invalid.
    case invalidToken
    /// A status this SDK version does not know.
    case unknown

    /// Decodes unknown values as ``unknown`` instead of failing.
    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PushDeliveryStatus(rawValue: raw) ?? .unknown
    }
}

/// What happened to a test notification sent with `POST /v1/devices/{token}/test`.
///
/// The endpoint is synchronous: the result already holds the provider's answer, so the app can show
/// "Apple accepted it" (``isAccepted``) or the exact APNs error (``reason``, ``httpStatus``).
public struct PushTestResult: Sendable, Hashable {
    /// The PushHub push identifier (visible in the admin, Pushes).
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
    /// PushHub stored the device; the value is its current state.
    case registered(PushDevice)
    /// Nothing to send: PushHub already has exactly this state (no network call).
    case unchanged
    /// Saved locally and sent with the next registration (no APNs token yet).
    case pending
    /// Saved locally only: the app called `unregister()`. Call `resumeRegistration()` to opt back in.
    case optedOut

    /// The device PushHub returned, when a call was made.
    public var device: PushDevice? {
        if case let .registered(device) = self { return device }
        return nil
    }
}
