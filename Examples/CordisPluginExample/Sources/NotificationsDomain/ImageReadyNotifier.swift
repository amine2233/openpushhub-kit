import AppPushes
import Foundation

/// An image the backend finished processing.
public struct ProcessedImage: Sendable, Hashable {
    /// The image identifier.
    public var id: String
    /// The file name shown to the user.
    public var name: String
    /// The full image.
    public var url: URL
    /// A small preview, shown in the notification.
    public var thumbnailURL: URL?
    /// When processing finished.
    public var readyAt: Date

    /// Creates an image.
    public init(id: String, name: String, url: URL, thumbnailURL: URL? = nil, readyAt: Date) {
        self.id = id
        self.name = name
        self.url = url
        self.thumbnailURL = thumbnailURL
        self.readyAt = readyAt
    }
}

/// A use case: tells the owner of an image that it is ready.
///
/// It depends on the ``NotificationSender`` port only, so it neither knows nor cares whether pushes are
/// enabled, nor which provider sends them.
public struct ImageReadyNotifier: Sendable {
    private let sender: any NotificationSender

    /// Creates the use case.
    public init(sender: any NotificationSender) {
        self.sender = sender
    }

    /// A visible "your image is ready" notification; tapping it opens the image.
    public func imageReady(
        _ image: ProcessedImage,
        owner userID: String
    ) async throws(NotificationSendError) -> NotificationOutcome {
        try await sender.send(
            UserNotification(
                title: "Your image is ready",
                body: "\(image.name) finished processing.",
                imageURL: image.thumbnailURL,
                threadID: "images"
            ),
            payload: Self.payload(for: image),
            toUser: userID
        )
    }

    /// A silent push so that the app downloads the image in the background, before the user opens it.
    public func prefetch(
        _ image: ProcessedImage,
        owner userID: String
    ) async throws(NotificationSendError) -> NotificationOutcome {
        try await sender.sendSilent(Self.payload(for: image), toUser: userID)
    }

    static func payload(for image: ProcessedImage) -> ImageReadyPush {
        ImageReadyPush(imageID: image.id, imageURL: image.url, readyAt: image.readyAt)
    }
}
