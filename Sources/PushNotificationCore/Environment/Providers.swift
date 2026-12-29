import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// MARK: - APNs environment

/// Tells which APNs environment the app's tokens belong to.
public protocol APNsEnvironmentProviding: Sendable {
    /// The environment of this build.
    func currentEnvironment() -> APNsEnvironment
}

/// Always answers the same environment.
public struct FixedAPNsEnvironmentProvider: APNsEnvironmentProviding {
    private let environment: APNsEnvironment

    /// Creates a provider.
    public init(_ environment: APNsEnvironment) {
        self.environment = environment
    }

    public func currentEnvironment() -> APNsEnvironment {
        environment
    }
}

/// Reads `aps-environment` from the embedded provisioning profile.
///
/// - iOS: `embedded.mobileprovision`, macOS: `Contents/embedded.provisionprofile`.
/// - `development` → `sandbox`, `production` → `production`.
/// - The simulator is always `sandbox`.
/// - Without a profile (App Store and TestFlight builds strip it) or without the entitlement: `sandbox` in
///   DEBUG builds, `production` otherwise.
public struct ProvisioningProfileAPNsEnvironmentProvider: APNsEnvironmentProviding {
    private let bundleURL: URL
    private let isDebug: Bool

    /// Creates a provider.
    ///
    /// - Parameters:
    ///   - bundleURL: The app bundle, the main bundle by default.
    ///   - isDebug: The fallback when no profile is found, the package's DEBUG flag by default.
    public init(bundleURL: URL = Bundle.main.bundleURL, isDebug: Bool? = nil) {
        self.bundleURL = bundleURL
        self.isDebug = isDebug ?? BuildConfiguration.isDebug
    }

    public func currentEnvironment() -> APNsEnvironment {
#if targetEnvironment(simulator)
        return .sandbox
#else
        let candidates = [
            bundleURL.appendingPathComponent("embedded.mobileprovision"),
            bundleURL.appendingPathComponent("Contents/embedded.provisionprofile")
        ]
        for url in candidates {
            if let data = try? Data(contentsOf: url),
               let environment = Self.environment(fromProfile: data) {
                return environment
            }
        }
        return isDebug ? .sandbox : .production
#endif
    }

    /// Extracts the APNs environment from a provisioning profile.
    ///
    /// A profile is a CMS-signed property list: the XML plist sits in clear between `<?xml` and `</plist>`.
    ///
    /// - Parameter data: The profile's bytes.
    /// - Returns: The environment, `nil` when the profile has no `aps-environment` entitlement.
    public static func environment(fromProfile data: Data) -> APNsEnvironment? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound ..< data.endIndex)
        else { return nil }

        let plistData = data.subdata(in: start.lowerBound ..< end.upperBound)
        guard let plist = try? PropertyListSerialization
            .propertyList(from: plistData, format: nil) as? [String: Any],
            let entitlements = plist["Entitlements"] as? [String: Any]
        else { return nil }

        let value =
            (entitlements["aps-environment"] ??
                entitlements["com.apple.developer.aps-environment"]) as? String
        switch value {
        case "development": return .sandbox
        case "production": return .production
        default: return nil
        }
    }
}

// MARK: - Device context

/// Metadata sent with each registration.
public struct DeviceContext: Sendable, Hashable {
    /// BCP 47 locale (`fr-FR`).
    public var locale: String?
    /// App version (`1.4.0 (52)`).
    public var appVersion: String?
    /// OS and version (`iOS 18.2`).
    public var osVersion: String?
    /// Hardware model (`iPhone17,1`).
    public var deviceModel: String?

    /// Creates a context.
    public init(
        locale: String? = nil,
        appVersion: String? = nil,
        osVersion: String? = nil,
        deviceModel: String? = nil
    ) {
        self.locale = locale
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.deviceModel = deviceModel
    }
}

/// Describes the current device and app.
public protocol DeviceContextProviding: Sendable {
    /// The current metadata.
    func currentContext() -> DeviceContext
}

/// Always answers the same context.
public struct FixedDeviceContextProvider: DeviceContextProviding {
    private let context: DeviceContext

    /// Creates a provider.
    public init(_ context: DeviceContext) {
        self.context = context
    }

    public func currentContext() -> DeviceContext {
        context
    }
}

/// Reads the locale, the app version (`CFBundleShortVersionString (CFBundleVersion)`), the OS version and
/// the hardware model from the system.
public struct SystemDeviceContextProvider: DeviceContextProviding {
    private let appVersion: String?

    /// Creates a provider.
    ///
    /// - Parameter infoDictionary: The `Info.plist` holding the version, the main bundle's by default.
    public init(infoDictionary: [String: Any]? = Bundle.main.infoDictionary) {
        let short = infoDictionary?["CFBundleShortVersionString"] as? String
        let build = infoDictionary?["CFBundleVersion"] as? String
        switch (short, build) {
        case let (short?, build?) where short != build: self.appVersion = "\(short) (\(build))"
        case let (short?, _): self.appVersion = short
        case let (nil, build?): self.appVersion = build
        default: self.appVersion = nil
        }
    }

    public func currentContext() -> DeviceContext {
        DeviceContext(
            locale: Self.locale(),
            appVersion: appVersion.map { String($0.prefix(64)) },
            osVersion: Self.osVersion(),
            deviceModel: Self.deviceModel().map { String($0.prefix(128)) }
        )
    }

    static func locale(_ locale: Locale = .current) -> String {
        var identifier = locale.identifier
        if let at = identifier.firstIndex(of: "@") { identifier = String(identifier[..<at]) }
        return String(identifier.replacingOccurrences(of: "_", with: "-").prefix(35))
    }

    static func osVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let number = version.patchVersion == 0
            ? "\(version.majorVersion).\(version.minorVersion)"
            : "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
#if os(visionOS)
        return "visionOS \(number)"
#elseif os(iOS)
        return "iOS \(number)"
#elseif os(macOS)
        return "macOS \(number)"
#elseif os(tvOS)
        return "tvOS \(number)"
#elseif os(watchOS)
        return "watchOS \(number)"
#else
        return "\(ProcessInfo.processInfo.operatingSystemVersionString)"
#endif
    }

    static func deviceModel() -> String? {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simulated
        }
#if os(macOS)
        return sysctlString("hw.model")
#elseif canImport(Darwin)
        return sysctlString("hw.machine")
#elseif canImport(Glibc)
        var system = utsname()
        guard uname(&system) == 0 else { return nil }

        return withUnsafeBytes(of: &system.machine) { buffer in
            String(decoding: buffer.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
#else
        return nil
#endif
    }

#if canImport(Darwin)
    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }

        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }

        return String(
            decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) },
            as: UTF8.self
        )
    }
#endif
}

// MARK: - Logging

/// Severity of a log message.
public enum PushLogLevel: Int, Sendable, Hashable, Comparable {
    /// Verbose details.
    case debug
    /// Normal events.
    case info
    /// Recoverable problems.
    case warning
    /// Failures.
    case error

    public static func < (lhs: PushLogLevel, rhs: PushLogLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Receives the SDK's log messages. Messages never contain keys and only masked tokens.
public protocol PushNotificationLogging: Sendable {
    /// Logs one message.
    func log(_ level: PushLogLevel, _ message: String)
}

/// Drops every message.
public struct SilentPushNotificationLogger: PushNotificationLogging {
    /// Creates the logger.
    public init() {}
    public func log(_ level: PushLogLevel, _ message: String) {}
}

#if canImport(os)
import os

/// Logs to the unified logging system (`subsystem` = the SDK, `category` = `push`).
public struct OSPushNotificationLogger: PushNotificationLogging {
    private let logger: Logger

    /// Creates the logger.
    ///
    /// - Parameter subsystem: The `os.Logger` subsystem.
    public init(subsystem: String = "fr.intech-consulting.push-notification-kit") {
        self.logger = Logger(subsystem: subsystem, category: "push")
    }

    public func log(_ level: PushLogLevel, _ message: String) {
        switch level {
        case .debug: logger.debug("\(message, privacy: .public)")
        case .info: logger.info("\(message, privacy: .public)")
        case .warning: logger.warning("\(message, privacy: .public)")
        case .error: logger.error("\(message, privacy: .public)")
        }
    }
}
#endif

/// The token as it may appear in logs: only its last 4 characters.
func maskedToken(_ token: String) -> String {
    "****\(token.suffix(4))"
}
