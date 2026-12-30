import PushNotificationKit
import SwiftUI

struct ContentView: View {
    @Bindable var model: SampleModel

    var body: some View {
        NavigationStack {
            List {
                statusSection
                testSection
                actionsSection
                userSection
                silentSection
                logSection
            }
            .navigationTitle("OpenPushHub")
            .refreshable { await model.refresh() }
            .overlay(alignment: .top) {
                if model.isBusy { ProgressView().padding(.top, 4) }
            }
        }
    }

    // MARK: Sections

    private var statusSection: some View {
        Section("Status") {
            if let error = model.configurationError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            } else {
                row("Configuration", model.configurationSummary ?? "—", ok: true)
            }
            row("Permission", model.permission?.rawValue ?? "unknown", ok: model.permission == .authorized)
            row("Registered", model.isRegistered ? "yes" : "no", ok: model.isRegistered)
            row("Environment", model.state?.registration?.apnsEnvironment?.rawValue ?? "—", ok: nil)
            row("User", model.state?.userId ?? "anonymous", ok: nil)
            if model.state?.isOptedOut == true {
                row("Opted out", "yes (tap Register)", ok: false)
            }
            if let token = model.registeredToken {
                Button {
                    model.copyToken()
                } label: {
                    LabeledContent("Token", value: "…\(token.suffix(8))")
                }
                .accessibilityHint("Copies the APNs device token")
            }
            if let error = model.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
    }

    private var testSection: some View {
        Section {
            Button {
                Task { await model.sendTest() }
            } label: {
                Label("Send test notification", systemImage: "paperplane.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!model.isRegistered || model.isBusy)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)

            if let result = model.testResult {
                TestResultView(result: result)
            }
        } footer: {
            Text("OpenPushHub sends it right away and returns APNs' answer. 1 test per device every 10 s.")
        }
    }

    private var actionsSection: some View {
        Section("Device") {
            Button("Request permission", systemImage: "bell.badge") {
                Task { await model.requestPermission() }
            }
            Button("Register", systemImage: "antenna.radiowaves.left.and.right") {
                Task { await model.register() }
            }
            Button("Unregister", systemImage: "bell.slash", role: .destructive) {
                Task { await model.unregister() }
            }
        }
        .disabled(model.isBusy)
    }

    private var userSection: some View {
        Section("User") {
            TextField("User id", text: $model.userIdField)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(
                "Login as \(model.userIdField.isEmpty ? "…" : model.userIdField)",
                systemImage: "person.crop.circle.badge.checkmark"
            ) {
                Task { await model.login() }
            }
            .disabled(model.userIdField.trimmingCharacters(in: .whitespaces).isEmpty || model.isBusy)
            Button("Logout", systemImage: "rectangle.portrait.and.arrow.right") {
                Task { await model.logout() }
            }
            .disabled(model.state?.userId == nil || model.isBusy)
        }
    }

    private var silentSection: some View {
        Section {
            Button("Send me a silent push", systemImage: "moon.zzz") {
                Task { await model.sendSilentTest() }
            }
            .disabled(!model.isRegistered || model.isBusy)
            if let result = model.silentTestResult {
                TestResultView(result: result)
            }
            if model.silentLog.isEmpty {
                Text(
                    "Background pushes received appear here, even those that arrived while the app was in the background."
                )
                .foregroundStyle(.secondary)
            }
            ForEach(model.silentLog) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(entry.wasInBackground ? "Background" : "Foreground").font(.caption.bold())
                            .foregroundStyle(.indigo)
                        Spacer()
                        Text(entry.date, format: .dateTime.hour().minute().second()).font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(entry.data).font(.footnote.monospaced()).textSelection(.enabled)
                    if let kind = entry.refreshKind {
                        Text("Decoded RefreshPush(kind: \(kind))").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if !model.silentLog.isEmpty {
                Button("Clear", systemImage: "trash", role: .destructive) { model.clearSilentLog() }
            }
        } header: {
            Text("Silent push")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(
                    "A silent test (no alert): APNs' answer shows above, the push itself lands in this log when iOS delivers it. iOS throttles background pushes (about 2-3 per hour), drops them after a force-quit, and needs Background Modes ▸ Remote notifications."
                )
                Button("Copy the backend command (pushctl)") { model.copySilentPushCommand() }
                    .font(.footnote)
                Text("pushctl: github.com/amine2233/openpushhub-cli")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var logSection: some View {
        Section("Notifications") {
            if model.log.isEmpty {
                Text("Received and opened notifications appear here.").foregroundStyle(.secondary)
            }
            ForEach(model.log) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(entry.kind.rawValue).font(.caption.bold())
                            .foregroundStyle(color(for: entry.kind))
                        Spacer()
                        Text(entry.date, style: .time).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(entry.title).font(.body.weight(.medium))
                    if !entry.detail.isEmpty {
                        Text(entry.detail).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Helpers

    private func row(_ title: String, _ value: String, ok: Bool?) -> some View {
        LabeledContent {
            HStack(spacing: 6) {
                Text(value).foregroundStyle(.secondary)
                if let ok {
                    Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(ok ? .green : .orange)
                        .accessibilityHidden(true)
                }
            }
        } label: {
            Text(title)
        }
    }

    private func color(for kind: LogEntry.Kind) -> Color {
        switch kind {
        case .foreground: .blue
        case .tap: .purple
        case .registration: .green
        case .error: .red
        }
    }
}

struct TestResultView: View {
    let result: PushTestResult

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                result.isAccepted ? "Apple accepted it" : "Not delivered",
                systemImage: result.isAccepted ? "checkmark.seal.fill" : "xmark.octagon.fill"
            )
            .font(.headline)
            .foregroundStyle(result.isAccepted ? .green : .red)
            Group {
                Text(
                    "Delivery: \(result.deliveryStatus?.rawValue ?? "none") · push \(result.pushStatus.rawValue)"
                )
                if let reason = result.reason { Text("APNs reason: \(reason)") }
                if let status = result.httpStatus { Text("APNs HTTP status: \(status)") }
                if let error = result.error { Text("OpenPushHub: \(error)") }
                Text("Push \(result.pushID.uuidString)").textSelection(.enabled)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
