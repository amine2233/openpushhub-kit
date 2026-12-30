import AppPushes
import Foundation
import PushNotificationShared
import Testing

/// The backend encodes `ImageReadyPush` into the push's data; OpenPushHub puts those members at the top level
/// of the APNs payload; the app decodes them back. These tests run that whole path with the kit's own types.
@Suite("ImageReadyPush")
struct ImageReadyPushTests {
    static let push = ImageReadyPush(
        imageID: "img-42",
        imageURL: URL(string: "https://cdn.example.com/images/img-42.jpg")!,
        readyAt: Date(timeIntervalSince1970: 1_798_531_200)
    )

    /// The `userInfo` iOS hands to the app for `message`, laid out the way OpenPushHub builds the APNs payload.
    static func userInfo(for message: PushMessage) throws -> [AnyHashable: Any] {
        let json = try PushPayloadCoding.makeEncoder().encode(PushPayloadValue.object(message.data))
        var userInfo = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        var aps: [String: Any] = [:]
        if message.pushType == .background {
            aps["content-available"] = 1
        } else {
            aps["alert"] = ["title": message.title ?? "", "body": message.body ?? ""]
        }
        userInfo["aps"] = aps
        return userInfo
    }

    @Test("an alert's data decodes in the app as the same value")
    func alertRoundTrip() throws {
        let message = try PushMessage.alert(title: "Your image is ready", body: "sunset.jpg").withData(Self.push)

        let payload = try PushNotificationPayload(userInfo: Self.userInfo(for: message))

        #expect(payload.title == "Your image is ready")
        #expect(try payload.decode(ImageReadyPush.self) == Self.push)
    }

    @Test("a silent push's data decodes the same way, flagged content-available")
    func silentRoundTrip() throws {
        let message = try PushMessage.background().withData(Self.push)
        try message.validate()

        let payload = try PushNotificationPayload(userInfo: Self.userInfo(for: message))

        #expect(payload.isContentAvailable)
        #expect(payload.title == nil && payload.body == nil)
        #expect(try payload.decode(ImageReadyPush.self) == Self.push)
    }

    @Test("the members travel at the top level, the date as ISO-8601")
    func wireShape() throws {
        let message = try PushMessage.background().withData(Self.push)

        #expect(message.data == [
            "kind": .string("image-ready"),
            "imageID": .string("img-42"),
            "imageURL": .string("https://cdn.example.com/images/img-42.jpg"),
            "readyAt": .string("2026-12-29T08:00:00Z")
        ])
    }

    @Test("another kind of push does not decode as ImageReadyPush")
    func discriminator() throws {
        struct RefreshPush: Codable { var kind = "refresh" }
        let message = try PushMessage.background().withData(RefreshPush())

        let payload = try PushNotificationPayload(userInfo: Self.userInfo(for: message))

        #expect(throws: DecodingError.self) { try payload.decode(ImageReadyPush.self) }
    }
}
