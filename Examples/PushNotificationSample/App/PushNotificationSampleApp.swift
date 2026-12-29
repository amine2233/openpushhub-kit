import PushNotificationKit
import SwiftUI

@main
struct PushNotificationSampleApp: App {
    @UIApplicationDelegateAdaptor(PushNotificationsAppDelegate.self) private var appDelegate
    @State private var model: SampleModel

    init() {
        // Once, at launch: reads PushHubBaseURL / PushHubAppID / PushHubClientKey from Info.plist (xcconfig).
        var configurationError: String?
        do {
            try PushNotifications.configure()
        } catch {
            configurationError = error.localizedDescription
        }
        _model = State(initialValue: SampleModel(configurationError: configurationError))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .task { await model.start() }
        }
    }
}
