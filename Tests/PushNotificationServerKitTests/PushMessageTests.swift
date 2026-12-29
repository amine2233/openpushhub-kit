import Foundation
import PushNotificationServerKit
import Testing

/// The type an app and its backend share (in real projects: a module both depend on).
struct ChatMessagePush: Codable, Hashable {
    var conversationID: String
    var messageID: Int
    var sentAt: Date
    var isUrgent: Bool
    var mentions: [String]
    var preview: Preview?

    struct Preview: Codable, Hashable {
        var width: Double
        var url: URL
    }
}

@Suite("PushMessage wire format")
struct PushMessageWireTests {
    func json(_ value: some Encodable) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test("an alert encodes OpenPushHub's notification member names")
    func alert() throws {
        var message = PushMessage.alert(title: "Order shipped", body: "On its way", subtitle: "#1234")
        message.badge = 1
        message.imageURL = URL(string: "https://example.com/parcel.png")
        message.category = "ORDER"
        message.threadID = "orders"
        message.timeToLive = .seconds(3_600)
        message.collapseID = "order-1234"
        message.priority = .normal
        message.data = ["orderId": .string("1234")]

        let object = try json(message)
        #expect(Set(object.keys) == [
            "title", "subtitle", "body", "badge", "sound", "data", "category", "threadId", "imageUrl",
            "contentAvailable", "mutableContent", "pushType", "priority", "ttlSeconds", "collapseId"
        ])
        #expect(object["sound"] as? String == "default")
        #expect(object["imageUrl"] as? String == "https://example.com/parcel.png")
        #expect(object["ttlSeconds"] as? Int == 3_600)
        #expect(object["pushType"] as? String == "alert")
        #expect(object["priority"] as? String == "normal")
        #expect(object["contentAvailable"] as? Bool == false)
    }

    @Test("a background push is silent with content-available")
    func background() throws {
        let object = try json(PushMessage.background(data: ["sync": .string("inbox")]))
        #expect(object["pushType"] as? String == "background")
        #expect(object["contentAvailable"] as? Bool == true)
        #expect(object["sound"] is NSNull)
        #expect(object["title"] == nil)
        #expect((object["data"] as? [String: Any])?["sync"] as? String == "inbox")
    }

    @Test("sound: absent decodes as default, null as silent, a name as named")
    func soundDecoding() throws {
        func decode(_ json: String) throws -> PushSound {
            try JSONDecoder().decode(PushMessage.self, from: Data(json.utf8)).sound
        }
        #expect(try decode(#"{"title":"a"}"#) == .default)
        #expect(try decode(#"{"title":"a","sound":null}"#) == .silent)
        #expect(try decode(#"{"title":"a","sound":"default"}"#) == .default)
        #expect(try decode(#"{"title":"a","sound":"chime.caf"}"#) == .named("chime.caf"))
    }

    @Test("encode then decode gives the same message")
    func roundTrip() throws {
        var message = PushMessage.alert(title: "Hi", body: "There")
        message.sound = .named("chime.caf")
        message.timeToLive = .seconds(60)
        message.imageURL = URL(string: "https://example.com/a.png")
        message.data = ["n": .number(2), "nested": .object(["ok": .bool(true)])]
        let decoded = try JSONDecoder().decode(PushMessage.self, from: JSONEncoder().encode(message))
        #expect(decoded == message)
    }

    @Test("targets encode OpenPushHub's wire format")
    func targets() throws {
        #expect(try json(PushTarget.all) as NSDictionary == ["type": "all"])
        #expect(try json(PushTarget.user("u-1")) as NSDictionary == ["type": "users", "userIds": ["u-1"]])
        let id = UUID()
        #expect(try json(PushTarget.devices([id])) as NSDictionary == [
            "type": "devices",
            "deviceIds": [id.uuidString]
        ])
        let decoded = try JSONDecoder().decode(
            PushTarget.self,
            from: Data(#"{"type":"users","userIds":["a","b"]}"#.utf8)
        )
        #expect(decoded == .users(["a", "b"]))
    }
}

@Suite("PushMessage validation")
struct PushMessageValidationTests {
    @Test("rules mirrored from OpenPushHub", arguments: [
        (PushMessage.alert(), PushMessageValidationError.missingText),
        (PushMessage.alert(title: "  "), .missingText),
        (PushMessage(title: "x", pushType: .background, isContentAvailable: true), .backgroundWithText),
        (PushMessage(pushType: .background), .backgroundWithoutContentAvailable),
        (PushMessage(title: "x", badge: -1), .negativeBadge(-1)),
        (PushMessage(title: "x", timeToLive: .seconds(-1)), .negativeTimeToLive),
        (
            PushMessage(title: "x", collapseID: String(repeating: "é", count: 33)),
            .collapseIDTooLong(bytes: 66)
        ),
        (
            PushMessage(title: "x", imageURL: URL(string: "file:///tmp/a.png")),
            .invalidImageURL("file:///tmp/a.png")
        ),
        (PushMessage(title: "x", data: ["aps": .string("x")]), .reservedDataKey("aps")),
        (PushMessage(title: "x", data: ["image-url": .string("x")]), .reservedDataKey("image-url"))
    ])
    func invalid(message: PushMessage, expected: PushMessageValidationError) {
        #expect(throws: expected) { try message.validate() }
    }

    @Test("valid messages pass")
    func valid() throws {
        try PushMessage.alert(body: "Only a body").validate()
        try PushMessage.background(data: ["k": .string("v")]).validate()
        try PushMessage(title: "x", badge: 0, collapseID: String(repeating: "a", count: 64)).validate()
    }

    @Test("the APNs payload size is checked against 4096 bytes")
    func payloadSize() throws {
        let small = PushMessage.alert(title: "Hi")
        // {"aps":{"alert":{"title":"Hi"},"sound":"default"}}
        #expect(small.apnsPayloadSize == #"{"aps":{"alert":{"title":"Hi"},"sound":"default"}}"#.utf8.count)

        let big = PushMessage(title: "x", data: ["blob": .string(String(repeating: "a", count: 4_100))])
        let error = #expect(throws: PushMessageValidationError.self) { try big.validate() }
        guard case let .payloadTooLarge(bytes)? = error else {
            Issue.record("expected payloadTooLarge, got \(String(describing: error))")
            return
        }

        #expect(bytes > 4_096)
    }

    @Test("image URLs set mutable-content and travel as image-url")
    func imagePayload() {
        let message = PushMessage(title: "x", sound: .silent, imageURL: URL(string: "https://e.com/a.png"))
        let expected = #"{"aps":{"alert":{"title":"x"},"mutable-content":1},"image-url":"https://e.com/a.png"}"#
        #expect(message.apnsPayloadSize == expected.utf8.count)
    }

    @Test("target rules", arguments: [
        (PushTarget.users([]), PushMessageValidationError.emptyTarget),
        (.devices([]), .emptyTarget),
        (.users([""]), .invalidUserID("")),
        (.users([String(repeating: "u", count: 257)]), .invalidUserID(String(repeating: "u", count: 257))),
        (.users(Array(repeating: "u", count: 10_001)), .tooManyTargetIDs(10_001))
    ])
    func invalidTarget(target: PushTarget, expected: PushMessageValidationError) {
        #expect(throws: expected) { try target.validate() }
    }
}

@Suite("Typed custom data shared by the backend and the app")
struct TypedDataTests {
    let value = ChatMessagePush(
        conversationID: "c-42",
        messageID: 7,
        sentAt: Date(timeIntervalSince1970: 1_798_531_200),
        isUrgent: true,
        mentions: ["u-1", "u-2"],
        preview: .init(width: 320.5, url: URL(string: "https://example.com/p.png")!)
    )

    @Test("setData puts the members at the top level of data")
    func setData() throws {
        var message = PushMessage.alert(title: "New message")
        try message.setData(value)
        #expect(message.data["conversationID"] == .string("c-42"))
        #expect(message.data["messageID"] == .number(7))
        #expect(message.data["isUrgent"] == .bool(true))
        #expect(message.data["sentAt"] == .string("2026-12-29T08:00:00Z"))
    }

    @Test("a value that is not an object is refused")
    func notAnObject() {
        var message = PushMessage.alert(title: "x")
        #expect(throws: PushMessageValidationError.dataNotAnObject) { try message.setData([1, 2, 3]) }
        #expect(throws: PushMessageValidationError.dataNotAnObject) { try message.setData("text") }
    }

    /// Backend → OpenPushHub JSON → APNs payload (as `userInfo`) → `PushNotificationPayload.decode`: the app
    /// gets
    /// the exact value back.
    @Test("the app decodes the same Codable type from the APNs userInfo")
    func endToEnd() throws {
        let message = try PushMessage.alert(title: "New message", body: "Sarah: hi").withData(value)

        // What OpenPushHub stores (request body) …
        let wire = try JSONDecoder().decode(PushMessage.self, from: JSONEncoder().encode(message))
        // … and what APNs hands to the app: the custom keys at the top level, next to `aps`.
        var apns: [String: PushPayloadValue] = wire.data
        apns["aps"] = .object(["alert": .object([
            "title": .string("New message"),
            "body": .string("Sarah: hi")
        ])])
        let bytes = try JSONEncoder().encode(PushPayloadValue.object(apns))
        let userInfo = try #require(try JSONSerialization.jsonObject(with: bytes) as? [AnyHashable: Any])

        let payload = PushNotificationPayload(userInfo: userInfo)
        #expect(payload.title == "New message")
        #expect(try payload.decode(ChatMessagePush.self) == value)
    }

    @Test("decoding another type fails with DecodingError")
    func mismatch() {
        struct Other: Decodable { var orderID: String }
        let payload = PushNotificationPayload(data: ["conversationID": .string("c-1")])
        #expect(throws: DecodingError.self) { try payload.decode(Other.self) }
    }
}
