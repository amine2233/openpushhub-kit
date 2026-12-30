import Observation
import PushNotificationKit
import SwiftUI

/// One line of the notification log.
struct LogEntry: Identifiable, Hashable {
    enum Kind: String {
        case foreground = "Received"
        case tap = "Opened"
        case registration = "Registration"
        case error = "Error"
    }

    let id = UUID()
    let date = Date()
    let kind: Kind
    let title: String
    let detail: String
}

/// The sample's state, driven only through `PushNotifications.shared`.
@MainActor
@Observable
final class SampleModel {
    let configurationError: String?
    var configurationSummary: String?
    var permission: PushAuthorizationStatus?
    var state: PushRegistrationState?
    var userIdField = ""
    var testResult: PushTestResult?
    var lastError: String?
    var isBusy = false
    var log: [LogEntry] = []
    var silentLog: [SilentPushLog.Entry] = []
    var silentTestResult: PushTestResult?

    private var started = false

    init(configurationError: String?) {
        self.configurationError = configurationError
        if let configuration = PushNotifications.shared.configuration {
            self.configurationSummary = "\(configuration.baseURL.host() ?? "?") · app \(configuration.appID.uuidString.prefix(8))…"
        }
    }

    var isRegistered: Bool {
        state?.registration != nil
    }

    var registeredToken: String? {
        state?.registration?.token
    }

    func start() async {
        guard !started else { return }

        started = true
        await refresh()
        Task { [weak self] in
            for await payload in PushNotifications.shared.foregroundNotifications {
                self?.append(.foreground, payload)
            }
        }
        Task { [weak self] in
            for await payload in PushNotifications.shared.notifications {
                self?.append(.tap, payload)
            }
        }
        Task { [weak self] in
            // Silent pushes received while the app runs; the handler set in the App already recorded them.
            for await _ in PushNotifications.shared.backgroundNotifications {
                self?.silentLog = SilentPushLog.entries()
            }
        }
        Task { [weak self] in
            for await event in PushNotifications.shared.registrationEvents {
                guard let self else { return }

                switch event {
                case let .outcome(outcome):
                    log.insert(
                        LogEntry(kind: .registration, title: "Token handled", detail: Self.describe(outcome)),
                        at: 0
                    )
                case let .failure(error):
                    log.insert(
                        LogEntry(
                            kind: .error,
                            title: "Registration failed",
                            detail: error.localizedDescription
                        ),
                        at: 0
                    )
                    lastError = error.localizedDescription
                }
                await refresh()
            }
        }
    }

    func refresh() async {
        permission = try? await PushNotifications.shared.authorizationStatus()
        state = try? await PushNotifications.shared.currentState()
        silentLog = SilentPushLog.entries()
        if userIdField.isEmpty, let user = state?.userId { userIdField = user }
    }

    func requestPermission() async {
        await run { _ = try await PushNotifications.shared.requestAuthorization() }
    }

    /// Asks APNs for a token; it comes back through the app delegate (see the log).
    func register() async {
        await run {
            if PushNotifications.shared.isConfigured,
               try await (PushNotifications.shared.currentState()).isOptedOut {
                _ = try await PushNotifications.shared.resumeRegistration()
            }
            try await PushNotifications.shared.registerForRemoteNotifications()
        }
    }

    func login() async {
        let user = userIdField
        await run {
            let outcome = try await PushNotifications.shared.identify(userId: user)
            self.log.insert(
                LogEntry(kind: .registration, title: "Login \(user)", detail: Self.describe(outcome)),
                at: 0
            )
        }
    }

    func logout() async {
        await run {
            let outcome = try await PushNotifications.shared.logout()
            self.log.insert(
                LogEntry(kind: .registration, title: "Logout", detail: Self.describe(outcome)),
                at: 0
            )
            self.userIdField = ""
        }
    }

    func unregister() async {
        await run {
            try await PushNotifications.shared.unregister()
            self.log.insert(
                LogEntry(kind: .registration, title: "Unregistered", detail: "No pushes until Register"),
                at: 0
            )
        }
    }

    func sendTest() async {
        testResult = nil
        await run {
            self.testResult = try await PushNotifications.shared.sendTestNotification(
                title: "OpenPushHub test",
                body: "Sent from the sample at \(Date().formatted(date: .omitted, time: .standard))"
            )
        }
    }

    /// Asks OpenPushHub for a silent test push to this device (`POST /v1/devices/{token}/test` with
    /// `background: true`). APNs' answer comes back at once; the push itself arrives through the background
    /// handler set in the App (see the log), when iOS decides to deliver it.
    func sendSilentTest() async {
        silentTestResult = nil
        await run {
            self.silentTestResult = try await PushNotifications.shared.sendTestNotification(
                background: true,
                data: ["kind": .string("refresh"), "source": .string("sample")]
            )
        }
    }

    /// The same silent push from the machine holding the server key (backend path), with `pushctl` from
    /// https://github.com/amine2233/openpushhub-cli.
    var silentPushCommand: String {
        let target = state?.userId.map { "--user \($0)" } ?? "--user <userId>"
        return #"pushctl send --env-file ~/Work/pushhub/secrets/sample-app.env --background \#(target) --data '{"kind":"refresh"}' --wait"#
    }

    func copySilentPushCommand() {
        UIPasteboard.general.string = silentPushCommand
    }

    func clearSilentLog() {
        SilentPushLog.clear()
        silentLog = []
    }

    func copyToken() {
        UIPasteboard.general.string = registeredToken
    }

    private func run(_ operation: @escaping () async throws -> Void) async {
        isBusy = true
        lastError = nil
        defer { isBusy = false }
        do {
            try await operation()
        } catch {
            lastError = error.localizedDescription
        }
        await refresh()
    }

    private func append(_ kind: LogEntry.Kind, _ payload: PushNotificationPayload) {
        var lines: [String] = []
        if let body = payload.body { lines.append(body) }
        if !payload.data.isEmpty {
            lines
                .append(payload.data.sorted { $0.key < $1.key }.map { "\($0.key)=\(Self.describe($0.value))" }
                    .joined(separator: ", "))
        }
        if let image = payload.imageURL { lines.append("image-url: \(image.absoluteString)") }
        log.insert(
            LogEntry(kind: kind, title: payload.title ?? "(no title)", detail: lines.joined(separator: "\n")),
            at: 0
        )
    }

    static func describe(_ outcome: PushRegistrationOutcome) -> String {
        switch outcome {
        case let .registered(device): "OpenPushHub: \(device.status.rawValue), user \(device.userId ?? "none")"
        case .unchanged: "Already up to date (no request)"
        case .pending: "Saved, sent with the next registration"
        case .optedOut: "Opted out (Unregister): tap Register to resume"
        }
    }

    static func describe(_ value: PushPayloadValue) -> String {
        switch value {
        case let .string(text): text
        case let .number(number): number.formatted()
        case let .bool(flag): flag ? "true" : "false"
        case .null: "null"
        case .array, .object: "…"
        }
    }
}
