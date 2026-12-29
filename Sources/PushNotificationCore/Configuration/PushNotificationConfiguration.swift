import Foundation

/// Where and as which PushHub app the SDK registers devices.
///
/// The integrating app sets exactly three values:
///
/// - ``baseURL``: the base URL of PushHub's **public** API (the `/v1` listener), for example
///   `https://pushhub.example.com:8445`. A trailing `/` or `/v1` is ignored.
/// - ``appID``: the PushHub app UUID, shown in the PushHub admin.
/// - ``clientKey``: the app's **client key** (`pk_…`). It is public by design and identifies the app.
///
/// The server key (`sk_…`) sends pushes to any device of the app: it stays on the app backend and must
/// never ship in an app. The initializers reject it with
/// ``PushNotificationConfigurationError/serverKeyNotAllowed``.
///
/// Use ``init(bundle:)`` to read the values from `Info.plist` (keys ``baseURLInfoKey``, ``appIDInfoKey``,
/// ``clientKeyInfoKey``) so they can be set per build configuration through an `.xcconfig` file.
public struct PushNotificationConfiguration: Sendable, Hashable {
    /// `Info.plist` key of ``baseURL``.
    public static let baseURLInfoKey = "PushHubBaseURL"
    /// `Info.plist` key of ``appID``.
    public static let appIDInfoKey = "PushHubAppID"
    /// `Info.plist` key of ``clientKey``.
    public static let clientKeyInfoKey = "PushHubClientKey"
    /// Optional `Info.plist` key forcing ``apnsEnvironment`` (`sandbox` or `production`).
    public static let apnsEnvironmentInfoKey = "PushHubAPNsEnvironment"

    /// Base URL of PushHub's public API, without trailing `/` or `/v1`.
    public let baseURL: URL
    /// The PushHub app identifier.
    public let appID: UUID
    /// The app's client key (`pk_…`).
    public let clientKey: String
    /// Forces the APNs environment sent at registration. `nil` (default) detects it from the provisioning
    /// profile, falling back to `sandbox` in DEBUG builds and `production` otherwise.
    public var apnsEnvironment: APNsEnvironment?
    /// Timeout of every HTTP request, in seconds.
    public var requestTimeout: TimeInterval = 30

    /// Creates a validated configuration.
    ///
    /// - Parameters:
    ///   - baseURL: Base URL of PushHub's public API. `https` is required; `http` is accepted only for
    ///     `localhost` / `127.0.0.1` / `::1` in DEBUG builds.
    ///   - appID: The PushHub app UUID.
    ///   - clientKey: The client key, `pk_…`. A server key (`sk_…`) is rejected.
    ///   - apnsEnvironment: Forces the APNs environment, see ``apnsEnvironment``.
    /// - Throws: ``PushNotificationConfigurationError``.
    public init(
        baseURL: URL,
        appID: UUID,
        clientKey: String,
        apnsEnvironment: APNsEnvironment? = nil
    ) throws {
        try self.init(
            baseURL: baseURL,
            appID: appID,
            clientKey: clientKey,
            apnsEnvironment: apnsEnvironment,
            allowsInsecureLocalhost: BuildConfiguration.isDebug
        )
    }

    /// Creates a validated configuration from the app identifier as text.
    ///
    /// - Parameters:
    ///   - baseURL: Base URL of PushHub's public API.
    ///   - appID: The PushHub app UUID as text.
    ///   - clientKey: The client key, `pk_…`.
    ///   - apnsEnvironment: Forces the APNs environment, see ``apnsEnvironment``.
    /// - Throws: ``PushNotificationConfigurationError``.
    public init(
        baseURL: URL,
        appID: String,
        clientKey: String,
        apnsEnvironment: APNsEnvironment? = nil
    ) throws {
        try self.init(
            baseURL: baseURL,
            appID: Self.parseAppID(appID),
            clientKey: clientKey,
            apnsEnvironment: apnsEnvironment
        )
    }

    /// Reads the configuration from an `Info.plist` dictionary.
    ///
    /// - Parameter infoDictionary: The dictionary holding ``baseURLInfoKey``, ``appIDInfoKey`` and
    ///   ``clientKeyInfoKey`` (and optionally ``apnsEnvironmentInfoKey``).
    /// - Throws: ``PushNotificationConfigurationError``.
    public init(infoDictionary: [String: Any]) throws {
        try self.init(infoDictionary: infoDictionary, allowsInsecureLocalhost: BuildConfiguration.isDebug)
    }

    /// Reads the configuration from a bundle's `Info.plist` (the main bundle by default).
    ///
    /// - Parameter bundle: The bundle whose `Info.plist` holds the PushHub keys.
    /// - Throws: ``PushNotificationConfigurationError``.
    public init(bundle: Bundle = .main) throws {
        try self.init(infoDictionary: bundle.infoDictionary ?? [:])
    }

    init(infoDictionary: [String: Any], allowsInsecureLocalhost: Bool) throws {
        func value(_ key: String) throws -> String {
            guard let raw = infoDictionary[key] as? String else {
                throw PushNotificationConfigurationError.missingValue(key: key)
            }

            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            // An unset xcconfig variable expands to an empty string, or stays as `$(NAME)`.
            guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else {
                throw PushNotificationConfigurationError.missingValue(key: key)
            }

            return trimmed
        }
        let urlText = try value(Self.baseURLInfoKey)
        guard let url = URL(string: urlText) else {
            throw PushNotificationConfigurationError.invalidBaseURL(urlText)
        }

        var environment: APNsEnvironment?
        if let rawEnvironment = infoDictionary[Self.apnsEnvironmentInfoKey] as? String,
           !rawEnvironment.trimmingCharacters(in: .whitespaces).isEmpty,
           !rawEnvironment.hasPrefix("$(") {
            guard let parsed = APNsEnvironment(rawValue: rawEnvironment.trimmingCharacters(in: .whitespaces))
            else {
                throw PushNotificationConfigurationError.invalidAPNsEnvironment(rawEnvironment)
            }

            environment = parsed
        }
        try self.init(
            baseURL: url,
            appID: Self.parseAppID(value(Self.appIDInfoKey)),
            clientKey: value(Self.clientKeyInfoKey),
            apnsEnvironment: environment,
            allowsInsecureLocalhost: allowsInsecureLocalhost
        )
    }

    init(
        baseURL: URL,
        appID: UUID,
        clientKey: String,
        apnsEnvironment: APNsEnvironment?,
        allowsInsecureLocalhost: Bool
    ) throws {
        self.baseURL = try Self.validate(baseURL: baseURL, allowsInsecureLocalhost: allowsInsecureLocalhost)
        self.appID = appID
        self.clientKey = try Self.validate(clientKey: clientKey)
        self.apnsEnvironment = apnsEnvironment
    }

    // MARK: - Validation

    static let localHosts: Set<String> = ["localhost", "127.0.0.1", "::1", "[::1]"]

    static func parseAppID(_ text: String) throws -> UUID {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let uuid = UUID(uuidString: trimmed) else {
            throw PushNotificationConfigurationError.invalidAppID(trimmed)
        }

        return uuid
    }

    static func validate(baseURL: URL, allowsInsecureLocalhost: Bool) throws -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty,
              components.query == nil, components.fragment == nil,
              components.user == nil, components.password == nil
        else {
            throw PushNotificationConfigurationError.invalidBaseURL(baseURL.absoluteString)
        }

        switch scheme {
        case "https":
            break
        case "http" where allowsInsecureLocalhost && localHosts.contains(host.lowercased()):
            break
        case "http":
            throw PushNotificationConfigurationError.insecureBaseURL(baseURL.absoluteString)
        default:
            throw PushNotificationConfigurationError.invalidBaseURL(baseURL.absoluteString)
        }
        var path = components.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        if path.hasSuffix("/v1") { path.removeLast(3) }
        while path.hasSuffix("/") {
            path.removeLast()
        }
        components.path = path
        guard let url = components.url else {
            throw PushNotificationConfigurationError.invalidBaseURL(baseURL.absoluteString)
        }

        return url
    }

    static func validate(clientKey: String) throws -> String {
        let key = clientKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.hasPrefix("sk_") {
            throw PushNotificationConfigurationError.serverKeyNotAllowed
        }
        let body = key.dropFirst(3)
        guard key.hasPrefix("pk_"), !body.isEmpty,
              body.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
        else {
            throw PushNotificationConfigurationError.invalidClientKey
        }

        return key
    }
}

extension PushNotificationConfiguration: CustomStringConvertible {
    /// A description safe to log: the client key is masked.
    public var description: String {
        "PushNotificationConfiguration(baseURL: \(baseURL.absoluteString), appID: \(appID.uuidString), clientKey: pk_****\(clientKey.suffix(4)))"
    }
}

/// Whether this package was compiled in DEBUG (it follows the app's build configuration).
enum BuildConfiguration {
    static var isDebug: Bool {
#if DEBUG
        true
#else
        false
#endif
    }
}
