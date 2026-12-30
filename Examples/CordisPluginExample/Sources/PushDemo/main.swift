import Foundation
import NotificationsComposition
import NotificationsDomain
import PushNotificationServerKit

// push-demo <user-id> [--env-file <path>]
//
// Boots the Cordis kernel, tells <user-id> that an image is ready (alert + ImageReadyPush data), sends a
// silent push so that the app prefetches it, then shuts the kernel down.
//
// PUSH_NOTIFICATIONS_ENABLED=true turns the OpenPushHub sender on; it then needs OPENPUSHHUB_BASE_URL,
// OPENPUSHHUB_APP_ID and OPENPUSHHUB_SERVER_KEY (environment, or --env-file; the environment wins).
// Without the flag the disabled sender is used and nothing leaves the machine.

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(code)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var envFile: String?
if let index = arguments.firstIndex(of: "--env-file") {
    guard arguments.indices.contains(index + 1) else { fail("--env-file expects a path.", code: 64) }

    envFile = arguments[index + 1]
    arguments.removeSubrange(index ... index + 1)
}
guard arguments.count == 1, let userID = arguments.first, !userID.hasPrefix("-") else {
    fail("usage: push-demo <user-id> [--env-file <path>]", code: 64)
}

var environment: [String: String] = [:]
if let envFile {
    do {
        environment = try OpenPushHubEnvironmentFile.load(path: envFile)
    } catch {
        fail(error.errorDescription ?? "\(error)", code: 78)
    }
}
environment.merge(ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }) { _, process in process }

let kernel: NotificationsKernel
do {
    kernel = try await NotificationsKernel.boot(push: .fromEnvironment(environment))
} catch {
    fail("\(error)", code: 78)
}

let image = ProcessedImage(
    id: "img-42",
    name: "sunset.jpg",
    url: URL(string: "https://cdn.example.com/images/img-42.jpg")!,
    thumbnailURL: URL(string: "https://cdn.example.com/images/img-42-thumb.jpg")!,
    readyAt: Date()
)

func describe(_ outcome: NotificationOutcome) -> String {
    switch outcome {
    case let .queued(id): "queued as push \(id.uuidString)"
    case let .skipped(reason): "skipped (\(reason))"
    }
}

var exitCode: Int32 = 0
do {
    let notifications = try await kernel.imageNotifications()
    print("Alert:  " + describe(try await notifications.imageReady(image, owner: userID)))
    print("Silent: " + describe(try await notifications.prefetch(image, owner: userID)))
} catch let error as NotificationSendError {
    FileHandle.standardError.write(Data("error: \(error.errorDescription ?? "\(error)")\n".utf8))
    exitCode = error.isRetryable ? 69 : 1
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exitCode = 1
}

await kernel.shutdown()
exit(exitCode)
