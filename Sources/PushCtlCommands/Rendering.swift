import Foundation
import PushNotificationServerKit

/// Human and JSON output of `pushctl`.
enum Rendering {
    // MARK: JSON

    static func json(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }

        return text
    }

    // MARK: Human

    /// `Push <id> queued → users u-123` and how to follow it.
    static func accepted(_ receipt: PushReceipt) -> String {
        let target = receipt.target.map(String.init(describing:)) ?? "unknown target"
        return """
        Push \(receipt.id.uuidString) \(receipt.status.rawValue) → \(target)
          follow it: pushctl status \(receipt.id.uuidString) --watch
        """
    }

    /// The multi-line summary of a receipt.
    static func summary(_ receipt: PushReceipt) -> String {
        var lines = ["Push \(receipt.id.uuidString) \(receipt.status.rawValue)"]
        if let target = receipt.target {
            lines.append("  target        \(target)")
        }
        let progress = receipt.progress
        lines.append(
            "  deliveries    \(progress.total) targeted · \(progress.sent) sent · \(progress.failed) failed · "
                + "\(progress.invalidTokens) invalid tokens · \(progress.pending) pending · "
                + "\(progress.cancelled) cancelled · \(progress.skipped) skipped"
        )
        for platform in receipt.countsByPlatform.keys.sorted() {
            let counts = receipt.countsByPlatform[platform, default: PushProgress()]
            lines
                .append(
                    "  \(platform.padding(toLength: 13, withPad: " ", startingAt: 0)) \(platformCounts(counts))"
                )
        }
        if let error = receipt.error {
            lines.append("  error         \(error)")
        }
        return lines.joined(separator: "\n")
    }

    /// The one-line progress of a push being sent: status, then sent / failed / pending per platform.
    static func progressLine(_ receipt: PushReceipt) -> String {
        func line(_ counts: PushProgress) -> String {
            var text = "\(counts.sent) sent, \(counts.failed + counts.invalidTokens) failed, \(counts.pending) pending"
            if counts.skipped > 0 { text += ", \(counts.skipped) skipped" }
            if counts.cancelled > 0 { text += ", \(counts.cancelled) cancelled" }
            return text
        }
        guard !receipt.countsByPlatform.isEmpty else {
            return "\(receipt.status.rawValue): " + line(receipt.progress)
        }

        let platforms = receipt.countsByPlatform.keys.sorted().map { platform in
            "\(platform) " + line(receipt.countsByPlatform[platform, default: PushProgress()])
        }
        return "\(receipt.status.rawValue): " + platforms.joined(separator: " | ")
    }

    private static func platformCounts(_ counts: PushProgress) -> String {
        var parts = [
            "\(counts.sent) sent",
            "\(counts.failed) failed",
            "\(counts.invalidTokens) invalid tokens"
        ]
        if counts.pending > 0 { parts.append("\(counts.pending) pending") }
        if counts.cancelled > 0 { parts.append("\(counts.cancelled) cancelled") }
        if counts.skipped > 0 { parts.append("\(counts.skipped) skipped") }
        return parts.joined(separator: " · ")
    }
}

/// Prints the progress line on standard error: rewritten in place on a terminal, one line per change
/// otherwise.
final class ProgressPrinter: Sendable {
    private let context: PushCtlContext

    init(context: PushCtlContext) {
        self.context = context
    }

    func update(_ receipt: PushReceipt) {
        let line = Rendering.progressLine(receipt)
        if context.isInteractive {
            context.standardError.write("\r\u{1B}[2K" + line)
        } else {
            context.err(line)
        }
    }

    func finish() {
        if context.isInteractive { context.standardError.write("\n") }
    }
}

/// Waits for a push with the progress line (human mode) and returns the final receipt.
func waitForPush(
    _ pushID: UUID,
    client: any OpenPushHubServerAPIClient,
    timeout: Int,
    showsProgress: Bool,
    context: PushCtlContext
) async throws -> PushReceipt {
    let printer = showsProgress ? ProgressPrinter(context: context) : nil
    defer { printer?.finish() }
    return try await client.waitUntilFinished(
        pushID,
        timeout: .seconds(timeout),
        pollInterval: context.pollInterval,
        onProgress: { printer?.update($0) }
    )
}

/// Prints a finished receipt and throws ``PushCtlError/pushFinished(_:)`` unless it completed.
func reportFinal(_ receipt: PushReceipt, json: Bool, context: PushCtlContext) throws {
    context.out(json ? Rendering.json(receipt) : Rendering.summary(receipt))
    if receipt.status != .completed { throw PushCtlError.pushFinished(receipt) }
}
