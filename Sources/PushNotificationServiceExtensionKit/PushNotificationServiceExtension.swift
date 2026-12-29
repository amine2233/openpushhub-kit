#if canImport(UserNotifications)
import Foundation
import PushNotificationCore
import UserNotifications

/// A ready-made Notification Service Extension that attaches the image of OpenPushHub's `image-url` key.
///
/// Make your extension's principal class a subclass:
///
/// ```swift
/// import PushNotificationServiceExtensionKit
///
/// final class NotificationService: PushNotificationServiceExtension {}
/// ```
///
/// OpenPushHub sets `mutable-content: 1` whenever a push has an image, so iOS runs the extension. Override
/// ``modify(_:)`` to change the content further. When the time is up, the original content is delivered.
open class PushNotificationServiceExtension: UNNotificationServiceExtension {
    private var delivery: ContentDelivery?

    /// The downloader; override to change limits.
    open var downloader: NotificationAttachmentDownloader {
        NotificationAttachmentDownloader()
    }

    override open func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content)
            return
        }

        let delivery = ContentDelivery(content: content, handler: contentHandler)
        self.delivery = delivery
        let imageURL = PushNotificationPayload(userInfo: content.userInfo).imageURL
        let downloader = downloader
        let box = UncheckedBox(self)
        Task {
            if let imageURL, let file = try? await downloader.download(imageURL) {
                delivery.attach(file: file)
            }
            await box.value.modify(delivery.content)
            delivery.deliver()
        }
    }

    override open func serviceExtensionTimeWillExpire() {
        delivery?.deliver()
    }

    /// Last chance to change the content before it is shown (the image is already attached). The
    /// default does nothing.
    open func modify(_ content: UNMutableNotificationContent) async {}
}

/// Delivers the content exactly once (download completion or time expiry, whichever comes first).
private final class ContentDelivery: @unchecked Sendable {
    // Guarded by `lock`: the download task and the expiry callback may race.
    private let lock = NSLock()
    private var handler: ((UNNotificationContent) -> Void)?
    let content: UNMutableNotificationContent

    init(content: UNMutableNotificationContent, handler: @escaping (UNNotificationContent) -> Void) {
        self.content = content
        self.handler = handler
    }

    func attach(file: URL) {
        lock.lock()
        defer { lock.unlock() }
        guard handler != nil,
              let attachment = try? UNNotificationAttachment(identifier: "image", url: file, options: nil)
        else { return }

        content.attachments = [attachment]
    }

    func deliver() {
        lock.lock()
        let handler = handler
        self.handler = nil
        lock.unlock()
        handler?(content)
    }
}

private struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) {
        self.value = value
    }
}
#endif
