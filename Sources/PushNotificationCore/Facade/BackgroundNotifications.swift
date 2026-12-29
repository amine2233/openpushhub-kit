import Foundation
import Synchronization

/// What the app did with a background notification; mirrors `UIBackgroundFetchResult` without importing
/// UIKit.
public enum PushBackgroundFetchResult: Sendable, Hashable, CaseIterable {
    /// New data was fetched.
    case newData
    /// Nothing new.
    case noData
    /// The work failed (or timed out).
    case failed
}

/// The work done for a background notification, see `PushNotifications.onBackgroundNotification(_:)`.
public typealias PushBackgroundNotificationHandler = @Sendable (PushNotificationPayload) async
    -> PushBackgroundFetchResult

/// Resumes a continuation exactly once, whoever comes first (the handler or the timeout). `install` must run
/// before the competing tasks start.
final class ResumeOnce<Value: Sendable>: Sendable {
    private let continuation = Mutex<CheckedContinuation<Value, Never>?>(nil)

    func install(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation.withLock { $0 = continuation }
    }

    /// Takes the continuation: the first caller gets it, later ones `nil`. Resume it after any side effect
    /// that must happen before the waiting caller goes on.
    func claim() -> CheckedContinuation<Value, Never>? {
        continuation.withLock { continuation in
            defer { continuation = nil }
            return continuation
        }
    }

    /// Resumes with `value` unless already resumed. Returns whether this call won.
    @discardableResult
    func resume(with value: Value) -> Bool {
        guard let winner = claim() else { return false }

        winner.resume(returning: value)
        return true
    }
}
