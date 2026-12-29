# Integrating PushNotificationKit

Step by step, from an empty app to a test push on a device.

## 1. OpenPushHub

Create the app in the OpenPushHub admin with the app's bundle id as iOS bundle id. Note the **app id** and the
**client key** (`pk_…`). The **server key** (`sk_…`) is shown once: give it to your backend only. It sends
pushes (`POST /v1/pushes`) and must never ship in an app.

## 2. Capabilities

In the app target: Push Notifications (entitlement `aps-environment`) and Background Modes ▸ Remote
notifications. Use `development` for Debug and `production` for Release builds.

## 3. Configuration per build

```text
// OpenPushHub.xcconfig — `//` starts a comment, so write the URL as https:/$()/host
OPENPUSHHUB_BASE_URL = https:/$()/openpushhub.example.com:8445
OPENPUSHHUB_APP_ID = 838AFBB7-0045-4D85-9BBA-5FF938009546
OPENPUSHHUB_CLIENT_KEY = pk_...
```

Map them in Info.plist under `OpenPushHubBaseURL`, `OpenPushHubAppID` and `OpenPushHubClientKey`.

## 4. Launch

```swift
@main
struct MyApp: App {
    @UIApplicationDelegateAdaptor(PushNotificationsAppDelegate.self) private var appDelegate

    init() {
        do { try PushNotifications.configure() } catch { assertionFailure("\(error)") }
    }

    var body: some Scene { WindowGroup { RootView() } }
}
```

Configure before the first scene appears so that a tap that launched the app reaches
`PushNotifications.shared.notifications`.

## 5. Permission and token

```swift
let granted = try await PushNotifications.shared.requestAuthorization()
```

When granted, the SDK asks APNs for a token; the delegate adaptor forwards it and the SDK registers the
device (anonymous). Follow the outcome with `registrationEvents` if your UI needs it.

## 6. Users

```swift
try await PushNotifications.shared.identify(userId: account.id)   // after login
try await PushNotifications.shared.logout()                       // after logout: app-wide pushes still arrive
try await PushNotifications.shared.unregister()                   // "no notifications at all"
```

Use an opaque identifier, not an email: it is what your backend targets with `{"type":"users"}`.

## 7. Taps

```swift
.task {
    for await payload in PushNotifications.shared.notifications {
        if case let .string(orderID)? = payload.data["orderId"] { router.open(order: orderID) }
    }
}
```

### Typed data, shared with the backend

Define the payload once in a module the app and the Swift backend both depend on, send it with
PushNotificationServerKit (`send(_:toUsers:data:)`), and decode the same type:

```swift
public struct ChatMessagePush: Codable, Sendable {      // module "AppPushes"
    public var conversationID: String
    public var messageID: String
}

for await payload in PushNotifications.shared.notifications {
    if let chat = try? payload.decode(ChatMessagePush.self) { router.open(conversation: chat.conversationID) }
}
```

`decode(_:)` throws a `DecodingError` when the data is another kind of push: try the types you know in turn,
or add a `kind` member.

## 8. Images

Add a Notification Service Extension target depending on PushNotificationServiceExtensionKit:

```swift
import PushNotificationServiceExtensionKit
final class NotificationService: PushNotificationServiceExtension {}
```

## 9. Check

```swift
let result = try await PushNotifications.shared.sendTestNotification()
// result.isAccepted, result.reason ("BadDeviceToken", "DeviceTokenNotForTopic"…), result.httpStatus
```

`DeviceTokenNotForTopic` means the OpenPushHub bundle id differs from the app's; `BadDeviceToken` on a real
device usually means a sandbox token sent to production (or the reverse).
