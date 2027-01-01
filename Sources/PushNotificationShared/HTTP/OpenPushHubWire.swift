import Foundation

/// Wire helpers shared by the device client (PushNotificationCore) and the server client
/// (PushNotificationServerKit). Package-internal: not part of the public API.
package enum OpenPushHubWire {
    /// Request bodies: sorted keys, `/` not escaped (the bytes OpenPushHub measures).
    package static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    /// Response bodies: ISO-8601 dates with or without fractional seconds.
    package static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = parseDate(text) { return date }
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "invalid ISO-8601 date \(text)"
                )
            )
        }
        return decoder
    }

    /// Parses an ISO-8601 date, with or without fractional seconds.
    package static func parseDate(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: .iso8601) { return date }
        return try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    /// The OpenPushHub error envelope of a non-2xx response, or a synthetic error when the body is not one.
    package static func apiError(from response: HTTPResponse) -> OpenPushHubAPIError {
        let retryAfter = RetryAfter.parse(response.headers["retry-after"])
        guard let envelope = try? makeDecoder().decode(ErrorEnvelope.self, from: response.body) else {
            return OpenPushHubAPIError(
                statusCode: response.statusCode,
                code: .unknown,
                reason: "HTTP \(response.statusCode)",
                retryAfter: retryAfter
            )
        }

        return OpenPushHubAPIError(
            statusCode: response.statusCode,
            code: OpenPushHubErrorCode(rawValue: envelope.code ?? OpenPushHubErrorCode.unknown.rawValue),
            reason: envelope.reason ?? "HTTP \(response.statusCode)",
            fields: envelope.fields ?? [:],
            retryAfter: retryAfter
        )
    }

    /// Hosts for which `http` is tolerated.
    package static let localHosts: Set<String> = ["localhost", "127.0.0.1", "::1", "[::1]"]

    /// Why ``normalize(baseURL:allowsInsecureLocalhost:)`` refused a URL.
    package enum BaseURLProblem: Error {
        /// Not an absolute http(s) URL without query, fragment or credentials.
        case invalid
        /// `http` for a host other than localhost (or not allowed at all).
        case insecure
    }

    /// Validates an OpenPushHub base URL and strips a trailing `/` or `/v1`.
    package static func normalize(
        baseURL: URL,
        allowsInsecureLocalhost: Bool,
        allowsInsecurePrivateServiceName: Bool = false
    ) -> Result<URL, BaseURLProblem> {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty,
              components.query == nil, components.fragment == nil,
              components.user == nil, components.password == nil
        else {
            return .failure(.invalid)
        }

        switch scheme {
        case "https":
            break
        case "http" where allowsInsecureLocalhost && localHosts.contains(host.lowercased()):
            break
        case "http" where allowsInsecurePrivateServiceName && isPrivateServiceName(host):
            break
        case "http":
            return .failure(.insecure)
        default:
            return .failure(.invalid)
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
        guard let url = components.url else { return .failure(.invalid) }

        return .success(url)
    }

    /// A single-label host (`openpushhub`): a container or service name on a private network, which public
    /// DNS never resolves. Dotted names and IP literals are not private service names.
    package static func isPrivateServiceName(_ host: String) -> Bool {
        let lowered = host.lowercased()
        return !lowered.isEmpty && !lowered.contains(".") && !lowered.contains(":")
            && lowered.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    private struct ErrorEnvelope: Decodable {
        var error: Bool?
        var reason: String?
        var code: String?
        var fields: [String: [String]]?
    }
}

/// Parses `Retry-After` (delay in seconds or HTTP date).
package enum RetryAfter {
    /// The delay, `nil` when absent or unreadable.
    package static func parse(_ value: String?, now: Date = Date()) -> Duration? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }

        if let seconds = Double(value), seconds >= 0 {
            return .milliseconds(Int64(seconds * 1_000))
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: value) else { return nil }

        let delay = max(0, date.timeIntervalSince(now))
        return .milliseconds(Int64(delay * 1_000))
    }
}
