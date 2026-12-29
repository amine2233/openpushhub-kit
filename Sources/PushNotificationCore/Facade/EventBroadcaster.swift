import Foundation
import Synchronization

/// Fans events out to every live `AsyncStream`. Events sent while nobody listens are buffered (up to
/// `capacity`) and handed to the first subscriber, so a notification tapped at cold launch is not lost.
final class EventBroadcaster<Element: Sendable>: Sendable {
    private struct State {
        var continuations: [UUID: AsyncStream<Element>.Continuation] = [:]
        var buffer: [Element] = []
    }

    private let state = Mutex(State())
    private let capacity: Int

    init(capacity: Int = 32) {
        self.capacity = capacity
    }

    func stream() -> AsyncStream<Element> {
        let (stream, continuation) = AsyncStream<Element>
            .makeStream(bufferingPolicy: .bufferingNewest(capacity))
        let id = UUID()
        continuation.onTermination = { [weak self] _ in
            _ = self?.state.withLock { $0.continuations.removeValue(forKey: id) }
        }
        let pending = state.withLock { state in
            state.continuations[id] = continuation
            defer { state.buffer.removeAll() }
            return state.buffer
        }
        for element in pending {
            continuation.yield(element)
        }
        return stream
    }

    func send(_ element: Element) {
        let targets: [AsyncStream<Element>.Continuation] = state.withLock { state in
            if state.continuations.isEmpty {
                state.buffer.append(element)
                if state.buffer.count > capacity { state.buffer.removeFirst(state.buffer.count - capacity) }
            }
            return Array(state.continuations.values)
        }
        for continuation in targets {
            continuation.yield(element)
        }
    }

    func reset() {
        let targets = state.withLock { state in
            defer { state = State() }
            return Array(state.continuations.values)
        }
        for continuation in targets {
            continuation.finish()
        }
    }

    var subscriberCount: Int {
        state.withLock { $0.continuations.count }
    }
}
