import ArgumentParser
import Foundation
import PushNotificationServerKit

/// Where a configuration value came from.
enum ValueSource: Equatable, CustomStringConvertible {
    /// A command-line flag, for example `--base-url`.
    case flag(String)
    /// An environment variable.
    case environment(String)
    /// An environment file (`--env-file` or `PUSHHUB_ENV_FILE`).
    case file(String)
    /// `--server-key-stdin`.
    case standardInput

    var description: String {
        switch self {
        case let .flag(name): "flag \(name)"
        case let .environment(name): "environment \(name)"
        case let .file(path): "file \(path)"
        case .standardInput: "standard input"
        }
    }
}

/// The configuration and where each value came from.
struct ResolvedConfiguration {
    var configuration: PushHubServerConfiguration
    var baseURLSource: ValueSource
    var appIDSource: ValueSource
    var serverKeySource: ValueSource
}

/// The options shared by every command that talks to PushHub.
///
/// Precedence: flags, then the environment, then the environment file. The server key is never a flag
/// value (it would land in the shell history): environment, environment file or `--server-key-stdin`.
struct ConnectionOptions: ParsableArguments {
    /// Environment variable naming a default environment file.
    static let envFileVariable = "PUSHHUB_ENV_FILE"

    @Option(name: .customLong("base-url"), help: "PushHub public API base URL. Default: $PUSHHUB_BASE_URL.")
    var baseURL: String?

    @Option(name: .customLong("app-id"), help: "PushHub app UUID. Default: $PUSHHUB_APP_ID.")
    var appID: String?

    @Option(
        name: .customLong("env-file"),
        help: ArgumentHelp(
            "File defining PUSHHUB_BASE_URL, PUSHHUB_APP_ID and PUSHHUB_SERVER_KEY (lowest precedence).",
            discussion: "Default: $PUSHHUB_ENV_FILE.",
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
    /// - Throws: ``PushHubServerConfigurationError``.
    func resolve(in context: PushCtlContext) throws -> ResolvedConfiguration {
        let environment = context.environment
        let filePath = envFile ?? nonEmpty(environment[Self.envFileVariable])
        let fileValues = try filePath.map { path throws(PushHubServerConfigurationError) in
            try PushHubEnvironmentFile.load(path: path)
        } ?? [:]

        func lookup(
            flag: String?,
            flagName: String,
            variable: String
        ) throws(PushHubServerConfigurationError) -> (String, ValueSource) {
            if let flag = nonEmpty(flag) { return (flag, .flag(flagName)) }
            if let value = nonEmpty(environment[variable]) { return (value, .environment(variable)) }
            if let filePath, let value = nonEmpty(fileValues[variable]) { return (value, .file(filePath)) }
            throw .missingValue(name: variable)
        }

        let (baseURL, baseURLSource) = try lookup(
            flag: baseURL,
            flagName: "--base-url",
            variable: PushHubServerConfiguration.baseURLVariable
        )
        let (appID, appIDSource) = try lookup(
            flag: appID,
            flagName: "--app-id",
            variable: PushHubServerConfiguration.appIDVariable
        )
        let serverKey: String
        let serverKeySource: ValueSource
        if serverKeyFromStandardInput {
            guard let line = nonEmpty(context.readStandardInputLine()) else {
                throw PushHubServerConfigurationError.missingValue(name: "server key on standard input")
            }

            (serverKey, serverKeySource) = (line, .standardInput)
        } else {
            (serverKey, serverKeySource) = try lookup(
                flag: nil,
                flagName: "",
                variable: PushHubServerConfiguration.serverKeyVariable
            )
        }
        return try ResolvedConfiguration(
            configuration: PushHubServerConfiguration(baseURL: baseURL, appID: appID, serverKey: serverKey),
            baseURLSource: baseURLSource,
            appIDSource: appIDSource,
            serverKeySource: serverKeySource
        )
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }

        return trimmed
    }
}

/// `--json`.
struct OutputOptions: ParsableArguments {
    @Flag(name: .long, help: "Print JSON (the PushHub Push object) instead of text, for scripts.")
    var json = false
}
