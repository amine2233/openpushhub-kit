import Foundation

/// What the SDK remembers between launches.
///
/// It survives relaunches so that the SDK skips redundant registrations, re-applies the logged-in user
/// when APNs hands out a new token, and keeps an opt-out (``isOptedOut``).
public struct PushRegistrationState: Sendable, Hashable, Codable {
    /// The latest APNs token the app received (hex), registered or not.
    public var deviceToken: String?
    /// The current user (set by `identify(userId:)`, cleared by `logout()`), applied to every registration.
    public var userId: String?
    /// The last registration OpenPushHub accepted.
    public var registration: DeviceRegistration?
    /// When OpenPushHub accepted ``registration``.
    public var registeredAt: Date?
    /// Which OpenPushHub app ``registration`` belongs to (`<base URL>|<app id>`): a different configuration
    /// invalidates it.
    public var scope: String?
    /// The app called `unregister()`: tokens are remembered but not sent until `resumeRegistration()`.
    public var isOptedOut: Bool

    /// Creates a state; the default is empty.
    public init(
        deviceToken: String? = nil,
        userId: String? = nil,
        registration: DeviceRegistration? = nil,
        registeredAt: Date? = nil,
        scope: String? = nil,
        isOptedOut: Bool = false
    ) {
        self.deviceToken = deviceToken
        self.userId = userId
        self.registration = registration
        self.registeredAt = registeredAt
        self.scope = scope
        self.isOptedOut = isOptedOut
    }
}

/// Persists ``PushRegistrationState``. ``UserDefaultsPushTokenStore`` is the default.
public protocol PushTokenStore: Sendable {
    /// The stored state, empty when nothing was saved.
    func loadState() -> PushRegistrationState
    /// Replaces the stored state.
    func saveState(_ state: PushRegistrationState)
}

/// ``PushTokenStore`` in `UserDefaults` (JSON under one key).
public final class UserDefaultsPushTokenStore: PushTokenStore, @unchecked Sendable {
    /// The default key.
    public static let defaultKey = "fr.intech-consulting.push-notification-kit.state"

    // UserDefaults is thread-safe; `@unchecked` because it is not marked Sendable on every platform.
    private let defaults: UserDefaults
    private let key: String

    /// Creates a store.
    ///
    /// - Parameters:
    ///   - defaults: Where to store, `.standard` by default (pass an App Group suite to share with
    /// extensions).
    ///   - key: The key, ``defaultKey`` by default.
    public init(defaults: UserDefaults = .standard, key: String = UserDefaultsPushTokenStore.defaultKey) {
        self.defaults = defaults
        self.key = key
    }

    public func loadState() -> PushRegistrationState {
        guard let data = defaults.data(forKey: key),
              let state = try? JSONDecoder().decode(PushRegistrationState.self, from: data)
        else { return PushRegistrationState() }

        return state
    }

    public func saveState(_ state: PushRegistrationState) {
        guard let data = try? JSONEncoder().encode(state) else { return }

        defaults.set(data, forKey: key)
    }
}

extension Data {
    /// The APNs device token as OpenPushHub expects it: lowercase hexadecimal, two characters per byte.
    public var pushTokenHex: String {
        let digits: [Character] = Array("0123456789abcdef")
        var text = ""
        text.reserveCapacity(count * 2)
        for byte in self {
            text.append(digits[Int(byte >> 4)])
            text.append(digits[Int(byte & 0x0F)])
        }
        return text
    }
}
