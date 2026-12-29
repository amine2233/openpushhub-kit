// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "push-notification-kit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        // Products define the executables and libraries a package produces, making them visible to other
        // packages.
        .library(
            name: "PushNotificationCore",
            targets: ["PushNotificationCore"]
        ),
        .library(
            name: "PushNotificationKit",
            targets: ["PushNotificationKit"]
        ),
        .library(
            name: "PushNotificationServiceExtensionKit",
            targets: ["PushNotificationServiceExtensionKit"]
        ),
        .library(
            name: "PushNotificationKitTesting",
            targets: ["PushNotificationKitTesting"]
        )
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(
            name: "PushNotificationCore"
        ),
        .target(
            name: "PushNotificationKit",
            dependencies: [
                .target(name: "PushNotificationCore")
            ]
        ),
        .target(
            name: "PushNotificationServiceExtensionKit",
            dependencies: [
                .target(name: "PushNotificationCore")
            ]
        ),
        .target(
            name: "PushNotificationKitTesting",
            dependencies: [
                .target(name: "PushNotificationCore")
            ]
        ),
        .testTarget(
            name: "PushNotificationCoreTests",
            dependencies: ["PushNotificationCore", "PushNotificationKitTesting"]
        ),
        .testTarget(
            name: "PushNotificationKitTests",
            dependencies: [
                "PushNotificationKit",
                "PushNotificationServiceExtensionKit",
                "PushNotificationKitTesting"
            ]
        )
    ]
)
