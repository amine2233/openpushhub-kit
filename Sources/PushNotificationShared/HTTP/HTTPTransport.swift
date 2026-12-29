import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A minimal HTTP response.
public struct HTTPResponse: Sendable, Hashable {
    /// Status code.
    public var statusCode: Int
    /// Headers, names lowercased.
    public var headers: [String: String]
    /// Body.
    public var body: Data

    /// Creates a response; header names are lowercased.
    public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode
        self.headers = Dictionary(
            headers.map { ($0.key.lowercased(), $0.value) },
            uniquingKeysWith: { _, last in last }
        )
        self.body = body
    }
}

/// Nothing came back from the server: offline, DNS, TLS, timeout, cancellation…
public struct HTTPTransportError: Error, Sendable, Hashable, LocalizedError {
    /// The `URLError` code (or the underlying `NSError` code).
    public var code: Int
    /// A human readable message.
    public var message: String

    /// Creates an error.
    public init(code: Int, message: String) {
        self.code = code
        self.message = message
    }

    /// Creates an error from a `URLError`.
    public init(_ error: URLError) {
        self.init(code: error.code.rawValue, message: error.localizedDescription)
    }

    /// The request was cancelled (task cancellation, `URLSessionTask.cancel()`).
    public var isCancelled: Bool {
        code == URLError.cancelled.rawValue
    }

    /// The connection failed before the request was sent, so the server cannot have processed it. Only these
    /// failures make retrying a non-idempotent request safe.
    public var requestWasNotSent: Bool {
        Self.notSentCodes.contains(code)
    }

    /// A human readable description.
    public var errorDescription: String? {
        message
    }

    private static let notSentCodes: Set<Int> = [
        URLError.cannotFindHost.rawValue,
        URLError.cannotConnectToHost.rawValue,
        URLError.dnsLookupFailed.rawValue,
        URLError.notConnectedToInternet.rawValue,
        URLError.secureConnectionFailed.rawValue,
        URLError.serverCertificateUntrusted.rawValue,
        URLError.serverCertificateHasBadDate.rawValue,
        URLError.serverCertificateNotYetValid.rawValue,
        URLError.serverCertificateHasUnknownRoot.rawValue,
        URLError.clientCertificateRejected.rawValue
    ]
}

/// Sends HTTP requests. ``URLSessionHTTPTransport`` is the default; implement it to use another HTTP stack
/// (for example AsyncHTTPClient on a server).
public protocol HTTPTransport: Sendable {
    /// Sends the request and returns the response, whatever its status code.
    ///
    /// - Throws: ``HTTPTransportError`` when no response came back.
    func send(_ request: URLRequest) async throws(HTTPTransportError) -> HTTPResponse
}

/// ``HTTPTransport`` over `URLSession` (FoundationNetworking on Linux).
public final class URLSessionHTTPTransport: HTTPTransport, @unchecked Sendable {
    /// URLSession is thread-safe; `@unchecked` only because it is not marked Sendable on every platform.
    private let session: URLSession

    /// Creates a transport.
    ///
    /// - Parameter session: The session to use, an ephemeral one by default (no cookies, no cache).
    public init(session: URLSession = URLSession(configuration: .ephemeral)) {
        self.session = session
    }

    /// Sends the request with `URLSession.data(for:)`.
    public func send(_ request: URLRequest) async throws(HTTPTransportError) -> HTTPResponse {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw HTTPTransportError(error)
        } catch is CancellationError {
            throw HTTPTransportError(URLError(.cancelled))
        } catch {
            let nsError = error as NSError
            throw HTTPTransportError(code: nsError.code, message: nsError.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw HTTPTransportError(URLError(.badServerResponse))
        }

        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            headers[String(describing: key).lowercased()] = String(describing: value)
        }
        return HTTPResponse(statusCode: http.statusCode, headers: headers, body: data)
    }
}
