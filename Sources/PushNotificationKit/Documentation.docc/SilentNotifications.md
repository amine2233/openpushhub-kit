# Silent notifications

Wake the app in the background to refresh data, without showing anything.

## The app

1. Capability **Background Modes ▸ Remote notifications** (`UIBackgroundModes` = `remote-notification`).
2. `PushNotificationsAppDelegate` (the SwiftUI adaptor) forwards
   `application(_:didReceiveRemoteNotification:fetchCompletionHandler:)` to
   `PushNotifications.shared.handleBackgroundNotification(_:timeout:)`.
3. Set the work to do **at launch**, in `App.init`: iOS may start the app in the background only to deliver
   the push, before any view exists.

```swift
init() {
    try? PushNotifications.configure()
    PushNotifications.shared.onBackgroundNotification { payload in
        guard let refresh = try? payload.decode(RefreshPush.self) else { return .noData }
        return await InboxStore.shared.refresh(refresh.scope) ? .newData : .noData
    }
}
```

The SDK calls the completion handler with the handler's `PushBackgroundFetchResult` (`.newData`, `.noData`,
`.failed`). The handler has `PushNotifications.backgroundHandlingTimeout` (25 s, iOS allows about 30 s):
past it the SDK answers `.failed`, cancels the handler's task and logs it, so iOS never kills the app for
overrunning. Without a handler the answer is `.noData`.

`PushNotifications.shared.backgroundNotifications` also streams every such payload (for UI that is open at
that moment); a stream cannot keep the app awake, so do the work in the handler.

If you have your own app delegate, call the SDK from it:

```swift
func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                 fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
    let payload = PushNotificationPayload(userInfo: userInfo)
    Task { completionHandler(UIBackgroundFetchResult(await PushNotifications.shared.handleBackgroundNotification(payload))) }
}
```

## The backend

```swift
try await openPushHub.sendSilent(data: RefreshPush(scope: "inbox"), to: .user("u-123"))   // PushNotificationServerKit
```

```bash
pushctl send --user u-123 --background --data '{"kind":"refresh","scope":"inbox"}'   # pushctl: openpushhub-cli
```

A background push has no title, body, badge nor sound, `contentAvailable` is `true`, and OpenPushHub sends it with
`apns-push-type: background` and `apns-priority: 5` (Apple requires it).

## Apple's limits

- Delivery is **best effort**: iOS throttles background pushes (roughly 2-3 per hour per app, fewer in Low
  Power Mode or when the app is rarely used) and may coalesce them. Never rely on one for something the user
  must see: send an alert.
- Not delivered after the user **force-quit** the app (swiped it away) until they open it again.
- Only with Background Modes ▸ Remote notifications; the app gets about 30 s.
- Test on a device: the simulator only receives them through `xcrun simctl push` or an `.apns` file.
- Self-test from the app: `try await PushNotifications.shared.sendTestNotification(background: true, data: […])`
  asks OpenPushHub for a silent push to this device and returns APNs' answer at once (1 test per device per 10 s);
  the push itself reaches the handler when iOS delivers it. Needs an OpenPushHub with silent self-tests (an older
  OpenPushHub ignores `background` and sends its visible test).
