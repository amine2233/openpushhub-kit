import Foundation
import Testing
@testable import PushNotificationCore

@Suite("PushNotificationPayload")
struct PayloadTests {
    @Test("decodes the OpenPushHub APNs payload: aps, image-url and custom data keys")
    func openPushHubPayload() throws {
        // What OpenPushHub's APNsPayload builder sends, as iOS hands it over (JSON → Foundation objects).
        let json = """
        {"aps":{"alert":{"title":"Order shipped","subtitle":"Order #1234","body":"On its way"},"badge":1,
         "sound":"default","category":"ORDER","thread-id":"orders","mutable-content":1},
         "image-url":"https://example.com/parcel.png","orderId":"1234","count":3,"vip":true,"meta":{"a":[1,"b"]}}
        """
        let userInfo = try #require(try JSONSerialization
            .jsonObject(with: Data(json.utf8)) as? [AnyHashable: Any])
        let payload = PushNotificationPayload(
            userInfo: userInfo,
            actionIdentifier: "open",
            notificationID: "n-1"
        )

        #expect(payload.title == "Order shipped")
        #expect(payload.subtitle == "Order #1234")
        #expect(payload.body == "On its way")
        #expect(payload.badge == 1)
        #expect(payload.sound == "default")
        #expect(payload.category == "ORDER")
        #expect(payload.threadID == "orders")
        #expect(payload.imageURL == URL(string: "https://example.com/parcel.png"))
        #expect(payload.data["orderId"] == .string("1234"))
        #expect(payload.data["count"] == .number(3))
        #expect(payload.data["vip"] == .bool(true))
        #expect(payload.data["meta"] == .object(["a": .array([.number(1), .string("b")])]))
        #expect(payload.data["aps"] == nil)
        #expect(payload.data["image-url"] == nil)
        #expect(payload.actionIdentifier == "open")
        #expect(payload.notificationID == "n-1")
        #expect(!payload.isContentAvailable)
    }

    @Test("decodes a string alert and a background push")
    func stringAlertAndBackground() {
        let alert = PushNotificationPayload(userInfo: ["aps": ["alert": "Hello"]])
        #expect(alert.body == "Hello")
        #expect(alert.title == nil)

        let background = PushNotificationPayload(userInfo: ["aps": ["content-available": 1], "sync": "inbox"])
        #expect(background.isContentAvailable)
        #expect(background.data == ["sync": .string("inbox")])
    }

    @Test("PushPayloadValue round-trips through JSON")
    func codable() throws {
        let value = PushPayloadValue.object(["a": .array([.number(1.5), .bool(false), .null, .string("x")])])
        let decoded = try JSONDecoder().decode(PushPayloadValue.self, from: JSONEncoder().encode(value))
        #expect(decoded == value)
    }
}

@Suite("APNs environment detection")
struct EnvironmentTests {
    static func profile(apsEnvironment: String?, key: String = "aps-environment") -> Data {
        let entitlement = apsEnvironment.map { "<key>\(key)</key><string>\($0)</string>" } ?? ""
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>Name</key><string>Dev</string>
        <key>Entitlements</key><dict>\(entitlement)<key>get-task-allow</key><true/></dict></dict></plist>
        """
        // CMS envelope bytes around the clear-text plist.
        return Data([0x30, 0x82, 0x1F, 0x00, 0x06, 0x09]) + Data(plist.utf8) + Data([0xA0, 0x82, 0x0B, 0x00])
    }

    @Test("reads aps-environment from a signed profile", arguments: [
        ("development", APNsEnvironment.sandbox), ("production", APNsEnvironment.production)
    ])
    func parse(value: String, expected: APNsEnvironment) {
        #expect(ProvisioningProfileAPNsEnvironmentProvider
            .environment(fromProfile: Self.profile(apsEnvironment: value)) == expected)
        #expect(ProvisioningProfileAPNsEnvironmentProvider.environment(
            fromProfile: Self.profile(apsEnvironment: value, key: "com.apple.developer.aps-environment")
        ) == expected)
    }

    @Test("no entitlement or garbage gives nil")
    func missing() {
        #expect(ProvisioningProfileAPNsEnvironmentProvider
            .environment(fromProfile: Self.profile(apsEnvironment: nil)) == nil)
        #expect(ProvisioningProfileAPNsEnvironmentProvider
            .environment(fromProfile: Data("garbage".utf8)) == nil)
    }

    static var isSimulator: Bool {
#if targetEnvironment(simulator)
        true
#else
        false
#endif
    }

    @Test(
        "uses the embedded profile, else the build configuration",
        .disabled(if: Self.isSimulator, "the simulator is always sandbox, by design")
    )
    func provider() throws {
        let bundle = FileManager.default.temporaryDirectory
            .appendingPathComponent("App-\(UUID().uuidString).app")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bundle) }

        #expect(ProvisioningProfileAPNsEnvironmentProvider(bundleURL: bundle, isDebug: true)
            .currentEnvironment() == .sandbox)
        #expect(ProvisioningProfileAPNsEnvironmentProvider(bundleURL: bundle, isDebug: false)
            .currentEnvironment() == .production)

        try Self.profile(apsEnvironment: "production")
            .write(to: bundle.appendingPathComponent("embedded.mobileprovision"))
        #expect(ProvisioningProfileAPNsEnvironmentProvider(bundleURL: bundle, isDebug: true)
            .currentEnvironment() == .production)
    }

    @Test("the system context is filled and within OpenPushHub's limits")
    func systemContext() {
        let context = SystemDeviceContextProvider(infoDictionary: [
            "CFBundleShortVersionString": "1.4.0", "CFBundleVersion": "52"
        ]).currentContext()
        #expect(context.appVersion == "1.4.0 (52)")
        #expect((context.locale ?? "").count <= 35)
        #expect(context.osVersion?.isEmpty == false)
        #expect((context.deviceModel ?? "").count <= 128)
        #expect(SystemDeviceContextProvider.locale(Locale(identifier: "fr_FR@calendar=gregorian")) == "fr-FR")
    }
}
