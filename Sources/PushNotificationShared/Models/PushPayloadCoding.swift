import Foundation

/// The JSON coding of typed custom data, identical on the backend (``PushMessage/setData(_:)``) and in the
/// app (``PushNotificationPayload/decode(_:)``): ISO-8601 dates, base64 `Data`, default key names.
///
/// Define the type once, in a module both the app and the backend depend on:
///
/// ```swift
/// // Module "AppPushes", shared by the iOS app and the Swift backend
/// public struct ChatMessagePush: Codable, Sendable {
///     public var conversationID: String
///     public var messageID: String
/// }
/// ```
///
/// Numbers travel as JSON numbers through APNs (`Double` precision: integers up to 2⁵³ are exact).
public enum PushPayloadCoding {
    /// The encoder used for custom data.
    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        encoder.dataEncodingStrategy = .base64
        return encoder
    }

    /// The decoder used for custom data. Dates may carry fractional seconds.
    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = OpenPushHubWire.parseDate(text) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "invalid ISO-8601 date \(text)"
                )
            }

            return date
        }
        decoder.dataDecodingStrategy = .base64
        return decoder
    }
}

extension PushPayloadValue {
    /// The JSON value of an `Encodable` value, encoded with ``PushPayloadCoding/makeEncoder()``.
    ///
    /// - Throws: ``PushMessageValidationError/dataEncodingFailed(_:)``.
    public init(encoding value: some Encodable) throws(PushMessageValidationError) {
        do {
            let json = try PushPayloadCoding.makeEncoder().encode(value)
            self = try JSONDecoder().decode(PushPayloadValue.self, from: json)
        } catch {
            throw .dataEncodingFailed(String(describing: error))
        }
    }

    /// The members of an `Encodable` value that encodes to a JSON object (a struct or a dictionary).
    ///
    /// - Throws: ``PushMessageValidationError/dataNotAnObject``,
    ///   ``PushMessageValidationError/dataEncodingFailed(_:)``.
    public static func object(encoding value: some Encodable) throws(PushMessageValidationError)
        -> [String: PushPayloadValue] {
        guard case let .object(members) = try PushPayloadValue(encoding: value) else {
            throw .dataNotAnObject
        }

        return members
    }

    /// Decodes this JSON value as `type`, with ``PushPayloadCoding/makeDecoder()``.
    ///
    /// - Throws: `DecodingError` when the value does not match `type`.
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        let json = try PushPayloadCoding.makeEncoder().encode(self)
        return try PushPayloadCoding.makeDecoder().decode(T.self, from: json)
    }
}

extension PushNotificationPayload {
    /// Decodes the custom ``data`` as the `Codable` type the backend sent with
    /// `PushMessage.setData(_:)` (or `send(_:to:data:)` of PushNotificationServerKit).
    ///
    /// ```swift
    /// for await payload in PushNotifications.shared.notifications {
    ///     if let chat = try? payload.decode(ChatMessagePush.self) {
    ///         router.open(conversation: chat.conversationID)
    ///     }
    /// }
    /// ```
    ///
    /// - Parameter type: The type shared with the backend.
    /// - Throws: `DecodingError` when the data does not match `type` (another kind of push, an older app
    ///   version…): try the types your app knows in turn, or add a discriminator member.
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try PushPayloadValue.object(data).decode(type)
    }
}
