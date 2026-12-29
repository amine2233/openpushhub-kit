import Foundation

/// The APNs environment a device token belongs to.
public enum APNsEnvironment: String, Sendable, Hashable, Codable, CaseIterable {
    /// Development builds (Xcode, development provisioning profile).
    case sandbox
    /// TestFlight, App Store, ad hoc and enterprise builds.
    case production
}

/// The platform of a device, as OpenPushHub knows it. Apple devices (iOS and macOS) are `ios`: they all go
/// through APNs.
public enum DevicePlatform: String, Sendable, Hashable, Codable {
    /// Any Apple device, delivered through APNs.
    case ios
    /// An Android device, delivered through Firebase Cloud Messaging.
    case android
}

/// The body of `POST /v1/devices`: what OpenPushHub stores about this installation.
///
/// Field names match the OpenPushHub API. `nil` members are omitted, and OpenPushHub clears the stored value
/// (registration is a full upsert).
public struct DeviceRegistration: Sendable, Hashable, Codable {
    /// The APNs device token, lowercase hexadecimal.
    public var token: String
    /// Always ``DevicePlatform/ios`` from this SDK.
    public var platform: DevicePlatform
    /// Where APNs must deliver to this token.
    public var apnsEnvironment: APNsEnvironment?
    /// The external user id chosen by the app (≤ 256 characters), `nil` for an anonymous device.
    public var userId: String?
    /// BCP 47 locale, for example `fr-FR`.
    public var locale: String?
    /// The app version, for example `1.4.0 (52)`.
    public var appVersion: String?
    /// The operating system and its version, for example `iOS 18.2`.
    public var osVersion: String?
    /// The hardware model identifier, for example `iPhone17,1`.
    public var deviceModel: String?

    /// Creates a registration body.
    public init(
        token: String,
        platform: DevicePlatform = .ios,
        apnsEnvironment: APNsEnvironment?,
        userId: String? = nil,
        locale: String? = nil,
        appVersion: String? = nil,
        osVersion: String? = nil,
        deviceModel: String? = nil
    ) {
        self.token = token
        self.platform = platform
        self.apnsEnvironment = apnsEnvironment
        self.userId = userId
        self.locale = locale
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.deviceModel = deviceModel
    }
}

/// One member of a partial update: absent (keep the stored value), explicit `null` (clear it) or a new value.
public enum FieldUpdate<Value: Sendable & Hashable>: Sendable, Hashable {
    /// The member is omitted: OpenPushHub keeps the stored value.
    case unchanged
    /// The member is sent as `null`: OpenPushHub clears the stored value.
    case clear
    /// The member is sent with this value.
    case set(Value)
}

/// The body of `PATCH /v1/devices/{token}`: attaches (`userId: "u-1"`) or detaches (`userId: null`) the
/// user and refreshes the device metadata. Absent members are left unchanged.
public struct DeviceUpdate: Sendable, Hashable, Encodable {
    /// The user to attach (``FieldUpdate/set(_:)``) or detach (``FieldUpdate/clear``).
    public var userId: FieldUpdate<String>
    /// BCP 47 locale.
    public var locale: FieldUpdate<String>
    /// The app version.
    public var appVersion: FieldUpdate<String>
    /// The operating system and its version.
    public var osVersion: FieldUpdate<String>
    /// The hardware model identifier.
    public var deviceModel: FieldUpdate<String>

    /// Creates a partial update; every member defaults to ``FieldUpdate/unchanged``.
    public init(
        userId: FieldUpdate<String> = .unchanged,
        locale: FieldUpdate<String> = .unchanged,
        appVersion: FieldUpdate<String> = .unchanged,
        osVersion: FieldUpdate<String> = .unchanged,
        deviceModel: FieldUpdate<String> = .unchanged
    ) {
        self.userId = userId
        self.locale = locale
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.deviceModel = deviceModel
    }

    private enum CodingKeys: String, CodingKey {
        case userId
        case locale
        case appVersion
        case osVersion
        case deviceModel
    }

    /// Encodes `unchanged` members as absent and `clear` members as an explicit `null`.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        func encode(_ update: FieldUpdate<String>, _ key: CodingKeys) throws {
            switch update {
            case .unchanged: break
            case .clear: try container.encodeNil(forKey: key)
            case let .set(value): try container.encode(value, forKey: key)
            }
        }
        try encode(userId, .userId)
        try encode(locale, .locale)
        try encode(appVersion, .appVersion)
        try encode(osVersion, .osVersion)
        try encode(deviceModel, .deviceModel)
    }
}

/// The lifecycle status of a device on OpenPushHub.
public enum PushDeviceStatus: String, Sendable, Hashable, Codable {
    /// Receives pushes.
    case active
    /// APNs / FCM said the token is invalid.
    case invalid
    /// The app unregistered it.
    case unregistered
    /// A status this SDK version does not know.
    case unknown

    /// Decodes unknown values as ``unknown`` instead of failing.
    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PushDeviceStatus(rawValue: raw) ?? .unknown
    }
}

/// A device as stored by OpenPushHub (the `Device` of the API).
public struct PushDevice: Sendable, Hashable, Codable, Identifiable {
    /// OpenPushHub device identifier.
    public var id: UUID
    /// OpenPushHub app identifier.
    public var appId: UUID
    /// Device platform.
    public var platform: DevicePlatform
    /// The push token.
    public var token: String
    /// APNs environment of the token.
    public var apnsEnvironment: APNsEnvironment?
    /// The attached user, `nil` when anonymous.
    public var userId: String?
    /// Locale.
    public var locale: String?
    /// App version.
    public var appVersion: String?
    /// OS version.
    public var osVersion: String?
    /// Hardware model.
    public var deviceModel: String?
    /// Lifecycle status.
    public var status: PushDeviceStatus
    /// Why the token is invalid, when it is.
    public var invalidReason: String?
    /// First registration.
    public var createdAt: Date?
    /// Last change.
    public var updatedAt: Date?
    /// Last registration or update.
    public var lastSeenAt: Date?

    /// Creates a device value (mostly for tests and previews).
    public init(
        id: UUID,
        appId: UUID,
        platform: DevicePlatform = .ios,
        token: String,
        apnsEnvironment: APNsEnvironment? = nil,
        userId: String? = nil,
        locale: String? = nil,
        appVersion: String? = nil,
        osVersion: String? = nil,
        deviceModel: String? = nil,
        status: PushDeviceStatus = .active,
        invalidReason: String? = nil,
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        lastSeenAt: Date? = nil
    ) {
        self.id = id
        self.appId = appId
        self.platform = platform
        self.token = token
        self.apnsEnvironment = apnsEnvironment
        self.userId = userId
        self.locale = locale
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.deviceModel = deviceModel
        self.status = status
        self.invalidReason = invalidReason
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastSeenAt = lastSeenAt
    }
}
