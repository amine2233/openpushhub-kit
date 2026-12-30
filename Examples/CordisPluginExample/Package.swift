// swift-tools-version: 6.0
//
// CordisPluginExample: how a backend composed with Cordis (https://github.com/amine2233/swift-cordis)
// wraps PushNotificationServerKit in its own plugin.
//
//     AppPushes                   payload types shared with the iOS app (Foundation only)
//     NotificationsDomain         the NotificationSender port, the disabled sender, a use case
//     NotificationsOpenPushHub    the port's adapter over the kit client
//     NotificationsComposition    Cordis: service keys, PushNotificationsPlugin, the kernel
//     push-demo                   boots the kernel and sends an alert and a silent push to a user
//
// The kit is a local path dependency so the example builds against this checkout. In your project, use
// `.package(url: "https://github.com/amine2233/openpushhub-kit.git", from: "1.0.0")`.
// Cordis is a dependency of this example only: the kit itself has none.

import PackageDescription

let package = Package(
    name: "cordis-plugin-example",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "AppPushes", targets: ["AppPushes"]),
        .executable(name: "push-demo", targets: ["PushDemo"])
    ],
    dependencies: [
        .package(path: "../.."),
        .package(url: "https://github.com/amine2233/swift-cordis.git", from: "1.2.0")
    ],
    targets: [
        .target(name: "AppPushes"),
        .target(
            name: "NotificationsDomain",
            dependencies: [
                .target(name: "AppPushes")
            ]
        ),
        .target(
            name: "NotificationsOpenPushHub",
            dependencies: [
                .target(name: "NotificationsDomain"),
                .product(name: "PushNotificationServerKit", package: "openpushhub-kit")
            ]
        ),
        .target(
            name: "NotificationsComposition",
            dependencies: [
                .target(name: "NotificationsDomain"),
                .target(name: "NotificationsOpenPushHub"),
                .product(name: "PushNotificationServerKit", package: "openpushhub-kit"),
                .product(name: "Cordis", package: "swift-cordis")
            ]
        ),
        .executableTarget(
            name: "PushDemo",
            dependencies: [
                .target(name: "NotificationsComposition")
            ]
        ),
        .testTarget(
            name: "NotificationsCompositionTests",
            dependencies: [
                .target(name: "NotificationsComposition"),
                .target(name: "NotificationsDomain"),
                .target(name: "NotificationsOpenPushHub"),
                .target(name: "AppPushes"),
                .product(name: "Cordis", package: "swift-cordis"),
                .product(name: "CordisTesting", package: "swift-cordis"),
                .product(name: "PushNotificationKitTesting", package: "openpushhub-kit")
            ]
        ),
        .testTarget(
            name: "AppPushesTests",
            dependencies: [
                .target(name: "AppPushes"),
                // What the iOS app links: PushNotificationKit re-exports these shared types.
                .product(name: "PushNotificationShared", package: "openpushhub-kit")
            ]
        )
    ]
)
