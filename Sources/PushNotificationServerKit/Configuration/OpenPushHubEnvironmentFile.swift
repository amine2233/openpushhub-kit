import Foundation

/// Reads a dotenv-style file such as `sample-app.env`:
///
/// ```text
/// # OpenPushHub app "sample-app"
/// OPENPUSHHUB_BASE_URL=https://openpushhub.example.com:8445
/// OPENPUSHHUB_APP_ID=838AFBB7-0045-4D85-9BBA-5FF938009546
/// export OPENPUSHHUB_SERVER_KEY="sk_..."
/// ```
///
/// Blank lines and `#` comments are skipped, `export ` is optional, values may be quoted with `'` or `"`.
/// Nothing is expanded. The same file can be sourced by a shell (`set -a; . file.env`).
public enum OpenPushHubEnvironmentFile {
    /// Parses the contents of an environment file.
    ///
    /// - Parameters:
    ///   - contents: The file contents.
    ///   - path: The file path, for error messages.
    /// - Throws: ``OpenPushHubServerConfigurationError/malformedEnvironmentFile(path:line:)``.
    public static func parse(
        _ contents: String,
        path: String = "<environment>"
    ) throws(OpenPushHubServerConfigurationError) -> [String: String] {
        var values: [String: String] = [:]
        for (index, rawLine) in contents.split(separator: "\n", omittingEmptySubsequences: false)
            .enumerated() {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }

            if line.hasPrefix("export ") {
                line = String(line.dropFirst("export ".count)).trimmingCharacters(in: .whitespaces)
            }
            guard let equals = line.firstIndex(of: "=") else {
                throw .malformedEnvironmentFile(path: path, line: index + 1)
            }

            let name = line[..<equals].trimmingCharacters(in: .whitespaces)
            guard isValidName(name) else {
                throw .malformedEnvironmentFile(path: path, line: index + 1)
            }

            var value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, first == "\"" || first == "'", value.last == first {
                value = String(value.dropFirst().dropLast())
            }
            values[name] = value
        }
        return values
    }

    /// Reads and parses an environment file. A leading `~/` is expanded to the home directory.
    ///
    /// - Parameter path: The file path.
    /// - Throws: ``OpenPushHubServerConfigurationError/unreadableEnvironmentFile(path:reason:)``,
    ///   ``OpenPushHubServerConfigurationError/malformedEnvironmentFile(path:line:)``.
    public static func load(path: String) throws(OpenPushHubServerConfigurationError) -> [String: String] {
        let expanded = expandingTilde(path)
        let contents: String
        do {
            contents = try String(contentsOfFile: expanded, encoding: .utf8)
        } catch {
            let reason = FileManager.default.fileExists(atPath: expanded) ? "permission denied or not UTF-8" :
                "no such file"
            throw .unreadableEnvironmentFile(path: path, reason: reason)
        }
        return try parse(contents, path: path)
    }

    /// `path` with a leading `~/` replaced by the home directory.
    public static func expandingTilde(_ path: String) -> String {
        guard path == "~" || path.hasPrefix("~/") else { return path }

        return NSHomeDirectory() + path.dropFirst()
    }

    private static func isValidName(_ name: String) -> Bool {
        guard let first = name.first, first == "_" || (first.isASCII && first.isLetter) else { return false }

        return name.allSatisfy { $0 == "_" || ($0.isASCII && ($0.isLetter || $0.isNumber)) }
    }
}
