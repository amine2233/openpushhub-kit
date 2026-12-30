import Foundation

/// The custom data of an "image ready" push, shared by the backend and the iOS app.
///
/// Keep payload types in a small Foundation-only module that both sides depend on: the backend sends it
/// as the push's `data` (`PushMessage.setData(_:)`), the app reads it back with
/// `PushNotificationPayload.decode(ImageReadyPush.self)`. Its members travel at the top level of the APNs
/// payload, so the names `aps` and `image-url` are reserved; dates travel as ISO-8601 strings (whole
/// seconds).
///
/// ```swift
/// // In the app
/// for await tap in PushNotifications.shared.notifications {
///     if let ready = try? tap.decode(ImageReadyPush.self) { router.openImage(ready.imageID) }
/// }
/// ```
public struct ImageReadyPush: Codable, Sendable, Hashable {
    /// The value of ``kind`` for this payload.
    public static let kindValue = "image-ready"

    /// A discriminator, so that the app can tell this payload from its other push types.
    public let kind: String
    /// The processed image.
    public var imageID: String
    /// Where the app downloads the full image.
    public var imageURL: URL
    /// When processing finished.
    public var readyAt: Date

    /// Creates a payload.
    public init(imageID: String, imageURL: URL, readyAt: Date) {
        self.kind = Self.kindValue
        self.imageID = imageID
        self.imageURL = imageURL
        self.readyAt = readyAt
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case imageID
        case imageURL
        case readyAt
    }

    /// Decodes the payload; fails on another ``kind`` so that the app can try its push types in turn.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(String.self, forKey: .kind)
        guard kind == Self.kindValue else {
            throw DecodingError.dataCorruptedError(
                forKey: .kind,
                in: container,
                debugDescription: "expected kind \(Self.kindValue), got \(kind)"
            )
        }

        self.kind = kind
        self.imageID = try container.decode(String.self, forKey: .imageID)
        self.imageURL = try container.decode(URL.self, forKey: .imageURL)
        self.readyAt = try container.decode(Date.self, forKey: .readyAt)
    }
}
