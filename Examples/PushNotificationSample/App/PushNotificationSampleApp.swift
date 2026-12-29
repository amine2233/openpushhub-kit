import PushNotificationKit
import SwiftUI
import UIKit

@main
struct PushNotificationSampleApp: App {
    @UIApplicationDelegateAdaptor(PushNotificationsAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: SampleModel

    init() {
        // Once, at launch: reads OpenPushHubBaseURL / OpenPushHubAppID / OpenPushHubClientKey from Info.plist
        // (xcconfig).
        var configurationError: String?
        do {
            try PushNotifications.configure()
        } catch {
            configurationError = error.localizedDescription
        }
        // Silent pushes: set the handler at launch, iOS may start the app in the background only to deliver
        // one. The SDK calls the completion handler with the result (at most 25 s later).
        PushNotifications.shared.onBackgroundNotification { payload in
            let wasInBackground = await MainActor.run { UIApplication.shared.applicationState != .active }
            SilentPushLog.record(payload, wasInBackground: wasInBackground)
            return .newData
        }
        _model = State(initialValue: SampleModel(configurationError: configurationError))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .task { await model.start() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await model.refresh() } }
                }
        }
    }
}
