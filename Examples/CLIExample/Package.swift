// swift-tools-version: 6.0
//
// CLIExample: how a project writes its OWN command line on top of PushNotificationServerKit.
//
// It depends on the kit by local path, so it always builds against this checkout. In your project, use
// `.package(url: "https://github.com/amine2233/openpushhub-kit.git", from: "1.0.0")` instead.
// swift-argument-parser is a dependency of this example only: the kit itself has none.

import PackageDescription

let package = Package(
    name: "cli-example",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "notify", targets: ["notify"])
    ],
    dependencies: [
        .package(path: "../.."),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.6.0")
    ],
    targets: [
        // Use case layer: the `Notifier` port and its OpenPushHub adapter. No ArgumentParser here.
        .target(
            name: "NotifyCore",
            dependencies: [
                .product(name: "PushNotificationServerKit", package: "openpushhub-kit")
            ]
        ),
        // Command layer: parses arguments, resolves the configuration, talks to a `Notifier`.
        .target(
            name: "NotifyCommands",
            dependencies: [
                .target(name: "NotifyCore"),
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ]
        ),
        // Composition: the real process environment, standard streams and URLSession client.
        .executableTarget(
            name: "notify",
            dependencies: [
                .target(name: "NotifyCommands")
            ]
        ),
        .testTarget(
            name: "NotifyTests",
            dependencies: [
                .target(name: "NotifyCommands"),
                .target(name: "NotifyCore"),
                .product(name: "PushNotificationKitTesting", package: "openpushhub-kit")
            ]
        )
    ]
)
