import Foundation

/// Who created a push.
public enum PushSource: String, Sendable, Hashable, Codable {
    /// An app backend (`POST /v1/pushes`).
    case api
    /// The OpenPushHub admin.
    case manual
    /// A device self-test (`POST /v1/devices/{token}/test`).
    case test
    /// A source this SDK version does not know.
    case unknown

    /// Decodes unknown values as ``unknown`` instead of failing.
    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PushSource(rawValue: raw) ?? .unknown
    }
}

/// Delivery counters of a push, or of one platform of it.
///
/// Once the push is final, `total = sent + failed + invalidTokens + cancelled + skipped` and `pending = 0`.
public struct PushProgress: Sendable, Hashable, Codable {
    /// Deliveries created by the fan-out (devices matched by the target, inactive ones included).
    public var total: Int
    /// Not attempted yet, being sent or scheduled for a retry.
    public var pending: Int
    /// Accepted by APNs / FCM.
    public var sent: Int
    /// Refused by the provider, or failed after the retries.
    public var failed: Int
    /// The provider said the token is invalid: the device became invalid.
    public var invalidTokens: Int
    /// Cancelled before being attempted.
    public var cancelled: Int
    /// Not attempted: inactive device, disabled platform, missing credentials.
    public var skipped: Int

    /// Creates counters.
    public init(
        total: Int = 0,
        pending: Int = 0,
        sent: Int = 0,
        failed: Int = 0,
        invalidTokens: Int = 0,
        cancelled: Int = 0,
        skipped: Int = 0
    ) {
        self.total = total
        self.pending = pending
        self.sent = sent
        self.failed = failed
        self.invalidTokens = invalidTokens
        self.cancelled = cancelled
        self.skipped = skipped
    }

    /// Decodes the counters; absent members are `0`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func count(_ key: CodingKeys) throws -> Int {
            try container.decodeIfPresent(Int.self, forKey: key) ?? 0
        }
        try self.init(
            total: count(.total),
            pending: count(.pending),
            sent: count(.sent),
            failed: count(.failed),
            invalidTokens: count(.invalidTokens),
            cancelled: count(.cancelled),
            skipped: count(.skipped)
        )
    }
}

/// A push as OpenPushHub reports it (`POST`, `GET` and `DELETE /v1/pushes`): status and delivery counters.
///
/// `POST /v1/pushes` answers at once (HTTP 202, ``status`` ``PushStatus/queued``): workers resolve the
/// target and send in batches. Follow it with ``OpenPushHubServerAPIClient/status(of:)`` or
/// ``OpenPushHubServerAPIClient/waitUntilFinished(_:timeout:pollInterval:onProgress:)``.
public struct PushReceipt: Sendable, Hashable, Identifiable {
    /// The push identifier (admin, Pushes).
    public var id: UUID
    /// The OpenPushHub app.
    public var appID: UUID
    /// Who created it.
    public var source: PushSource
    /// The lifecycle status.
    public var status: PushStatus
    /// The target; `nil` for a target type this SDK version does not know.
    public var target: PushTarget?
    /// The notification as OpenPushHub stored it.
    public var message: PushMessage
    /// The overall counters.
    public var progress: PushProgress
    /// The counters per platform (`ios`, `android`, `web`).
    public var countsByPlatform: [String: PushProgress]
    /// The send series (`1`, then `2`… after a retry of the failed deliveries from the admin).
    public var series: Int
    /// The push-level error, for example `1 device token invalid` or `no active device`.
    public var error: String?
    /// Creation date.
    public var createdAt: Date?
    /// When the first batch started.
    public var startedAt: Date?
    /// When the push reached its final status.
    public var completedAt: Date?

    /// Whether the push reached a final status (see ``PushStatus/isFinal``).
    public var isFinished: Bool {
        status.isFinal
    }

    /// Creates a receipt (mostly for tests and fakes).
    public init(
        id: UUID,
        appID: UUID,
        source: PushSource = .api,
        status: PushStatus,
        target: PushTarget?,
        message: PushMessage,
        progress: PushProgress = PushProgress(),
        countsByPlatform: [String: PushProgress] = [:],
        series: Int = 1,
        error: String? = nil,
        createdAt: Date? = nil,
        startedAt: Date? = nil,
        completedAt: Date? = nil
    ) {
        self.id = id
        self.appID = appID
        self.source = source
        self.status = status
        self.target = target
        self.message = message
        self.progress = progress
        self.countsByPlatform = countsByPlatform
        self.series = series
        self.error = error
        self.createdAt = createdAt
        self.startedAt = startedAt
        self.completedAt = completedAt
    }
}

// MARK: - Wire format

extension PushReceipt: Codable {
    private enum CodingKeys: String, CodingKey {
        case id
        case appId
        case source
        case status
        case target
        case notification
        case targeted
        case sent
        case failed
        case invalidTokens
        case pending
        case cancelled
        case skipped
        case progress
        case countsByPlatform
        case series
        case error
        case createdAt
        case startedAt
        case completedAt
    }

    /// Decodes OpenPushHub's Push JSON. Missing counters are `0`; an unknown target type decodes as `nil`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let progress = try container.decodeIfPresent(PushProgress.self, forKey: .progress) ?? PushProgress(
            total: container.decodeIfPresent(Int.self, forKey: .targeted) ?? 0,
            pending: container.decodeIfPresent(Int.self, forKey: .pending) ?? 0,
            sent: container.decodeIfPresent(Int.self, forKey: .sent) ?? 0,
            failed: container.decodeIfPresent(Int.self, forKey: .failed) ?? 0,
            invalidTokens: container.decodeIfPresent(Int.self, forKey: .invalidTokens) ?? 0,
            cancelled: container.decodeIfPresent(Int.self, forKey: .cancelled) ?? 0,
            skipped: container.decodeIfPresent(Int.self, forKey: .skipped) ?? 0
        )
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            appID: container.decode(UUID.self, forKey: .appId),
            source: container.decodeIfPresent(PushSource.self, forKey: .source) ?? .unknown,
            status: container.decode(PushStatus.self, forKey: .status),
            target: try? container.decodeIfPresent(PushTarget.self, forKey: .target),
            message: container.decodeIfPresent(PushMessage.self, forKey: .notification) ?? PushMessage(),
            progress: progress,
            countsByPlatform: container.decodeIfPresent(
                [String: PushProgress].self,
                forKey: .countsByPlatform
            ) ?? [:],
            series: container.decodeIfPresent(Int.self, forKey: .series) ?? 1,
            error: container.decodeIfPresent(String.self, forKey: .error),
            createdAt: container.decodeIfPresent(Date.self, forKey: .createdAt),
            startedAt: container.decodeIfPresent(Date.self, forKey: .startedAt),
            completedAt: container.decodeIfPresent(Date.self, forKey: .completedAt)
        )
    }

    /// Encodes OpenPushHub's Push JSON (the shape `GET /v1/pushes/{id}` answers).
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(appID, forKey: .appId)
        try container.encode(source, forKey: .source)
        try container.encode(status, forKey: .status)
        try container.encodeIfPresent(target, forKey: .target)
        try container.encode(message, forKey: .notification)
        try container.encode(progress.total, forKey: .targeted)
        try container.encode(progress.sent, forKey: .sent)
        try container.encode(progress.failed, forKey: .failed)
        try container.encode(progress.invalidTokens, forKey: .invalidTokens)
        try container.encode(progress.pending, forKey: .pending)
        try container.encode(progress.cancelled, forKey: .cancelled)
        try container.encode(progress.skipped, forKey: .skipped)
        try container.encode(progress, forKey: .progress)
        try container.encode(countsByPlatform, forKey: .countsByPlatform)
        try container.encode(series, forKey: .series)
        try container.encode(error, forKey: .error)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(startedAt, forKey: .startedAt)
        try container.encode(completedAt, forKey: .completedAt)
    }
}

/// `GET /health`.
public struct OpenPushHubHealth: Sendable, Hashable, Codable {
    /// `ok` when OpenPushHub is up.
    public var status: String
    /// OpenPushHub's version.
    public var version: String?

    /// Whether ``status`` is `ok`.
    public var isOK: Bool {
        status == "ok"
    }

    /// Creates a health value.
    public init(status: String, version: String? = nil) {
        self.status = status
        self.version = version
    }
}
