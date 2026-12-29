import Foundation

/// The body of `POST /v1/devices/{token}/test`: a visible test (title, body) or a silent one
/// (``isBackground``), with optional custom data.
public struct PushTestRequest: Sendable, Hashable, Encodable {
    /// Alert title of a visible test (OpenPushHub's default when `nil`). Must be `nil` for a silent test.
    public var title: String?
    /// Alert body of a visible test (OpenPushHub's default when `nil`). Must be `nil` for a silent test.
    public var body: String?
    /// A silent background push: `content-available`, no title, body nor sound, APNs priority 5. The app
    /// receives it through `onBackgroundNotification` / `backgroundNotifications`.
    public var isBackground: Bool
    /// Custom data delivered with the push (both kinds); the APNs 4096-byte limit applies.
    public var data: [String: PushPayloadValue]

    /// Creates a test request; the defaults are OpenPushHub's visible test.
    public init(
        title: String? = nil,
        body: String? = nil,
        isBackground: Bool = false,
        data: [String: PushPayloadValue] = [:]
    ) {
        self.title = title
        self.body = body
        self.isBackground = isBackground
        self.data = data
    }

    /// A silent background test carrying `data`.
    public static func silent(data: [String: PushPayloadValue] = [:]) -> PushTestRequest {
        PushTestRequest(isBackground: true, data: data)
    }

    private enum CodingKeys: String, CodingKey {
        case title
        case body
        case background
        case data
    }

    /// Encodes OpenPushHub's body; `background` and `data` are omitted when unused (older OpenPushHub
    /// versions only
    /// read `title` and `body`).
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(body, forKey: .body)
        if isBackground { try container.encode(true, forKey: .background) }
        if !data.isEmpty { try container.encode(data, forKey: .data) }
    }
}
