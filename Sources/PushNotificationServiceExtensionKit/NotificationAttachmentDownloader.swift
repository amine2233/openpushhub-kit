import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Downloads a notification image into a temporary file whose extension matches its type, which
/// `UNNotificationAttachment` needs to recognise it.
public struct NotificationAttachmentDownloader: Sendable {
    /// Why an image was not attached.
    public enum Failure: Error, Sendable, Hashable {
        /// Only `https` URLs are downloaded.
        case insecureURL
        /// The server answered this HTTP status.
        case httpStatus(Int)
        /// The file is larger than ``maxBytes``.
        case tooLarge(Int)
        /// The type is not an image the system displays.
        case unsupportedType(String?)
        /// Transport error.
        case transport(String)
    }

    /// Apple's limit for image attachments is 10 MB.
    public var maxBytes: Int
    /// Download timeout; the extension has about 30 s in total.
    public var timeout: TimeInterval

    /// Creates a downloader.
    public init(maxBytes: Int = 10_000_000, timeout: TimeInterval = 20) {
        self.maxBytes = maxBytes
        self.timeout = timeout
    }

    /// Downloads `url` to a unique temporary file.
    ///
    /// - Returns: The local file URL, with an image extension.
    public func download(_ url: URL) async throws(Failure) -> URL {
        guard url.scheme?.lowercased() == "https" else { throw .insecureURL }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
        } catch {
            throw .transport(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw .httpStatus(http.statusCode)
        }
        guard data.count <= maxBytes else { throw .tooLarge(data.count) }
        guard let fileExtension = Self.fileExtension(mimeType: response.mimeType, url: url) else {
            throw .unsupportedType(response.mimeType)
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("push-notification-kit", isDirectory: true)
        let file = directory.appendingPathComponent("\(UUID().uuidString).\(fileExtension)")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            throw .transport(error.localizedDescription)
        }
        return file
    }

    /// The file extension for an image MIME type, else for the URL's own extension.
    public static func fileExtension(mimeType: String?, url: URL) -> String? {
        let byMime: [String: String] = [
            "image/jpeg": "jpg", "image/jpg": "jpg", "image/pjpeg": "jpg",
            "image/png": "png", "image/gif": "gif", "image/heic": "heic", "image/heif": "heif",
            "image/webp": "webp"
        ]
        if let mimeType = mimeType?.lowercased().split(separator: ";").first
            .map({ $0.trimmingCharacters(in: .whitespaces) }),
            let fileExtension = byMime[mimeType] {
            return fileExtension
        }
        let known: Set<String> = ["jpg", "jpeg", "png", "gif", "heic", "heif", "webp"]
        let pathExtension = url.pathExtension.lowercased()
        return known.contains(pathExtension) ? pathExtension : nil
    }
}
