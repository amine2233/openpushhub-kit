import Foundation

/// Why a ``PushHubServerConfiguration`` was refused. Descriptions never contain the key.
public enum PushHubServerConfigurationError: Error, Sendable, Hashable, LocalizedError {
    /// A value is missing or empty; `name` is the environment variable (for example `PUSHHUB_SERVER_KEY`).
    case missingValue(name: String)
    /// The base URL is not an absolute `https` URL without query, fragment or credentials.
    case invalidBaseURL(String)
    /// The base URL uses `http` for a host other than localhost.
    case insecureBaseURL(String)
    /// The app identifier is not a UUID.
    case invalidAppID(String)
    /// The server key does not look like `sk_` followed by letters and digits.
    case invalidServerKey
    /// A client key (`pk_…`) was given where the server key is expected.
    case clientKeyNotAllowed
    /// The environment file cannot be read.
    case unreadableEnvironmentFile(path: String, reason: String)
    /// A line of the environment file is not `NAME=value` (the line is not echoed: it may hold a key).
    case malformedEnvironmentFile(path: String, line: Int)

    /// A human readable description.
    public var errorDescription: String? {
        switch self {
        case let .missingValue(name):
            "Missing PushHub configuration value \(name)."
        case let .invalidBaseURL(url):
            "Invalid PushHub base URL \(url): expected an absolute https URL such as https://pushhub.example.com."
        case let .insecureBaseURL(url):
            "Insecure PushHub base URL \(url): https is required (http only for localhost)."
        case let .invalidAppID(value):
            "Invalid PushHub app id \(value): expected a UUID."
        case .invalidServerKey:
            "Invalid PushHub server key: expected the app's secret server key (sk_…)."
        case .clientKeyNotAllowed:
            "A PushHub client key (pk_…) was given: sending pushes needs the app's server key (sk_…), "
                + "shown once when the app is created or its server key is rotated."
        case let .unreadableEnvironmentFile(path, reason):
            "Cannot read the environment file \(path): \(reason)"
        case let .malformedEnvironmentFile(path, line):
            "Malformed environment file \(path), line \(line): expected NAME=value."
        }
    }
}
