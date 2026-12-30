import Foundation
import PushNotificationServerKit

/// Where `notify` reads its OpenPushHub configuration.
///
/// The three kit variables, `OPENPUSHHUB_BASE_URL`, `OPENPUSHHUB_APP_ID` and `OPENPUSHHUB_SERVER_KEY`, come
/// from the process environment, then from an environment file (`--env-file`, default
/// `$OPENPUSHHUB_ENV_FILE`): the environment wins. There is deliberately no flag for the server key: a flag
/// value lands in the shell history and in `ps`.
public enum NotifyConfiguration {
    /// Environment variable naming the default environment file.
    public static let envFileVariable = "OPENPUSHHUB_ENV_FILE"

    /// Resolves the configuration.
    ///
    /// - Parameters:
    ///   - environment: The process environment.
    ///   - envFile: `--env-file`, when given.
    /// - Throws: `OpenPushHubServerConfigurationError` (its descriptions never contain the key).
    public static func resolve(
        environment: [String: String],
        envFile: String?
    ) throws(OpenPushHubServerConfigurationError) -> OpenPushHubServerConfiguration {
        let path = nonEmpty(envFile) ?? nonEmpty(environment[envFileVariable])
        var values: [String: String] = [:]
        if let path {
            values = try OpenPushHubEnvironmentFile.load(path: path)
        }
        // A variable set but empty does not hide the file's value.
        for (name, value) in environment where nonEmpty(value) != nil {
            values[name] = value
        }
        return try OpenPushHubServerConfiguration.fromEnvironment(values)
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }

        return text
    }
}
