import Foundation

/// Where and as which PushHub app a backend sends pushes.
///
/// - ``baseURL``: PushHub's **public** API (the `/v1` listener), for example
/// `https://pushhub.example.com:8445`.
///   A trailing `/` or `/v1` is ignored.
/// - ``appID``: the PushHub app UUID (admin, Apps).
/// - the **server key** (`sk_…`): secret, it sends pushes to every device of the app. Shown once when the
///   app is created or its server key is rotated. Keep it in your secret store; it is never logged:
///   ``description`` and `dump` only show ``serverKeyHint``.
///
/// ```swift
/// let configuration = try PushHubServerConfiguration.fromEnvironment()   // PUSHHUB_BASE_URL,
/// PUSHHUB_APP_ID, PUSHHUB_SERVER_KEY
/// ```
public struct PushHubServerConfiguration: Sendable, Hashable {
    /// Environment variable of ``baseURL``.
    public static let baseURLVariable = "PUSHHUB_BASE_URL"
    /// Environment variable of ``appID``.
    public static let appIDVariable = "PUSHHUB_APP_ID"
    /// Environment variable of the server key.
    public static let serverKeyVariable = "PUSHHUB_SERVER_KEY"

    /// Base URL of PushHub's public API, without trailing `/` or `/v1`.
    public let baseURL: URL
    /// The PushHub app identifier.
    public let appID: UUID
    /// The server key. Package-internal so that it cannot be printed by accident.
    package let serverKey: String
    /// Timeout of every HTTP request, in seconds.
    public var requestTimeout: TimeInterval = 30

    /// The masked server key, `sk_****` and its last 4 characters (the hint shown in the PushHub admin).
    public var serverKeyHint: String {
        "sk_****\(serverKey.suffix(4))"
    }

    /// Creates a validated configuration.
    ///
    /// - Parameters:
    ///   - baseURL: Base URL of PushHub's public API. `https` is required; `http` is accepted for
    ///     `localhost`, `127.0.0.1` and `::1` only.
    ///   - appID: The PushHub app UUID.
    ///   - serverKey: The server key, `sk_…`. A client key (`pk_…`) is rejected with
    ///     ``PushHubServerConfigurationError/clientKeyNotAllowed``.
    /// - Throws: ``PushHubServerConfigurationError``.
    public init(baseURL: URL, appID: UUID, serverKey: String) throws(PushHubServerConfigurationError) {
        switch PushHubWire.normalize(baseURL: baseURL, allowsInsecureLocalhost: true) {
        case let .success(url):
            self.baseURL = url
        case .failure(.insecure):
            throw .insecureBaseURL(baseURL.absoluteString)
        case .failure(.invalid):
            throw .invalidBaseURL(baseURL.absoluteString)
        }
        self.appID = appID
        self.serverKey = try Self.validate(serverKey: serverKey)
    }

    /// Creates a validated configuration from text values (environment, secret store…).
    ///
    /// - Parameters:
    ///   - baseURL: Base URL of PushHub's public API.
    ///   - appID: The PushHub app UUID as text.
    ///   - serverKey: The server key, `sk_…`.
    /// - Throws: ``PushHubServerConfigurationError``.
    public init(baseURL: String, appID: String, serverKey: String) throws(PushHubServerConfigurationError) {
        let urlText = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: urlText) else { throw .invalidBaseURL(urlText) }

        let appIDText = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let uuid = UUID(uuidString: appIDText) else { throw .invalidAppID(appIDText) }

        try self.init(baseURL: url, appID: uuid, serverKey: serverKey)
    }

    /// Reads ``baseURLVariable``, ``appIDVariable`` and ``serverKeyVariable`` from the environment.
    ///
    /// - Parameter environment: The variables, the process environment by default.
    /// - Throws: ``PushHubServerConfigurationError``, ``PushHubServerConfigurationError/missingValue(name:)``
    ///   naming the first missing variable.
    public static func fromEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws(PushHubServerConfigurationError) -> PushHubServerConfiguration {
        func value(_ name: String) throws(PushHubServerConfigurationError) -> String {
            guard let raw = environment[name]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else {
                throw .missingValue(name: name)
            }

            return raw
        }
        return try PushHubServerConfiguration(
            baseURL: value(baseURLVariable),
            appID: value(appIDVariable),
            serverKey: value(serverKeyVariable)
        )
    }

    /// Reads the three variables from an environment file (see ``PushHubEnvironmentFile``).
    ///
    /// - Parameter path: The file, for example `~/secrets/my-app.env` (keep it `chmod 600`, out of the repo).
    /// - Throws: ``PushHubServerConfigurationError``.
    public static func fromEnvironmentFile(_ path: String) throws(PushHubServerConfigurationError)
        -> PushHubServerConfiguration {
        try fromEnvironment(PushHubEnvironmentFile.load(path: path))
    }

    static func validate(serverKey: String) throws(PushHubServerConfigurationError) -> String {
        let key = serverKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.hasPrefix("pk_") { throw .clientKeyNotAllowed }
        let body = key.dropFirst(3)
        guard key.hasPrefix("sk_"), !body.isEmpty,
              body.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
        else {
            throw .invalidServerKey
        }

        return key
    }
}

extension PushHubServerConfiguration: CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable {
    /// A description safe to log: the server key is masked.
    public var description: String {
        "PushHubServerConfiguration(baseURL: \(baseURL.absoluteString), appID: \(appID.uuidString), "
            + "serverKey: \(serverKeyHint))"
    }

    /// Same as ``description``.
    public var debugDescription: String {
        description
    }

    /// `dump` and debuggers show the masked key only.
    public var customMirror: Mirror {
        Mirror(
            self,
            children: [
                "baseURL": baseURL,
                "appID": appID,
                "serverKey": serverKeyHint,
                "requestTimeout": requestTimeout
            ],
            displayStyle: .struct
        )
    }
}
