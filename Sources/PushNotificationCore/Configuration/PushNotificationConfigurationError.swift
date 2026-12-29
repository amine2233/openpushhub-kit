import Foundation

/// Why a ``PushNotificationConfiguration`` was refused.
public enum PushNotificationConfigurationError: Error, Sendable, Hashable, LocalizedError {
    /// An `Info.plist` key is missing or empty (an unset xcconfig variable).
    case missingValue(key: String)
    /// The base URL is not an absolute `https` URL without query, fragment or credentials.
    case invalidBaseURL(String)
    /// The base URL uses `http` for a host other than localhost, or outside DEBUG builds.
    case insecureBaseURL(String)
    /// The app identifier is not a UUID.
    case invalidAppID(String)
    /// The client key does not look like `pk_` followed by letters and digits.
    case invalidClientKey
    /// A server key (`sk_…`) was given: it must stay on the app backend.
    case serverKeyNotAllowed
    /// The forced APNs environment is neither `sandbox` nor `production`.
    case invalidAPNsEnvironment(String)

    /// A human readable description. Never contains the key itself.
    public var errorDescription: String? {
        switch self {
        case let .missingValue(key):
            "Missing OpenPushHub configuration value \(key) (check Info.plist and the xcconfig file)."
        case let .invalidBaseURL(url):
            "Invalid OpenPushHub base URL \(url): expected an absolute https URL such as "
                + "https://openpushhub.example.com."
        case let .insecureBaseURL(url):
            "Insecure OpenPushHub base URL \(url): https is required (http only for localhost in DEBUG builds)."
        case let .invalidAppID(value):
            "Invalid OpenPushHub app id \(value): expected a UUID."
        case .invalidClientKey:
            "Invalid OpenPushHub client key: expected the app's public client key (pk_…)."
        case .serverKeyNotAllowed:
            "An OpenPushHub server key (sk_…) was given: the server key must never ship in an app. Use the client key (pk_…) and keep the server key on your backend."
        case let .invalidAPNsEnvironment(value):
            "Invalid APNs environment \(value): expected sandbox or production."
        }
    }
}
