import ArgumentParser
import Foundation
import PushNotificationServerKit

/// Where a configuration value came from.
enum ValueSource: Equatable, CustomStringConvertible {
    /// A command-line flag, for example `--base-url`.
    case flag(String)
    /// An environment variable.
    case environment(String)
    /// An environment file (`--env-file` or `OPENPUSHHUB_ENV_FILE`).
    case file(String)
    /// `--server-key-stdin`.
    case standardInput

    var description: String {
        switch self {
        case let .flag(name): "flag \(name)"
        case let .environment(name): "environment \(name)\(Self.deprecationNote(name))"
        case let .file(path): "file \(path)"
        case .standardInput: "standard input"
        }
    }

    private static func deprecationNote(_ name: String) -> String {
        name.hasPrefix("PUSHHUB_") ? " (deprecated, use OPEN\(name))" : ""
    }
}

/// The configuration and where each value came from.
struct ResolvedConfiguration {
    var configuration: OpenPushHubServerConfiguration
    var baseURLSource: ValueSource
    var appIDSource: ValueSource
    var serverKeySource: ValueSource
}

/// The options shared by every command that talks to OpenPushHub.
///
/// Precedence: flags, then the environment, then the environment file. The server key is never a flag
/// value (it would land in the shell history): environment, environment file or `--server-key-stdin`.
struct ConnectionOptions: ParsableArguments {
    /// Environment variable naming a default environment file.
    static let envFileVariable = "OPENPUSHHUB_ENV_FILE"

    @Option(
        name: .customLong("base-url"),
        help: "OpenPushHub public API base URL. Default: $OPENPUSHHUB_BASE_URL."
    )
    var baseURL: String?

    @Option(name: .customLong("app-id"), help: "OpenPushHub app UUID. Default: $OPENPUSHHUB_APP_ID.")
    var appID: String?

    @Option(
        name: .customLong("env-file"),
        help: ArgumentHelp(
            "File defining OPENPUSHHUB_BASE_URL, OPENPUSHHUB_APP_ID and OPENPUSHHUB_SERVER_KEY (lowest precedence).",
            discussion: "Default: $OPENPUSHHUB_ENV_FILE. The deprecated PUSHHUB_* names are still read as a fallback.",
            valueName: "path"
        )
    )
    var envFile: String?

    @Flag(
        name: .customLong("server-key-stdin"),
        help: "Read the server key from the first line of standard input (wins over the environment)."
    )
    var serverKeyFromStandardInput = false

    /// Resolves the configuration.
    ///
    /// - Throws: ``OpenPushHubServerConfigurationError``.
    func resolve(in context: PushCtlContext) throws -> ResolvedConfiguration {
        let environment = context.environment
        let filePath = envFile ?? nonEmpty(environment[Self.envFileVariable])
            ?? nonEmpty(environment[OpenPushHubServerConfiguration.legacyVariable(for: Self.envFileVariable)])
        let fileValues = try filePath.map { path throws(OpenPushHubServerConfigurationError) in
            try OpenPushHubEnvironmentFile.load(path: path)
        } ?? [:]

        let file = filePath.map { (path: $0, values: fileValues) }
        let (baseURL, baseURLSource) = try Self.lookup(
            flag: nonEmpty(baseURL).map { ($0, "--base-url") },
            variable: OpenPushHubServerConfiguration.baseURLVariable,
            environment: environment,
            file: file
        )
        let (appID, appIDSource) = try Self.lookup(
            flag: nonEmpty(appID).map { ($0, "--app-id") },
            variable: OpenPushHubServerConfiguration.appIDVariable,
            environment: environment,
            file: file
        )
        let serverKey: String
        let serverKeySource: ValueSource
        if serverKeyFromStandardInput {
            guard let line = nonEmpty(context.readStandardInputLine()) else {
                throw OpenPushHubServerConfigurationError.missingValue(name: "server key on standard input")
            }

            (serverKey, serverKeySource) = (line, .standardInput)
        } else {
            (serverKey, serverKeySource) = try Self.lookup(
                flag: nil,
                variable: OpenPushHubServerConfiguration.serverKeyVariable,
                environment: environment,
                file: file
            )
        }
        return try ResolvedConfiguration(
            configuration: OpenPushHubServerConfiguration(
                baseURL: baseURL,
                appID: appID,
                serverKey: serverKey
            ),
            baseURLSource: baseURLSource,
            appIDSource: appIDSource,
            serverKeySource: serverKeySource
        )
    }

    /// A flag, then the environment, then the file; in each source the deprecated `PUSHHUB_…` name is read
    /// after the new one.
    private static func lookup(
        flag: (value: String, name: String)?,
        variable: String,
        environment: [String: String],
        file: (path: String, values: [String: String])?
    ) throws(OpenPushHubServerConfigurationError) -> (String, ValueSource) {
        if let flag { return (flag.value, .flag(flag.name)) }
        let names = [variable, OpenPushHubServerConfiguration.legacyVariable(for: variable)]
        for name in names {
            if let value = trimmed(environment[name]) { return (value, .environment(name)) }
        }
        if let file {
            for name in names {
                if let value = trimmed(file.values[name]) { return (value, .file(file.path)) }
            }
        }
        throw .missingValue(name: variable)
    }

    private static func trimmed(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }

        return trimmed
    }

    private func nonEmpty(_ value: String?) -> String? {
        Self.trimmed(value)
    }
}

/// `--json`.
struct OutputOptions: ParsableArguments {
    @Flag(name: .long, help: "Print JSON (the OpenPushHub Push object) instead of text, for scripts.")
    var json = false
}
