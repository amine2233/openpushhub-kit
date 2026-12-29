import Foundation

/// The sound of an alert.
public enum PushSound: Sendable, Hashable {
    /// The system sound (`"default"`), OpenPushHub's default.
    case `default`
    /// A sound file of the app bundle, for example `"chime.caf"`.
    case named(String)
    /// No sound.
    case silent

    /// The wire value: `"default"`, the file name, or `nil` (silent).
    public var name: String? {
        switch self {
        case .default: "default"
        case let .named(name): name
        case .silent: nil
        }
    }
}

/// Whether the push shows something or only wakes the app.
public enum PushType: String, Sendable, Hashable, Codable, CaseIterable {
    /// A visible notification (title and / or body).
    case alert
    /// A silent push waking the app (`content-available`), without title nor body.
    case background
}

/// The delivery priority. OpenPushHub always sends background pushes with APNs priority 5.
public enum PushPriority: String, Sendable, Hashable, Codable, CaseIterable {
    /// Delivered at once (APNs priority 10).
    case high
    /// May be delayed to save power (APNs priority 5).
    case normal
}

/// A notification sent from a backend with `POST /v1/pushes` (the `notification` member).
///
/// The members mirror ``PushNotificationPayload``, the type the app receives: `title`, `body`, `badge`,
/// `category`, `threadID`, `imageURL`, `isContentAvailable` and the custom ``data``. Put a `Codable` type
/// shared by the app and the backend in ``data`` with ``setData(_:)``; the app reads it back with
/// ``PushNotificationPayload/decode(_:)``.
///
/// ```swift
/// var message = PushMessage.alert(title: "New message", body: "Sarah: are you there?")
/// message.threadID = "conversation-42"
/// try message.setData(ChatMessagePush(conversationID: "42", messageID: "m-7"))
/// ```
public struct PushMessage: Sendable, Hashable {
    /// APNs refuses larger payloads (regular remote notifications).
    public static let maxAPNsPayloadBytes = 4_096
    /// The maximum length of ``collapseID``, in UTF-8 bytes.
    public static let maxCollapseIDBytes = 64
    /// Custom data keys OpenPushHub uses itself.
    public static let reservedDataKeys: Set<String> = ["aps", PushNotificationPayload.imageURLKey]

    /// Alert title.
    public var title: String?
    /// Alert subtitle.
    public var subtitle: String?
    /// Alert body.
    public var body: String?
    /// The app icon badge; `0` clears it, `nil` leaves it unchanged.
    public var badge: Int?
    /// The sound, the system one by default.
    public var sound: PushSound
    /// An image shown by the app's Notification Service Extension (`image-url`); sets `mutable-content`.
    public var imageURL: URL?
    /// The notification category (actions).
    public var category: String?
    /// The thread identifier (grouping).
    public var threadID: String?
    /// Alert or background push.
    public var pushType: PushType
    /// `content-available`: wakes the app in the background. Always set for a background push.
    public var isContentAvailable: Bool
    /// `mutable-content`: lets the Notification Service Extension modify the notification. Implied by an
    /// image.
    public var isMutableContent: Bool
    /// The delivery priority.
    public var priority: PushPriority
    /// How long the provider keeps trying to deliver an offline device (whole seconds); `nil` uses the
    /// provider's default.
    public var timeToLive: Duration?
    /// Notifications with the same collapse id replace each other (≤ 64 bytes).
    public var collapseID: String?
    /// The custom data, at the top level of the APNs payload (``PushNotificationPayload/data`` in the app).
    public var data: [String: PushPayloadValue]

    /// Creates a message. Prefer ``alert(title:body:subtitle:)`` and ``background(data:)``.
    public init(
        title: String? = nil,
        subtitle: String? = nil,
        body: String? = nil,
        badge: Int? = nil,
        sound: PushSound = .default,
        imageURL: URL? = nil,
        category: String? = nil,
        threadID: String? = nil,
        pushType: PushType = .alert,
        isContentAvailable: Bool = false,
        isMutableContent: Bool = false,
        priority: PushPriority = .high,
        timeToLive: Duration? = nil,
        collapseID: String? = nil,
        data: [String: PushPayloadValue] = [:]
    ) {
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.badge = badge
        self.sound = sound
        self.imageURL = imageURL
        self.category = category
        self.threadID = threadID
        self.pushType = pushType
        self.isContentAvailable = isContentAvailable
        self.isMutableContent = isMutableContent
        self.priority = priority
        self.timeToLive = timeToLive
        self.collapseID = collapseID
        self.data = data
    }

    /// A visible notification with the system sound.
    public static func alert(
        title: String? = nil,
        body: String? = nil,
        subtitle: String? = nil
    ) -> PushMessage {
        PushMessage(title: title, subtitle: subtitle, body: body)
    }

    /// A silent push waking the app (`content-available`), without title, body nor sound.
    public static func background(data: [String: PushPayloadValue] = [:]) -> PushMessage {
        PushMessage(sound: .silent, pushType: .background, isContentAvailable: true, data: data)
    }

    /// Replaces ``data`` with the JSON object of a `Codable` value shared with the app.
    ///
    /// Encoded with ``PushPayloadCoding/makeEncoder()`` (ISO-8601 dates): the app decodes the same type with
    /// ``PushNotificationPayload/decode(_:)``.
    ///
    /// - Throws: ``PushMessageValidationError/dataNotAnObject`` when the value is not a struct or a
    ///   dictionary, ``PushMessageValidationError/dataEncodingFailed(_:)``.
    public mutating func setData(_ value: some Encodable) throws(PushMessageValidationError) {
        data = try PushPayloadValue.object(encoding: value)
    }

    /// A copy whose ``data`` is the JSON object of `value`, see ``setData(_:)``.
    public func withData(_ value: some Encodable) throws(PushMessageValidationError) -> PushMessage {
        var copy = self
        try copy.setData(value)
        return copy
    }

    // MARK: - Validation

    /// Checks the message the way OpenPushHub does, before any request (OpenPushHub stays the authority).
    ///
    /// - Throws: ``PushMessageValidationError``.
    public func validate() throws(PushMessageValidationError) {
        let hasText = Self.hasText(title) || Self.hasText(body)
        switch pushType {
        case .alert:
            guard hasText else { throw .missingText }

        case .background:
            guard isContentAvailable else { throw .backgroundWithoutContentAvailable }
            guard !hasText, !Self.hasText(subtitle) else { throw .backgroundWithText }
        }
        try validateMembers()
        let size = apnsPayloadSize
        guard size <= Self.maxAPNsPayloadBytes else { throw .payloadTooLarge(bytes: size) }
    }

    private func validateMembers() throws(PushMessageValidationError) {
        if let badge, badge < 0 { throw .negativeBadge(badge) }
        if let timeToLive, timeToLive < .zero { throw .negativeTimeToLive }
        if let collapseID, collapseID.utf8.count > Self.maxCollapseIDBytes {
            throw .collapseIDTooLong(bytes: collapseID.utf8.count)
        }
        if let imageURL,
           !["http", "https"].contains(imageURL.scheme?.lowercased() ?? "") || imageURL.host == nil {
            throw .invalidImageURL(imageURL.absoluteString)
        }
        if let reserved = data.keys.sorted().first(where: Self.reservedDataKeys.contains) {
            throw .reservedDataKey(reserved)
        }
    }

    /// The size in bytes of the APNs payload OpenPushHub builds for this message (same layout: `aps`, the
    /// custom
    /// keys at the top level, `image-url`; sorted keys, `/` not escaped).
    public var apnsPayloadSize: Int {
        var root = data.filter { $0.key != "aps" }
        var aps: [String: PushPayloadValue] = [:]
        let isBackground = pushType == .background
        if !isBackground {
            var alert: [String: PushPayloadValue] = [:]
            if let title { alert["title"] = .string(title) }
            if let subtitle { alert["subtitle"] = .string(subtitle) }
            if let body { alert["body"] = .string(body) }
            if !alert.isEmpty { aps["alert"] = .object(alert) }
            if let badge { aps["badge"] = .number(Double(badge)) }
            if let sound = sound.name { aps["sound"] = .string(sound) }
            if let category { aps["category"] = .string(category) }
            if let threadID { aps["thread-id"] = .string(threadID) }
            if isMutableContent || imageURL != nil { aps["mutable-content"] = .number(1) }
        }
        if isContentAvailable || isBackground { aps["content-available"] = .number(1) }
        if let imageURL { root[PushNotificationPayload.imageURLKey] = .string(imageURL.absoluteString) }
        root["aps"] = .object(aps)
        return (try? OpenPushHubWire.makeEncoder().encode(PushPayloadValue.object(root)).count) ?? Int.max
    }

    private static func hasText(_ text: String?) -> Bool {
        guard let text else { return false }

        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - Wire format

extension PushMessage: Codable {
    private enum CodingKeys: String, CodingKey {
        case title
        case subtitle
        case body
        case badge
        case sound
        case data
        case category
        case threadId
        case imageUrl
        case contentAvailable
        case mutableContent
        case pushType
        case priority
        case ttlSeconds
        case collapseId
    }

    /// Decodes OpenPushHub's `notification` object. An absent `sound` is the default sound, `null` is silent.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let sound: PushSound = if container.contains(.sound) {
            switch try container.decodeIfPresent(String.self, forKey: .sound) {
            case nil: .silent
            case "default": .default
            case let name?: .named(name)
            }
        } else {
            .default
        }
        try self.init(
            title: container.decodeIfPresent(String.self, forKey: .title),
            subtitle: container.decodeIfPresent(String.self, forKey: .subtitle),
            body: container.decodeIfPresent(String.self, forKey: .body),
            badge: container.decodeIfPresent(Int.self, forKey: .badge),
            sound: sound,
            imageURL: container.decodeIfPresent(String.self, forKey: .imageUrl).flatMap(URL.init(string:)),
            category: container.decodeIfPresent(String.self, forKey: .category),
            threadID: container.decodeIfPresent(String.self, forKey: .threadId),
            pushType: container.decodeIfPresent(PushType.self, forKey: .pushType) ?? .alert,
            isContentAvailable: container.decodeIfPresent(Bool.self, forKey: .contentAvailable) ?? false,
            isMutableContent: container.decodeIfPresent(Bool.self, forKey: .mutableContent) ?? false,
            priority: container.decodeIfPresent(PushPriority.self, forKey: .priority) ?? .high,
            timeToLive: container.decodeIfPresent(Int.self, forKey: .ttlSeconds).map { .seconds($0) },
            collapseID: container.decodeIfPresent(String.self, forKey: .collapseId),
            data: container.decodeIfPresent([String: PushPayloadValue].self, forKey: .data) ?? [:]
        )
    }

    /// Encodes OpenPushHub's `notification` object. `sound` is always sent (`null` = silent).
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(subtitle, forKey: .subtitle)
        try container.encodeIfPresent(body, forKey: .body)
        try container.encodeIfPresent(badge, forKey: .badge)
        try container.encode(sound.name, forKey: .sound)
        if !data.isEmpty { try container.encode(data, forKey: .data) }
        try container.encodeIfPresent(category, forKey: .category)
        try container.encodeIfPresent(threadID, forKey: .threadId)
        try container.encodeIfPresent(imageURL?.absoluteString, forKey: .imageUrl)
        try container.encode(isContentAvailable, forKey: .contentAvailable)
        try container.encode(isMutableContent, forKey: .mutableContent)
        try container.encode(pushType, forKey: .pushType)
        try container.encode(priority, forKey: .priority)
        try container.encodeIfPresent(timeToLive.map { Int($0.components.seconds) }, forKey: .ttlSeconds)
        try container.encodeIfPresent(collapseID, forKey: .collapseId)
    }
}
