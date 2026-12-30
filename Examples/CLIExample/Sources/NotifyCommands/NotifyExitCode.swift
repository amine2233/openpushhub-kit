import Foundation
import NotifyCore
import PushNotificationServerKit

/// Failures of `notify` itself.
enum NotifyError: Error, LocalizedError {
    /// `--wait`: the push finished, but not `completed` (already printed).
    case pushFinished(PushStatus)

    var errorDescription: String? {
        switch self {
        case let .pushFinished(status): "The push finished \(status.rawValue)."
        }
    }
}

/// The exit codes of `notify`, one per failure class (the same values as `pushctl`, sysexits where one
/// fits), so that scripts can tell "fix the input" from "retry later".
public enum NotifyExitCode: Int32, Sendable {
    /// Done; with `--wait`, the push completed.
    case success = 0
    /// Unexpected error.
    case failure = 1
    /// `--wait`: some deliveries failed.
    case partiallyFailed = 2
    /// `--wait`: every delivery failed.
    case pushFailed = 3
    /// `--wait`: the push was cancelled.
    case cancelled = 4
    /// `--wait`: still running after `--timeout`.
    case timedOut = 5
    /// No such push.
    case notFound = 10
    /// The notification or its data was refused.
    case rejected = 65
    /// OpenPushHub unreachable, failing or rate limiting.
    case unavailable = 69
    /// The server key was refused.
    case unauthorized = 77
    /// Missing or invalid configuration, unreadable env file.
    case configuration = 78

    /// The code of an error thrown by a command, `nil` for ArgumentParser's own errors.
    init?(_ error: any Error) {
        switch error {
        case let error as NotifyError:
            switch error {
            case .pushFinished(.partiallyFailed): self = .partiallyFailed
            case .pushFinished(.cancelled): self = .cancelled
            case .pushFinished: self = .pushFailed
            }
        case let error as NotifierError:
            self = switch error {
            case .rejected: .rejected
            case .unauthorized: .unauthorized
            case .notFound: .notFound
            case .unavailable: .unavailable
            case .timedOut: .timedOut
            case .failed: .failure
            }
        case is OpenPushHubServerConfigurationError:
            self = .configuration
        default:
            return nil
        }
    }
}
