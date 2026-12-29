import Foundation

/// A JSON value of a notification's custom data.
public enum PushPayloadValue: Sendable, Hashable, Codable {
    /// A string.
    case string(String)
    /// A number.
    case number(Double)
    /// A boolean.
    case bool(Bool)
    /// An array.
    case array([PushPayloadValue])
    /// An object.
    case object([String: PushPayloadValue])
    /// `null`.
    case null

    /// The string, when the value is one.
    public var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    /// The number, when the value is one.
    public var numberValue: Double? {
        if case let .number(value) = self { return value }
        return nil
    }

    /// The boolean, when the value is one.
    public var boolValue: Bool? {
        if case let .bool(value) = self { return value }
        return nil
    }

    /// Converts a property-list / `JSONSerialization` value (`userInfo` content).
    ///
    /// - Parameter any: A `String`, number, `Bool`, array, dictionary or `NSNull`.
    public init(any: Any) {
#if !canImport(Darwin)
        // No toll-free bridging off Apple platforms: a Swift `Bool` stays a `Bool`.
        if let value = any as? Bool, type(of: any) == Bool.self {
            self = .bool(value)
            return
        }
#endif
        switch any {
        case let value as String:
            self = .string(value)
        case let value as NSNumber:
            self = Self.isBoolean(value) ? .bool(value.boolValue) : .number(value.doubleValue)
        case let value as Bool:
            self = .bool(value)
        case let value as Int:
            self = .number(Double(value))
        case let value as Double:
            self = .number(value)
        case let value as [Any]:
            self = .array(value.map(PushPayloadValue.init(any:)))
        case let value as [String: Any]:
            self = .object(value.mapValues(PushPayloadValue.init(any:)))
        case let value as [AnyHashable: Any]:
            var object: [String: PushPayloadValue] = [:]
            for (key, element) in value {
                object[String(describing: key)] = PushPayloadValue(any: element)
            }
            self = .object(object)
        default:
            self = .null
        }
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
#if canImport(Darwin)
        return CFGetTypeID(number) == CFBooleanGetTypeID()
#else
        // swift-corelibs-foundation stores booleans as `char` numbers.
        return String(cString: number.objCType) == "c"
#endif
    }

    /// Decodes any JSON value.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([PushPayloadValue].self) {
            self = .array(value)
        } else {
            self = try .object(container.decode([String: PushPayloadValue].self))
        }
    }

    /// Encodes the JSON value.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .bool(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

/// A remote notification as OpenPushHub sends it, decoded from the APNs `userInfo`.
///
/// OpenPushHub puts the `aps` dictionary, the image URL under ``imageURLKey`` and every key of the push's
/// `data` object at the top level of the payload. ``data`` holds those custom keys.
public struct PushNotificationPayload: Sendable, Hashable {
    /// The top-level key OpenPushHub uses for the notification image.
    public static let imageURLKey = "image-url"

    /// Alert title.
    public var title: String?
    /// Alert subtitle.
    public var subtitle: String?
    /// Alert body.
    public var body: String?
    /// Badge number.
    public var badge: Int?
    /// Sound name.
    public var sound: String?
    /// Notification category (actions).
    public var category: String?
    /// Thread identifier (grouping).
    public var threadID: String?
    /// The image URL (`image-url`).
    public var imageURL: URL?
    /// `content-available` was set (background push).
    public var isContentAvailable: Bool
    /// The custom keys: every top-level key except `aps` and `image-url`.
    public var data: [String: PushPayloadValue]
    /// The action the user chose (`com.apple.UNNotificationDefaultActionIdentifier` for a plain tap),
    /// `nil` for a notification received in the foreground.
    public var actionIdentifier: String?
    /// The notification request identifier.
    public var notificationID: String?

    /// Creates a payload.
    public init(
        title: String? = nil,
        subtitle: String? = nil,
        body: String? = nil,
        badge: Int? = nil,
        sound: String? = nil,
        category: String? = nil,
        threadID: String? = nil,
        imageURL: URL? = nil,
        isContentAvailable: Bool = false,
        data: [String: PushPayloadValue] = [:],
        actionIdentifier: String? = nil,
        notificationID: String? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.badge = badge
        self.sound = sound
        self.category = category
        self.threadID = threadID
        self.imageURL = imageURL
        self.isContentAvailable = isContentAvailable
        self.data = data
        self.actionIdentifier = actionIdentifier
        self.notificationID = notificationID
    }

    /// Decodes a notification's `userInfo`.
    ///
    /// - Parameters:
    ///   - userInfo: The APNs payload (`UNNotificationContent.userInfo`).
    ///   - actionIdentifier: The chosen action, for a tap.
    ///   - notificationID: The notification request identifier.
    public init(
        userInfo: [AnyHashable: Any],
        actionIdentifier: String? = nil,
        notificationID: String? = nil
    ) {
        var data: [String: PushPayloadValue] = [:]
        var aps: [String: Any] = [:]
        var imageURL: URL?
        for (rawKey, value) in userInfo {
            let key = String(describing: rawKey)
            switch key {
            case "aps":
                if let dictionary = value as? [String: Any] {
                    aps = dictionary
                } else if let dictionary = value as? [AnyHashable: Any] {
                    for (apsKey, apsValue) in dictionary {
                        aps[String(describing: apsKey)] = apsValue
                    }
                }
            case Self.imageURLKey:
                if let text = value as? String { imageURL = URL(string: text) }
            default:
                data[key] = PushPayloadValue(any: value)
            }
        }
        var title: String?
        var subtitle: String?
        var body: String?
        if let alert = aps["alert"] as? String {
            body = alert
        } else if let alert = aps["alert"] as? [String: Any] {
            title = alert["title"] as? String
            subtitle = alert["subtitle"] as? String
            body = alert["body"] as? String
        }
        var badge: Int?
        if let number = aps["badge"] as? NSNumber { badge = number.intValue }
        var contentAvailable = false
        if let number = aps["content-available"] as? NSNumber { contentAvailable = number.intValue == 1 }
        self.init(
            title: title,
            subtitle: subtitle,
            body: body,
            badge: badge,
            sound: aps["sound"] as? String,
            category: aps["category"] as? String,
            threadID: aps["thread-id"] as? String,
            imageURL: imageURL,
            isContentAvailable: contentAvailable,
            data: data,
            actionIdentifier: actionIdentifier,
            notificationID: notificationID
        )
    }
}
