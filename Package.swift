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
            name: "PushNotificationShared",
            targets: ["PushNotificationShared"]
        ),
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
            name: "PushNotificationServerKit",
            targets: ["PushNotificationServerKit"]
        ),
        .library(
            name: "PushNotificationKitTesting",
            targets: ["PushNotificationKitTesting"]
        ),
        .executable(
            name: "pushctl",
            targets: ["pushctl"]
        )
    ],
    dependencies: [
        // Only the `pushctl` executable uses it: apps resolve it but never build it.
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.6.0")
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(
            name: "PushNotificationShared"
        ),
        .target(
            name: "PushNotificationCore",
            dependencies: [
                .target(name: "PushNotificationShared")
            ]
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
            name: "PushNotificationServerKit",
            dependencies: [
                .target(name: "PushNotificationShared")
            ]
        ),
        .target(
            name: "PushNotificationKitTesting",
            dependencies: [
                .target(name: "PushNotificationCore"),
                .target(name: "PushNotificationServerKit")
            ]
        ),
        .target(
            name: "PushCtlCommands",
            dependencies: [
                .target(name: "PushNotificationServerKit"),
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ]
        ),
        .executableTarget(
            name: "pushctl",
            dependencies: [
                .target(name: "PushCtlCommands")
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
        ),
        .testTarget(
            name: "PushNotificationServerKitTests",
            dependencies: [
                "PushNotificationServerKit",
                "PushNotificationKitTesting"
            ]
        ),
        .testTarget(
            name: "PushCtlTests",
            dependencies: [
                "PushCtlCommands",
                "PushNotificationKitTesting"
            ]
        )
    ]
)
