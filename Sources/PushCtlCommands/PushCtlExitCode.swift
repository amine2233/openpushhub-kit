import ArgumentParser
import Foundation
import PushNotificationServerKit

/// The exit codes of `pushctl`, one per failure class (sysexits values where one fits).
public enum PushCtlExitCode: Int32, Sendable, CaseIterable {
    /// Done; with `--wait` / `--watch`: the push completed.
    case success = 0
    /// Unexpected error (unreadable OpenPushHub answer…).
    case failure = 1
    /// The push finished `partiallyFailed`.
    case partiallyFailed = 2
    /// The push finished `failed`.
    case pushFailed = 3
    /// The push was cancelled.
    case cancelled = 4
    /// `--timeout` elapsed before the push finished (it goes on).
    case timedOut = 5
    /// No such push for this app.
    case notFound = 10
    /// Conflict, for example cancelling a finished push.
    case conflict = 11
    /// Bad command line (`EX_USAGE`).
    case usage = 64
    /// The notification, its data or the target was refused (`EX_DATAERR`).
    case invalidData = 65
    /// The environment file or the data file cannot be read (`EX_NOINPUT`).
    case noInput = 66
    /// OpenPushHub is unreachable or failed (`EX_UNAVAILABLE`).
    case unavailable = 69
    /// Rate limited: retry later (`EX_TEMPFAIL`).
    case rateLimited = 75
    /// The server key was refused (`EX_NOPERM`).
    case unauthorized = 77
    /// Missing or invalid configuration (`EX_CONFIG`).
    case configuration = 78

    /// The code of a finished push: ``success``, ``partiallyFailed``, ``pushFailed`` or ``cancelled``.
    static func forFinal(_ status: PushStatus) -> PushCtlExitCode {
        switch status {
        case .completed: .success
        case .partiallyFailed: .partiallyFailed
        case .failed: .pushFailed
        case .cancelled: .cancelled
        case .queued, .resolving, .sending, .retrying, .unknown: .timedOut
        }
    }

    /// The code of an error thrown by a command, `nil` for ArgumentParser's own errors.
    static func forError(_ error: any Error) -> PushCtlExitCode? {
        switch error {
        case let error as PushCtlError:
            switch error {
            case .invalidData: .invalidData
            case .unreadableFile: .noInput
            case let .pushFinished(receipt): forFinal(receipt.status)
            }
        case let error as OpenPushHubServerError:
            forServerError(error)
        case let error as OpenPushHubServerConfigurationError:
            forConfigurationError(error)
        case is PushMessageValidationError:
            .invalidData
        default:
            nil
        }
    }

    private static func forServerError(_ error: OpenPushHubServerError) -> PushCtlExitCode {
        switch error {
        case let .invalidConfiguration(error): forConfigurationError(error)
        case .invalidRequest, .validation: .invalidData
        case .unauthorized: .unauthorized
        case .notFound: .notFound
        case .conflict: .conflict
        case .rateLimited: .rateLimited
        case .server, .transport: .unavailable
        case .invalidResponse: .failure
        case .timedOut: .timedOut
        }
    }

    private static func forConfigurationError(_ error: OpenPushHubServerConfigurationError)
        -> PushCtlExitCode {
        switch error {
        case .unreadableEnvironmentFile: .noInput
        default: .configuration
        }
    }
}

/// Failures of `pushctl` itself.
enum PushCtlError: Error, LocalizedError {
    /// `--data` / `--data-file` is not a JSON object.
    case invalidData(String)
    /// A file named on the command line cannot be read.
    case unreadableFile(path: String)
    /// The push finished, but not `completed`: already reported, only the exit code is left.
    case pushFinished(PushReceipt)

    var errorDescription: String? {
        switch self {
        case let .invalidData(message): message
        case let .unreadableFile(path): "Cannot read \(path)."
        case let .pushFinished(receipt): "Push \(receipt.id.uuidString) finished \(receipt.status.rawValue)."
        }
    }
}
