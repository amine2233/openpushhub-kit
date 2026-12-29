import ArgumentParser
import Foundation
import PushNotificationServerKit

/// `pushctl config`.
struct ConfigCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "config",
        abstract: "Inspect the OpenPushHub configuration.",
        subcommands: [ConfigCheckCommand.self]
    )
}

/// `pushctl config check`.
struct ConfigCheckCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "check",
        abstract: "Validate the configuration, reach OpenPushHub and check the server key, without sending anything.",
        discussion: "Prints where each value came from; the server key is masked (sk_****abcd)."
    )

    @OptionGroup var connection: ConnectionOptions
    @OptionGroup var output: OutputOptions

    struct Report: Encodable {
        var baseURL: String
        var appID: String
        var serverKey: String
        var sources: ReportSources
        var health: OpenPushHubHealth
        var serverKeyAccepted: Bool
    }

    struct ReportSources: Encodable {
        var baseURL: String
        var appID: String
        var serverKey: String
    }

    func run() async throws {
        let context = PushCtlContext.current
        let resolved = try connection.resolve(in: context)
        let configuration = resolved.configuration
        if !output.json {
            context.out("""
            Configuration
              base URL      \(configuration.baseURL.absoluteString)  (\(resolved.baseURLSource))
              app id        \(configuration.appID.uuidString)  (\(resolved.appIDSource))
              server key    \(configuration.serverKeyHint)  (\(resolved.serverKeySource))
            """)
        }

        let client = context.makeClient(configuration)
        let health = try await client.health()
        if !output.json {
            context.out("OpenPushHub")
            context.out("  health        \(health.status)\(health.version.map { ", version \($0)" } ?? "")")
        }
        try await client.verifyCredentials()
        if output.json {
            context.out(Rendering.json(Report(
                baseURL: configuration.baseURL.absoluteString,
                appID: configuration.appID.uuidString,
                serverKey: configuration.serverKeyHint,
                sources: ReportSources(
                    baseURL: resolved.baseURLSource.description,
                    appID: resolved.appIDSource.description,
                    serverKey: resolved.serverKeySource.description
                ),
                health: health,
                serverKeyAccepted: true
            )))
        } else {
            context.out("  server key    accepted")
        }
    }
}
