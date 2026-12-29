import Foundation
import PushNotificationServiceExtensionKit
import Testing

@Suite("NotificationAttachmentDownloader")
struct AttachmentDownloaderTests {
    @Test("picks the extension from the MIME type, then from the URL", arguments: [
        ("image/png", "https://cdn.test/a", "png"),
        ("image/jpeg; charset=binary", "https://cdn.test/a", "jpg"),
        (nil, "https://cdn.test/photo.JPEG", "jpeg"),
        ("application/octet-stream", "https://cdn.test/anim.gif", "gif")
    ])
    func fileExtension(mime: String?, url: String, expected: String) throws {
        #expect(try NotificationAttachmentDownloader.fileExtension(
            mimeType: mime,
            url: #require(URL(string: url))
        ) == expected)
    }

    @Test("unknown types are refused")
    func unknownType() throws {
        #expect(try NotificationAttachmentDownloader.fileExtension(
            mimeType: "text/html",
            url: #require(URL(string: "https://cdn.test/page"))
        ) == nil)
    }

    @Test("only https is downloaded")
    func insecure() async throws {
        await #expect(throws: NotificationAttachmentDownloader.Failure.insecureURL) {
            try await NotificationAttachmentDownloader()
                .download(#require(URL(string: "http://cdn.test/a.png")))
        }
    }
}

#if canImport(UserNotifications)
import PushNotificationKitTesting
import UserNotifications
@testable import PushNotificationKit

@Suite("PushNotificationKit", .serialized)
struct KitTests {
    @Test("authorization options map to UNAuthorizationOptions")
    func options() {
        #expect(PushAuthorizationOptions.standard.userNotificationsOptions == [.alert, .badge, .sound])
        #expect(PushAuthorizationOptions([.provisional, .criticalAlert]).userNotificationsOptions == [
            .provisional,
            .criticalAlert
        ])
    }

    @Test("authorization statuses map from UNAuthorizationStatus")
    func statuses() {
        #expect(PushAuthorizationStatus(.notDetermined) == .notDetermined)
        #expect(PushAuthorizationStatus(.denied) == .denied)
        #expect(PushAuthorizationStatus(.authorized) == .authorized)
        #expect(PushAuthorizationStatus(.provisional) == .provisional)
    }

    @Test("the delegate keeps its presentation options")
    func delegateOptions() {
        let delegate = PushNotificationCenterDelegate.shared
        let original = delegate.presentationOptions
        defer { delegate.presentationOptions = original }
        #expect(original == UNNotificationPresentationOptions([.banner, .list, .sound, .badge]))
        delegate.presentationOptions = [.banner]
        #expect(delegate.presentationOptions == UNNotificationPresentationOptions.banner)
    }

    @Test("configure() without the Info.plist keys throws and leaves the SDK unconfigured")
    func configureFromInfoPlist() {
        PushNotifications.shared.resetForTesting()
        defer { PushNotifications.shared.resetForTesting() }
        #expect(throws: PushNotificationConfigurationError.missingValue(key: "PushHubBaseURL")) {
            try PushNotifications.configure(
                bundle: Bundle(for: BundleToken.self),
                options: PushNotificationOptions(installsNotificationCenterDelegate: false)
            )
        }
        #expect(!PushNotifications.shared.isConfigured)
    }

    @Test("platform dependencies add the UserNotifications authorization provider")
    func platformDependencies() {
        let dependencies = PushNotificationDependencies.platform(for: .fixture())
        #expect(dependencies.authorization is UserNotificationsAuthorizationProvider)
        #expect(dependencies.client is PushHubHTTPClient)
    }
}

private final class BundleToken {}
#endif
