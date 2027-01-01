import Foundation

/// Where and as which OpenPushHub app a backend sends pushes.
///
/// - ``baseURL``: OpenPushHub's **public** API (the `/v1` listener), for example
/// `https://openpushhub.example.com:8445`.
///   A trailing `/` or `/v1` is ignored.
/// - ``appID``: the OpenPushHub app UUID (admin, Apps).
/// - the **server key** (`sk_…`): secret, it sends pushes to every device of the app. Shown once when the
///   app is created or its server key is rotated. Keep it in your secret store; it is never logged:
///   ``description`` and `dump` only show ``serverKeyHint``.
///
/// ```swift
/// let configuration = try OpenPushHubServerConfiguration.fromEnvironment()   // OPENPUSHHUB_BASE_URL,
/// OPENPUSHHUB_APP_ID, OPENPUSHHUB_SERVER_KEY
/// ```
public struct OpenPushHubServerConfiguration: Sendable, Hashable {
    /// Environment variable of ``baseURL``.
    public static let baseURLVariable = "OPENPUSHHUB_BASE_URL"
    /// Environment variable of ``appID``.
    public static let appIDVariable = "OPENPUSHHUB_APP_ID"
    /// Environment variable of the server key.
    public static let serverKeyVariable = "OPENPUSHHUB_SERVER_KEY"

    /// Base URL of OpenPushHub's public API, without trailing `/` or `/v1`.
    public let baseURL: URL
    /// The OpenPushHub app identifier.
    public let appID: UUID
    /// The server key. Package-internal so that it cannot be printed by accident.
    package let serverKey: String
    /// Timeout of every HTTP request, in seconds.
    public var requestTimeout: TimeInterval = 30

    /// The masked server key, `sk_****` and its last 4 characters (the hint shown in the OpenPushHub admin).
    public var serverKeyHint: String {
        "sk_****\(serverKey.suffix(4))"
    }

    /// Creates a validated configuration.
    ///
    /// - Parameters:
    ///   - baseURL: Base URL of OpenPushHub's public API. `https` is required; `http` is accepted for
    ///     `localhost`, `127.0.0.1` and `::1`, and for a single-label service name of a private network
    ///     (`http://openpushhub:8097`, e.g. a shared Docker network) that public DNS never resolves.
    ///   - appID: The OpenPushHub app UUID.
    ///   - serverKey: The server key, `sk_…`. A client key (`pk_…`) is rejected with
    ///     ``OpenPushHubServerConfigurationError/clientKeyNotAllowed``.
    /// - Throws: ``OpenPushHubServerConfigurationError``.
    public init(baseURL: URL, appID: UUID, serverKey: String) throws(OpenPushHubServerConfigurationError) {
        switch OpenPushHubWire.normalize(
            baseURL: baseURL,
            allowsInsecureLocalhost: true,
            allowsInsecurePrivateServiceName: true
        ) {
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
    ///   - baseURL: Base URL of OpenPushHub's public API.
    ///   - appID: The OpenPushHub app UUID as text.
    ///   - serverKey: The server key, `sk_…`.
    /// - Throws: ``OpenPushHubServerConfigurationError``.
    public init(
        baseURL: String,
        appID: String,
        serverKey: String
    ) throws(OpenPushHubServerConfigurationError) {
        let urlText = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: urlText) else { throw .invalidBaseURL(urlText) }

        let appIDText = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let uuid = UUID(uuidString: appIDText) else { throw .invalidAppID(appIDText) }

        try self.init(baseURL: url, appID: uuid, serverKey: serverKey)
    }

    /// Reads ``baseURLVariable``, ``appIDVariable`` and ``serverKeyVariable`` from the environment.
    ///
    /// - Parameter environment: The variables, the process environment by default.
    /// - Throws: ``OpenPushHubServerConfigurationError``,
    /// ``OpenPushHubServerConfigurationError/missingValue(name:)``
    ///   naming the first missing variable.
    public static func fromEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws(OpenPushHubServerConfigurationError) -> OpenPushHubServerConfiguration {
        func value(_ name: String) throws(OpenPushHubServerConfigurationError) -> String {
            for candidate in [name, legacyVariable(for: name)] {
                if let raw = environment[candidate]?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !raw.isEmpty {
                    return raw
                }
            }
            throw .missingValue(name: name)
        }
        return try OpenPushHubServerConfiguration(
            baseURL: value(baseURLVariable),
            appID: value(appIDVariable),
            serverKey: value(serverKeyVariable)
        )
    }

    /// The deprecated pre-rename name of an `OPENPUSHHUB_…` variable (`OPENPUSHHUB_X` → `PUSHHUB_X`).
    ///
    /// ``fromEnvironment(_:)`` and `pushctl` still read it when the new variable is unset. Rename your
    /// variables: the fallback will be removed in a future major version.
    ///
    /// - Parameter variable: An `OPENPUSHHUB_…` variable name.
    /// - Returns: The legacy name, or `variable` unchanged when it has no `OPEN` prefix.
    public static func legacyVariable(for variable: String) -> String {
        variable.hasPrefix("OPENPUSHHUB_") ? String(variable.dropFirst(4)) : variable
    }

    /// Reads the three variables from an environment file (see ``OpenPushHubEnvironmentFile``).
    ///
    /// - Parameter path: The file, for example `~/secrets/my-app.env` (keep it `chmod 600`, out of the repo).
    /// - Throws: ``OpenPushHubServerConfigurationError``.
    public static func fromEnvironmentFile(_ path: String) throws(OpenPushHubServerConfigurationError)
        -> OpenPushHubServerConfiguration {
        try fromEnvironment(OpenPushHubEnvironmentFile.load(path: path))
    }

    static func validate(serverKey: String) throws(OpenPushHubServerConfigurationError) -> String {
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

extension OpenPushHubServerConfiguration: CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable {
    /// A description safe to log: the server key is masked.
    public var description: String {
        "OpenPushHubServerConfiguration(baseURL: \(baseURL.absoluteString), appID: \(appID.uuidString), "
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
